import Foundation
import Testing
@testable import PlayerPulse

// Phase 5.7.1 (E31): Workout-Start = Aufwärmbeginn, erst „Anpfiff“ startet die Spielzeit. Aufwärmen zählt zur Einheit
// (Session-RPE, Belastung), aber nie zur Spielzeit; Timelines von 5.7 (ohne Aufwärmbeginn) funktionieren unverändert.

private let kickoffDate = Date(timeIntervalSinceReferenceDate: 815_000_000)
private let sessionID = UUID()

/// `minutes` Minuten (Wanduhr) relativ zum Anpfiff; negativ = Aufwärmen.
private func at(_ minutes: Double) -> Date {
    kickoffDate.addingTimeInterval(minutes * 60)
}

private func event(_ kind: MatchTimeline.Event.Kind, _ minutes: Double, id: UUID = UUID()) -> MatchTimeline.Event {
    MatchTimeline.Event(id: id, date: at(minutes), kind: kind, source: .watch)
}

private func timeline(_ events: [MatchTimeline.Event]) -> MatchTimeline {
    MatchTimeline(activitySessionID: sessionID, events: events, updatedAt: kickoffDate)
}

/// 25 min Aufwärmen, dann ein komplettes Spiel (45 + 15 Pause + 45).
private let match = [event(.matchStart, 0), event(.firstHalfEnd, 45), event(.secondHalfStart, 60), event(.matchEnd, 105)]
private let warmup = event(.warmupStart, -25)

struct MatchWarmupTests {
    @Test func warmupIsSeparatedFromPlay() {
        let game = timeline([warmup] + match)
        #expect(game.cleanedEvents == [warmup] + match)
        #expect(game.warmupStart == at(-25))
        #expect(game.kickoff == at(0))
        #expect(game.warmupDuration == TimeInterval(25 * 60))
        #expect(game.isComplete)
        #expect(game.displayEntries == ["Aufwärmen 25 min", "45' Halbzeit (Pause 15 min)", "90' Abpfiff"])
    }

    @Test func phasesStartWithWarmup() {
        let game = timeline([warmup] + match)
        let phases = [-30.0, -25, -10, 0, 30, 50, 70, 105].map { game.phase(at: at($0)) }
        #expect(phases == [.notStarted, .warmup, .warmup, .firstHalf, .firstHalf, .halftime, .secondHalf, .ended])
    }

    /// Aufwärmen verschiebt weder Spielzeit noch Minuten: identisch mit demselben Spiel ohne Aufwärmbeginn.
    @Test func warmupNeverCountsAsPlayTime() {
        let withWarmup = timeline([warmup] + match), without = timeline(match)
        #expect(withWarmup.playTime(at: at(-10)) == nil)
        for minute in [0.0, 20, 45, 55, 75, 105, 130] {
            #expect(withWarmup.playTime(at: at(minute)) == without.playTime(at: at(minute)), "\(minute)")
        }
        #expect(withWarmup.playTime(at: at(105)) == TimeInterval(90 * 60))
        #expect(match.map { withWarmup.minute(of: $0) } == match.map { without.minute(of: $0) })
        #expect(withWarmup.minute(of: warmup) == nil)
        #expect(Array(withWarmup.displayEntries.dropFirst()) == without.displayEntries)
    }

    /// Timeline aus Phase 5.7 (Anpfiff = Workout-Start, gespeichertes JSON ohne Aufwärmbeginn) funktioniert unverändert.
    @Test func timelineWithoutWarmupStillWorks() throws {
        let json = #"""
        {"id":"\#(UUID())","activitySessionID":"\#(sessionID)","updatedAt":815000000,"events":[
         {"id":"\#(UUID())","date":815000000,"kind":"matchStart","source":"watch"},
         {"id":"\#(UUID())","date":815002700,"kind":"firstHalfEnd","source":"watch"},
         {"id":"\#(UUID())","date":815003600,"kind":"secondHalfStart","source":"watch"},
         {"id":"\#(UUID())","date":815006300,"kind":"matchEnd","source":"watch"}]}
        """#
        let old = try JSONDecoder().decode(MatchTimeline.self, from: Data(json.utf8))
        #expect(old.warmupStart == nil && old.warmupDuration == nil)
        #expect(old.phase(at: at(-1)) == .notStarted)
        #expect(old.kickoff == at(0) && old.isComplete)
        #expect(old.displayEntries == ["45' Halbzeit (Pause 15 min)", "90' Abpfiff"])
    }

    /// Nur aufgewärmt (Spiel ausgefallen oder Anpfiff vergessen): kein Spiel wird erfunden.
    @Test func warmupWithoutKickoffInventsNoMatch() {
        let cancelled = timeline([warmup])
        #expect(cancelled.cleanedEvents == [warmup])
        #expect(cancelled.phase(at: at(30)) == .warmup)
        #expect(cancelled.kickoff == nil && cancelled.playTime(at: at(30)) == nil && !cancelled.isComplete)
        #expect(cancelled.warmupDuration == nil)
        #expect(cancelled.displayEntries == ["Anpfiff nicht erfasst"])
        // Halbzeit/Abpfiff ohne Anpfiff zählen nicht.
        let noKickoff = timeline([warmup, event(.firstHalfEnd, 45), event(.matchEnd, 90)])
        #expect(noKickoff.cleanedEvents == [warmup])
        #expect(noKickoff.displayEntries == ["Anpfiff nicht erfasst"])
    }

    @Test func warmupOnlyBeforeKickoffAndOnlyOnce() {
        let late = event(.warmupStart, 10)
        #expect(timeline(match + [late]).cleanedEvents == match)
        #expect(timeline(match + [late]).warmupDuration == nil)
        let second = event(.warmupStart, -5)
        let twice = timeline([warmup, second] + match)
        #expect(twice.cleanedEvents == [warmup] + match)
        #expect(twice.warmupDuration == TimeInterval(25 * 60))
    }

    /// Gleicher Zeitpunkt (sofort „Anpfiff“): Aufwärmbeginn sortiert vor dem Anpfiff; unter einer Minute keine Aufwärmzeile.
    @Test func immediateKickoffKeepsOrderAndHidesZeroWarmup() {
        for _ in 0..<20 {
            let start = event(.warmupStart, 0), kickoff = event(.matchStart, 0)
            let game = timeline([kickoff, start, event(.matchEnd, 90)])
            #expect(game.cleanedEvents.map(\.kind) == [.warmupStart, .matchStart, .matchEnd])
            #expect(game.warmupDuration == 0)
            #expect(game.displayEntries == ["90' Abpfiff"])
        }
    }

    @Test func warmupKindIsStoredAndReadBack() throws {
        let game = timeline([warmup] + match)
        let data = try JSONEncoder().encode(game)
        #expect(String(decoding: data, as: UTF8.self).contains(#""kind":"warmupStart""#))
        let decoded = try JSONDecoder().decode(MatchTimeline.self, from: data)
        #expect(decoded == game && decoded.events.first?.kind == .warmupStart)
    }
}

/// Aufwärmen zählt weiter zur Einheit: Session-RPE und Belastung sind mit und ohne Timeline identisch (E6, E30, E31).
struct MatchWarmupLoadTests {
    @Test func sessionRPEAndLoadIncludeWarmup() throws {
        let workout = Training(id: sessionID, date: at(-25), duration: 130 * 60, distance: 9000, energy: 950, averageHR: 150,
                               maxHR: 186, session: SessionMetadata(type: .match, load: 240))
        let rating = try #require(TrainingFeedback(workoutID: sessionID, rpe: 8, date: at(-25), type: .match))
        let plain = ActivitySession.merge(trainings: [workout], workouts: [], matches: [], ratings: [sessionID: rating])
        let timed = ActivitySession.merge(trainings: [workout], workouts: [], matches: [], ratings: [sessionID: rating],
                                          timelines: [sessionID: timeline([warmup] + match)])
        let session = try #require(timed.first)
        #expect(session.timelineAvailable)
        #expect(session.load(.sessionRPE)?.load == Double(8 * 130)) // 25 min Aufwärmen + 105 min Spiel
        #expect(timed.first?.loads == plain.first?.loads)
        #expect(FootballLoad(sessions: timed, now: at(200)).sessionRPE.acute == FootballLoad(sessions: plain, now: at(200)).sessionRPE.acute)
    }
}
