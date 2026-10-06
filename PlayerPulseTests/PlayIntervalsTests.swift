import Foundation
import Testing
@testable import PlayerPulse

// Phase 7.12: `PlayIntervals` aus `SprintReport` herausgezogen – eine Definition für Sprints und Heatmap, identische Semantik
// wie bis 7.11: 1. HZ [Anpfiff, Halbzeit ?? Abpfiff ?? Workout-Ende), 2. HZ [2. HZ, Abpfiff ?? Workout-Ende),
// Aufwärmen [Aufwärmbeginn ?? Workout-Start, Anpfiff); nil ohne Timeline oder ohne Anpfiff. Es gilt `cleanedEvents` (E30).

private let t0 = Date(timeIntervalSinceReferenceDate: 815_000_000)

private func at(_ minutes: Double) -> Date { t0.addingTimeInterval(minutes * 60) }
private func span(_ start: Double, _ end: Double) -> DateInterval { DateInterval(start: at(start), end: at(end)) }

private func event(_ kind: MatchTimeline.Event.Kind, _ minutes: Double) -> MatchTimeline.Event {
    MatchTimeline.Event(date: at(minutes), kind: kind, source: .watch)
}

/// Aufwärmen ab 0', Anpfiff 20', Halbzeit 65', 2. Halbzeit 80', Abpfiff 125' (Workout 0'…130').
private func matchEvents(end: Bool = true) -> [MatchTimeline.Event] {
    [event(.warmupStart, 0), event(.matchStart, 20), event(.firstHalfEnd, 65), event(.secondHalfStart, 80)]
        + (end ? [event(.matchEnd, 125)] : [])
}

private func session(start: Double = 0, minutes: Double? = 130, _ events: [MatchTimeline.Event]?) -> ActivitySession {
    let id = UUID()
    return ActivitySession(id: id, source: .playerPulse, kind: .match, start: at(start), duration: minutes.map { $0 * 60 },
                           title: "Spiel", isIndoor: false, distance: nil, energy: nil, heartRate: nil, hasRoute: nil, rating: nil,
                           football: nil, workoutID: id, matchID: nil,
                           timeline: events.map { MatchTimeline(activitySessionID: id, events: $0) })
}

/// Bis Phase 7.11 wörtlich in `SprintReport.init` – die Referenz für „identische Semantik“.
private func legacy(_ session: ActivitySession) -> (halves: [DateInterval], warmup: DateInterval?)? {
    func interval(_ start: Date, _ end: Date) -> DateInterval? { start < end ? DateInterval(start: start, end: end) : nil }
    let end = session.end ?? .distantFuture
    guard let timeline = session.timeline, let kickoff = timeline.kickoff else { return nil }
    let matchEnd = timeline.matchEnd ?? end
    var halves = [interval(kickoff, timeline.firstHalfEnd ?? matchEnd)]
    if let secondHalfStart = timeline.secondHalfStart { halves.append(interval(secondHalfStart, matchEnd)) }
    return (halves.compactMap { $0 }, interval(timeline.warmupStart ?? session.start, kickoff))
}

/// Alle Timeline-Varianten aus den Sprint- und Timeline-Tests plus Randfälle (Nullzeiten, Workout endet früh, ohne Dauer).
private var variants: [(name: String, session: ActivitySession)] {
    [
        ("vollständig", session(matchEvents())),
        ("ohne Abpfiff", session(matchEvents(end: false))),
        ("Abbruch in der Halbzeit", session([event(.warmupStart, 0), event(.matchStart, 20), event(.firstHalfEnd, 65), event(.matchEnd, 72)])),
        ("in der Halbzeitpause beendet", session([event(.warmupStart, 0), event(.matchStart, 20), event(.firstHalfEnd, 65)])),
        ("nur Anpfiff", session([event(.matchStart, 20)])),
        ("ohne Timeline", session(nil)),
        ("leere Timeline", session([])),
        ("ohne Anpfiff", session([event(.warmupStart, 0)])),
        ("ohne Anpfiff mit Halbzeit/Abpfiff", session([event(.firstHalfEnd, 45), event(.matchEnd, 90)])),
        ("5.7 ohne Aufwärmen, Start = Anpfiff", session([event(.matchStart, 0), event(.firstHalfEnd, 45), event(.secondHalfStart, 60), event(.matchEnd, 105)])),
        ("5.7, Aufzeichnung vor dem Anpfiff", session([event(.matchStart, 20), event(.firstHalfEnd, 65), event(.secondHalfStart, 80), event(.matchEnd, 125)])),
        ("Rohdaten unsortiert/doppelt", session([event(.matchStart, 50), event(.firstHalfEnd, 15), event(.secondHalfStart, 90)] + matchEvents())),
        ("mit Pausen und Notizen", session(matchEvents() + [event(.pause, 30), event(.custom, 90)])),
        ("ohne Dauer, ohne Abpfiff", session(minutes: nil, matchEvents(end: false))),
        ("ohne Dauer, mit Abpfiff", session(minutes: nil, matchEvents())),
        ("Workout endet vor der 2. Halbzeit", session(minutes: 70, matchEvents(end: false))),
        ("Workout endet vor dem Anpfiff", session(minutes: 10, [event(.warmupStart, 0), event(.matchStart, 20)])),
        ("Anpfiff vor Workout-Start", session(start: 30, [event(.matchStart, 20), event(.firstHalfEnd, 65)])),
        ("Halbzeit = Anpfiff", session([event(.matchStart, 20), event(.firstHalfEnd, 20), event(.secondHalfStart, 30), event(.matchEnd, 75)])),
        ("Halbzeitpause 0 min", session([event(.matchStart, 20), event(.firstHalfEnd, 65), event(.secondHalfStart, 65), event(.matchEnd, 110)])),
        ("Abpfiff = 2. Halbzeit", session([event(.matchStart, 20), event(.firstHalfEnd, 65), event(.secondHalfStart, 80), event(.matchEnd, 80)])),
    ]
}

struct PlayIntervalsTests {
    /// Gleiche Zeiträume wie der bisherige Code in `SprintReport` – für jede Variante; `isSeparated` folgt daraus.
    @Test func sameAsBefore() {
        for (name, session) in variants {
            let play = PlayIntervals(session: session)
            let old = legacy(session)
            #expect((play == nil) == (old == nil), "\(name)")
            #expect(play?.halves == old?.halves, "\(name)")
            #expect(play?.warmup == old?.warmup, "\(name)")
            #expect(SprintReport(session: session, samples: [], best: 8, sprintBase: 8).isSeparated == (play != nil), "\(name)")
        }
    }

    /// Vollständiges Spiel: 1. HZ [20', 65'), 2. HZ [80', 125'), Aufwärmen [0', 20').
    @Test func completeMatch() throws {
        let play = try #require(PlayIntervals(session: session(matchEvents())))
        #expect(play.firstHalf == span(20, 65))
        #expect(play.secondHalf == span(80, 125))
        #expect(play.warmup == span(0, 20))
        #expect(play.halves == [span(20, 65), span(80, 125)])
    }

    /// Ohne Abpfiff läuft die letzte Hälfte bis zum Workout-Ende; ohne Workout-Ende unbegrenzt (nichts wird erfunden).
    @Test func withoutFinalWhistleRunsToWorkoutEnd() throws {
        let second = try #require(PlayIntervals(session: session(matchEvents(end: false))))
        #expect(second.secondHalf == span(80, 130))
        let open = try #require(PlayIntervals(session: session(minutes: nil, [event(.matchStart, 20)])))
        #expect(open.firstHalf?.start == at(20) && open.firstHalf?.end == .distantFuture)
        #expect(open.secondHalf == nil)
    }

    /// Abbruch in der Halbzeit bzw. in der Pause beendet: nur die 1. Halbzeit – die Pause zählt nie.
    @Test func onlyFirstHalfWhenSecondIsMissing() throws {
        let abandoned = try #require(PlayIntervals(session: session([event(.matchStart, 20), event(.firstHalfEnd, 65), event(.matchEnd, 72)])))
        #expect(abandoned.halves == [span(20, 65)] && abandoned.secondHalf == nil)
        let endedInBreak = try #require(PlayIntervals(session: session([event(.matchStart, 20), event(.firstHalfEnd, 65)])))
        #expect(endedInBreak.halves == [span(20, 65)])
    }

    /// Ohne Timeline oder ohne Anpfiff: nil – dann gilt die ganze Aufzeichnung, Aufwärmen ist nicht trennbar.
    @Test func withoutKickoffIsNil() {
        #expect(PlayIntervals(session: session(nil)) == nil)
        #expect(PlayIntervals(session: session([])) == nil)
        #expect(PlayIntervals(session: session([event(.warmupStart, 0)])) == nil)
        #expect(PlayIntervals(session: session([event(.firstHalfEnd, 45), event(.matchEnd, 90)])) == nil)
    }

    /// Ohne Aufwärm-Ereignis (Timelines vor 5.7.1) beginnt das Aufwärmen mit dem Workout; beginnt es mit dem Anpfiff, keines.
    @Test func warmupFallsBackToWorkoutStart() throws {
        let recordedEarly = try #require(PlayIntervals(session: session([event(.matchStart, 20), event(.matchEnd, 110)])))
        #expect(recordedEarly.warmup == span(0, 20))
        let startedAtKickoff = try #require(PlayIntervals(session: session([event(.matchStart, 0), event(.matchEnd, 90)])))
        #expect(startedAtKickoff.warmup == nil)
        let lateStart = try #require(PlayIntervals(session: session(start: 30, [event(.matchStart, 20), event(.matchEnd, 110)])))
        #expect(lateStart.warmup == nil)
    }
}
