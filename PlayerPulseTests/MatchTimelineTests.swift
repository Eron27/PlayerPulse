import Foundation
import Testing
@testable import PlayerPulse

// Phase 5.7 (E30): Match-Timeline – Zeitpunkte eines Spiels als Rohdaten, ausgewertet nur über die bereinigte Sicht
// (`cleanedEvents`). Rohdaten bleiben immer unverändert; was nicht in die Reihenfolge Anpfiff → Halbzeit → 2. Halbzeit → Abpfiff
// passt, fällt nur aus der Sicht. Ganze Sekunden ab einem festen Anpfiff, damit Minutengrenzen exakt sind.

private let kickoffDate = Date(timeIntervalSinceReferenceDate: 815_000_000)
private let sessionID = UUID()

/// Zeitpunkt `minutes` Minuten (Wanduhr, inkl. Halbzeitpause) nach dem Anpfiff.
private func at(_ minutes: Double) -> Date {
    kickoffDate.addingTimeInterval(minutes * 60)
}

private func event(_ kind: MatchTimeline.Event.Kind, _ minutes: Double, id: UUID = UUID(), note: String? = nil) -> MatchTimeline.Event {
    MatchTimeline.Event(id: id, date: at(minutes), kind: kind, source: .watch, note: note)
}

private func timeline(_ events: [MatchTimeline.Event]) -> MatchTimeline {
    MatchTimeline(activitySessionID: sessionID, events: events, updatedAt: kickoffDate)
}

/// Spiel mit allem: Anpfiff 0, Halbzeit 45, 2. Halbzeit nach 15 min Pause, Pause bei Spielminute 62, Abpfiff nach 90 min Spielzeit.
private let complete = [
    event(.matchStart, 0), event(.firstHalfEnd, 45), event(.secondHalfStart, 60), event(.pause, 77), event(.matchEnd, 105),
]

private func decode(_ json: String) throws -> MatchTimeline {
    try JSONDecoder().decode(MatchTimeline.self, from: Data(json.utf8))
}

// MARK: - Bereinigte Sicht

struct MatchTimelineCleaningTests {
    /// Spiel ohne erfasste Zeitpunkte: keine Phase, keine Spielzeit, keine Anzeige – nichts wird erfunden.
    @Test func emptyTimelineHasNothing() {
        let empty = timeline([])
        #expect(empty.cleanedEvents.isEmpty)
        #expect(empty.kickoff == nil && empty.firstHalfEnd == nil && empty.secondHalfStart == nil && empty.matchEnd == nil)
        #expect(!empty.isComplete)
        #expect(empty.phase(at: at(30)) == .notStarted)
        #expect(empty.playTime(at: at(30)) == nil)
        #expect(empty.displayEntries.isEmpty)
    }

    @Test func completeMatchHasAllStages() {
        let match = timeline(complete)
        #expect(match.cleanedEvents == complete)
        #expect(match.kickoff == at(0))
        #expect(match.firstHalfEnd == at(45))
        #expect(match.secondHalfStart == at(60))
        #expect(match.matchEnd == at(105))
        #expect(match.isComplete)
    }

    @Test func phaseFollowsStages() {
        let match = timeline(complete)
        let phases = [-1.0, 0, 30, 45, 50, 60, 77, 104, 105, 200].map { match.phase(at: at($0)) }
        #expect(phases == [.notStarted, .firstHalf, .firstHalf, .halftime, .halftime, .secondHalf, .secondHalf, .secondHalf, .ended, .ended])
    }

    /// Nettospielzeit: Halbzeitpause zählt nicht, nach dem Abpfiff eingefroren, vor dem Anpfiff nil.
    @Test func playTimeExcludesHalftimeAndFreezesAtFinalWhistle() {
        let match = timeline(complete)
        let seconds = [-1.0, 0, 30, 45, 50, 60, 70, 105, 200].map { match.playTime(at: at($0)) }
        let expected: [TimeInterval?] = [nil, 0, 1800, 2700, 2700, 2700, 3300, 5400, 5400]
        #expect(seconds == expected)
    }

    /// Anpfiff = 0', Halbzeit 45', 2. Halbzeit zählt weiter ab 45' (ohne Pause), Abpfiff 90'.
    @Test func minutesOfCompleteMatch() {
        let match = timeline(complete)
        #expect(complete.map(match.minute(of:)) == [0, 45, 45, 62, 90])
    }

    /// Wie im Fußball aufgerundet: 0:01 → 1', 44:10 → 45', genau 45:00 → 45'.
    @Test func minuteRoundsUp() {
        let marks = [event(.custom, 1.0 / 60), event(.custom, 44 + 10.0 / 60), event(.custom, 45), event(.custom, 45 + 1.0 / 60)]
        let match = timeline([event(.matchStart, 0)] + marks)
        #expect(marks.map(match.minute(of:)) == [1, 45, 45, 46])
    }

    @Test func displayEntriesOfCompleteMatch() {
        #expect(timeline(complete).displayEntries == ["45' Halbzeit (Pause 15 min)", "62' Pause", "90' Abpfiff"])
    }

    /// Nachspielzeit in der 1. Halbzeit: Die Pause wird ab dem tatsächlichen Halbzeitpfiff gemessen.
    @Test func halftimeBreakIsMeasuredFromWhistleToRestart() {
        let match = timeline([event(.matchStart, 0), event(.firstHalfEnd, 47), event(.secondHalfStart, 60), event(.matchEnd, 108)])
        #expect(match.displayEntries == ["47' Halbzeit (Pause 13 min)", "95' Abpfiff"])
        #expect(match.playTime(at: at(108)) == TimeInterval(95 * 60))
    }
}

// MARK: - Abgebrochene und unvollständige Spiele

struct MatchTimelineAbortedTests {
    /// Kein Abpfiff (Uhr vergessen, Akku leer): nichts wird ergänzt, die Anzeige sagt es.
    @Test func withoutFinalWhistle() {
        let match = timeline([event(.matchStart, 0), event(.firstHalfEnd, 45), event(.secondHalfStart, 60), event(.pause, 70)])
        #expect(!match.isComplete)
        #expect(match.matchEnd == nil)
        #expect(match.phase(at: at(200)) == .secondHalf)
        #expect(match.displayEntries == ["45' Halbzeit (Pause 15 min)", "55' Pause", "Abpfiff nicht erfasst"])
    }

    /// Abbruch in der Halbzeit ist gültig: Spielzeit bleibt bei der 1. Halbzeit stehen.
    @Test func abortedDuringHalftime() {
        let match = timeline([event(.matchStart, 0), event(.firstHalfEnd, 45), event(.matchEnd, 55)])
        #expect(match.cleanedEvents.count == 3)
        #expect(match.isComplete)
        #expect(match.phase(at: at(50)) == .halftime)
        #expect(match.phase(at: at(55)) == .ended)
        #expect(match.playTime(at: at(55)) == TimeInterval(45 * 60))
        #expect(match.playTime(at: at(300)) == TimeInterval(45 * 60))
        #expect(match.displayEntries.last == "45' Abpfiff")
        #expect(match.displayEntries.count == 2)
    }

    /// In der Halbzeit abgebrochen und nie beendet: Spieluhr steht, Abpfiff fehlt.
    @Test func stuckInHalftime() {
        let match = timeline([event(.matchStart, 0), event(.firstHalfEnd, 45)])
        #expect(match.phase(at: at(300)) == .halftime)
        #expect(match.playTime(at: at(300)) == TimeInterval(45 * 60))
        #expect(match.displayEntries.count == 2)
        #expect(match.displayEntries.last == "Abpfiff nicht erfasst")
    }

    @Test func onlyKickoff() {
        let match = timeline([event(.matchStart, 0)])
        #expect(match.kickoff == at(0))
        #expect(!match.isComplete)
        #expect(match.phase(at: at(30)) == .firstHalf)
        #expect(match.playTime(at: at(30)) == TimeInterval(30 * 60))
        #expect(match.displayEntries == ["Abpfiff nicht erfasst"])
    }

    /// Ohne Halbzeit beendet (z. B. Testspiel in einem Durchgang).
    @Test func finalWhistleWithoutHalftime() {
        let match = timeline([event(.matchStart, 0), event(.matchEnd, 60)])
        #expect(match.isComplete)
        #expect(match.playTime(at: at(70)) == TimeInterval(60 * 60))
        #expect(match.displayEntries == ["60' Abpfiff"])
    }

    /// Ohne Anpfiff ist kein Ereignis einzuordnen – es bleibt roh gespeichert, aber nichts wird angezeigt oder gerechnet.
    @Test func withoutKickoffNothingCounts() {
        let raw = [event(.firstHalfEnd, 45), event(.secondHalfStart, 60), event(.pause, 70), event(.matchEnd, 105)]
        let match = timeline(raw)
        #expect(match.cleanedEvents.isEmpty)
        #expect(match.kickoff == nil && match.matchEnd == nil)
        #expect(!match.isComplete)
        #expect(match.playTime(at: at(100)) == nil)
        #expect(match.phase(at: at(100)) == .notStarted)
        #expect(match.displayEntries.isEmpty)
        #expect(match.events == raw)
    }
}

// MARK: - Doppelte Ereignisse und falsche Reihenfolge

struct MatchTimelineRobustnessTests {
    /// Dasselbe Ereignis zweimal gespeichert (z. B. doppelt übertragen): zählt einmal.
    @Test func sameEventIDCountsOnce() {
        let halftime = event(.firstHalfEnd, 45), pause = event(.pause, 20)
        let match = timeline([event(.matchStart, 0), pause, halftime, halftime, pause, event(.matchEnd, 90)])
        #expect(match.cleanedEvents.map(\.kind) == [.matchStart, .pause, .firstHalfEnd, .matchEnd])
        #expect(match.displayEntries == ["20' Pause", "45' Halbzeit", "45' Abpfiff"])
    }

    /// Zweimal „Halbzeit“: der erste Pfiff gilt, der zweite fällt aus der Sicht.
    @Test func secondHalftimeIsIgnored() {
        let match = timeline([event(.matchStart, 0), event(.firstHalfEnd, 45), event(.firstHalfEnd, 47), event(.secondHalfStart, 60)])
        #expect(match.firstHalfEnd == at(45))
        #expect(match.cleanedEvents.map(\.kind) == [.matchStart, .firstHalfEnd, .secondHalfStart])
    }

    /// Doppeltipp auf „Ende“ bzw. Anpfiff: das erste gilt.
    @Test func doubleTapKeepsFirst() {
        let match = timeline([
            event(.matchStart, 0), event(.matchStart, 0.5 / 60), event(.matchEnd, 90), event(.matchEnd, 90 + 0.4 / 60),
        ])
        #expect(match.kickoff == at(0))
        #expect(match.matchEnd == at(90))
        #expect(match.cleanedEvents.count == 2)
        #expect(match.displayEntries == ["90' Abpfiff"])
    }

    /// Unsortiert gespeichert (z. B. vom iPhone nachgetragen): die Sicht ist trotzdem zeitlich geordnet, die Rohdaten bleiben.
    @Test func unsortedStorageGivesSameView() {
        let shuffled = [complete[3], complete[4], complete[0], complete[2], complete[1]]
        let match = timeline(shuffled)
        #expect(match.cleanedEvents == complete)
        #expect(match.displayEntries == timeline(complete).displayEntries)
        #expect(match.events == shuffled)
    }

    /// „2. Halbzeit“ vor „Halbzeit“ ist ungültig und fällt aus der Sicht; die Halbzeit selbst gilt.
    @Test func secondHalfBeforeHalftimeIsIgnored() {
        let match = timeline([event(.matchStart, 0), event(.secondHalfStart, 40), event(.firstHalfEnd, 45), event(.matchEnd, 90)])
        #expect(match.secondHalfStart == nil)
        #expect(match.firstHalfEnd == at(45))
        #expect(match.phase(at: at(50)) == .halftime)
        #expect(match.playTime(at: at(90)) == TimeInterval(45 * 60))
    }

    /// Ohne Halbzeit gibt es keine 2. Halbzeit.
    @Test func secondHalfWithoutHalftimeIsIgnored() {
        let match = timeline([event(.matchStart, 0), event(.secondHalfStart, 60), event(.matchEnd, 90)])
        #expect(match.secondHalfStart == nil)
        #expect(match.playTime(at: at(90)) == TimeInterval(90 * 60))
    }

    /// Vor dem Anpfiff zählt nichts – auch kein Abpfiff.
    @Test func eventsBeforeKickoffAreIgnored() {
        let match = timeline([
            event(.pause, -5), event(.firstHalfEnd, -4), event(.matchEnd, -3), event(.custom, -2, note: "Aufwärmen"),
            event(.matchStart, 0), event(.matchEnd, 90),
        ])
        #expect(match.cleanedEvents.map(\.kind) == [.matchStart, .matchEnd])
        #expect(match.matchEnd == at(90))
    }

    /// Nach dem Abpfiff zählt nichts mehr – auch kein zweiter Anpfiff.
    @Test func eventsAfterFinalWhistleAreIgnored() {
        let match = timeline([
            event(.matchStart, 0), event(.matchEnd, 90), event(.pause, 91), event(.secondHalfStart, 92), event(.matchStart, 93),
            event(.custom, 94), event(.matchEnd, 95),
        ])
        #expect(match.cleanedEvents.map(\.kind) == [.matchStart, .matchEnd])
        #expect(match.matchEnd == at(90))
        #expect(match.displayEntries == ["90' Abpfiff"])
    }

    /// Pause ist nur ein Zeitpunkt (E30): Phase und Spielzeit sind mit und ohne Pausen gleich.
    @Test func pausesAreOnlyMarkers() {
        let withPauses = timeline(complete + [event(.pause, 20), event(.pause, 30), event(.custom, 70, note: "Wechsel")])
        let without = timeline(complete.filter { $0.kind != .pause })
        for minute in stride(from: -5.0, through: 120, by: 2.5) {
            #expect(withPauses.playTime(at: at(minute)) == without.playTime(at: at(minute)))
            #expect(withPauses.phase(at: at(minute)) == without.phase(at: at(minute)))
        }
        #expect(withPauses.displayEntries == ["20' Pause", "30' Pause", "45' Halbzeit (Pause 15 min)", "55' Wechsel", "62' Pause", "90' Abpfiff"])
    }

    /// Bereinigen ändert die Rohdaten nie – auch nicht über Kodieren hinweg (nichts gekürzt, Reihenfolge wie gespeichert).
    @Test func rawEventsSurviveEncoding() throws {
        let halftime = event(.firstHalfEnd, 45)
        let raw = [event(.matchEnd, -1), halftime, event(.matchStart, 0), halftime, event(.pause, 200)]
        let match = timeline(raw)
        _ = match.cleanedEvents
        let decoded = try JSONDecoder().decode(MatchTimeline.self, from: JSONEncoder().encode(match))
        #expect(decoded == match)
        #expect(decoded.events == raw)
    }
}

// MARK: - Gespeichertes Format

struct MatchTimelineCodingTests {
    /// Unbekannte Art/Quelle einer neueren Version: lesbar (als Notiz bzw. manuell) und die Art wird unverändert zurückgeschrieben.
    @Test func unknownKindOfNewerVersionSurvivesReencoding() throws {
        let id = UUID(), goal = UUID()
        let decoded = try decode(#"""
        {"id":"\#(id)","activitySessionID":"\#(sessionID)","updatedAt":815000000,"events":[
          {"id":"\#(UUID())","date":815000000,"kind":"matchStart","source":"watch"},
          {"id":"\#(goal)","date":815001200,"kind":"goal","source":"coachTablet","note":"1:0","player":"Nr. 9"}]}
        """#)
        let newer = try #require(decoded.events.first { $0.id == goal })
        #expect(newer.kind == .custom)
        #expect(newer.rawKind == "goal")
        #expect(newer.source == .manual)
        #expect(decoded.displayEntries == ["20' 1:0", "Abpfiff nicht erfasst"])

        let json = try #require(String(data: JSONEncoder().encode(decoded), encoding: .utf8))
        #expect(json.contains(#""kind":"goal""#))
        let again = try JSONDecoder().decode(MatchTimeline.self, from: Data(json.utf8))
        #expect(again == decoded)
        #expect(again.events.first { $0.id == goal }?.rawKind == "goal")
    }

    /// Ein kaputtes Einzelereignis fällt weg, der Rest der Timeline bleibt; kaputtes optionales Feld → nil;
    /// fehlendes updatedAt → ältester möglicher Stand.
    @Test func brokenEventLeavesRestIntact() throws {
        let start = UUID(), note = UUID(), end = UUID()
        let decoded = try decode(#"""
        {"id":"\#(UUID())","activitySessionID":"\#(sessionID)","events":[
          {"id":"\#(start)","date":815000000,"kind":"matchStart","source":"watch"},
          {"id":"kaputt","date":815000100,"kind":"pause","source":"watch"},
          {"id":"\#(UUID())","kind":"pause","source":"watch"},
          {"id":"\#(UUID())","date":"gestern","kind":"pause"},
          {"id":"\#(UUID())","date":815000300,"kind":7},
          {"id":"\#(note)","date":815000600,"kind":"custom","source":"watch","note":5},
          42,
          {"id":"\#(end)","date":815005400,"kind":"matchEnd","source":"phone"}]}
        """#)
        #expect(decoded.activitySessionID == sessionID)
        #expect(decoded.events.map(\.id) == [start, note, end]) // kaputte Notiz → nil, das Ereignis bleibt
        #expect(decoded.events.map(\.source) == [.watch, .watch, .phone])
        #expect(decoded.events[1].note == nil)
        #expect(decoded.updatedAt == .distantPast)
        #expect(decoded.displayEntries == ["10' Ereignis", "90' Abpfiff"])
    }

    /// Ohne Zuordnung zur Einheit ist eine Timeline wertlos: fehlt id oder activitySessionID, ist sie unlesbar.
    @Test func decodingNeedsIdAndSession() {
        #expect(throws: (any Error).self) { try decode(#"{"id":"\#(UUID())","events":[]}"#) }
        #expect(throws: (any Error).self) { try decode(#"{"activitySessionID":"\#(sessionID)","events":[]}"#) }
    }

    @Test func encodingRoundTrips() throws {
        let match = MatchTimeline(activitySessionID: sessionID, events: complete + [event(.custom, 30, note: "Wechsel")],
                                  updatedAt: Date(timeIntervalSinceReferenceDate: 815_010_000.25))
        #expect(try JSONDecoder().decode(MatchTimeline.self, from: JSONEncoder().encode(match)) == match)
    }

    /// Transport per WatchConnectivity: nur Property-List-Typen, verlustfrei, fremde Nachrichten werden nicht als Timeline gelesen.
    @Test func userInfoRoundTrip() throws {
        let match = MatchTimeline(activitySessionID: sessionID, events: complete + [event(.custom, 30, note: "Wechsel")], updatedAt: .now)
        _ = try PropertyListSerialization.data(fromPropertyList: match.userInfo, format: .binary, options: 0)
        #expect(Array(match.userInfo.keys) == ["matchTimeline"]) // Vertrag Watch ↔ iPhone, auch zwischen App-Versionen
        #expect(MatchTimeline(userInfo: match.userInfo) == match)

        let feedback = TrainingFeedback.rating(sessionID, 7)
        #expect(MatchTimeline(userInfo: feedback.userInfo) == nil)
        #expect(TrainingFeedback(userInfo: match.userInfo) == nil)
        #expect(MatchTimeline(userInfo: [:]) == nil)
        #expect(MatchTimeline(userInfo: ["matchTimeline": "kein Data"]) == nil)
        #expect(MatchTimeline(userInfo: ["matchTimeline": Data("kaputt".utf8)]) == nil)
    }

    @Test func onlyMatchesAreMatches() {
        #expect(SessionType.allCases.filter(\.isMatch) == [.match, .friendly])
    }
}
