import Foundation
import Testing
@testable import PlayerPulse

// Hotfix nach Phase 12.9 (E59): Testspiel ohne automatisches Aufwärmen; alte Testspiele mit Aufwärmen lassen sich
// nachträglich korrigieren – nur die Zuordnung, nie die Rohdaten.

private let t0 = Date(timeIntervalSinceReferenceDate: 815_000_000)

private func at(_ minutes: Double) -> Date { t0.addingTimeInterval(minutes * 60) }

/// Altes Testspiel wie vom Bug aufgezeichnet: Aufwärmen 18:32 → Anpfiff 18:47 → Halbzeit 19:02 → 2. HZ 19:10 → Abpfiff 19:28.
private func legacyFriendly() -> MatchTimeline {
    MatchTimeline(activitySessionID: UUID(), events: [
        .init(date: at(0), kind: .warmupStart, source: .watch),
        .init(date: at(15), kind: .matchStart, source: .watch),
        .init(date: at(30), kind: .firstHalfEnd, source: .watch),
        .init(date: at(38), kind: .secondHalfStart, source: .watch),
        .init(date: at(56), kind: .matchEnd, source: .watch),
    ], updatedAt: at(56))
}

struct FriendlyStartTests {
    /// 1–4: Neues Testspiel startet direkt mit Anpfiff – kein Aufwärm-Zustand, kein Aufwärm-Abschnitt, kein Anpfiff-Tipp nötig.
    @Test func friendlyStartsWithoutWarmup() throws {
        let timeline = try #require(MatchTimeline.started(type: .friendly, at: t0))
        #expect(timeline.warmupStart == nil)
        #expect(timeline.kickoff == t0)
        #expect(timeline.phase(at: t0) == .firstHalf)
        #expect(timeline.phase(at: at(10)) == .firstHalf)
        #expect(timeline.warmupDuration == nil)
        #expect(!timeline.segments(end: at(30)).contains { $0.title == "Aufwärmen" })
        #expect(timeline.playTime(at: at(10)) == TimeInterval(600))
        #expect(!timeline.canAssignWarmupToFirstHalf)
    }

    /// 6: Spiel unverändert – beginnt mit dem Aufwärmen, Anpfiff per Button (E31).
    @Test func matchStillStartsWithWarmup() throws {
        let timeline = try #require(MatchTimeline.started(type: .match, at: t0))
        #expect(timeline.warmupStart == t0 && timeline.kickoff == nil)
        #expect(timeline.phase(at: at(5)) == .warmup)
    }

    /// 5, 7: Training und Individuell ohne Timeline – unverändert.
    @Test func otherTypesHaveNoTimeline() {
        #expect(MatchTimeline.started(type: .training, at: t0) == nil)
        #expect(MatchTimeline.started(type: .individual, at: t0) == nil)
    }

    /// 8: Die Aufwärm-Logik selbst bleibt unverändert – eine Timeline mit Aufwärmbeginn verhält sich wie bisher.
    @Test func warmupLogicUnchanged() {
        let timeline = legacyFriendly()
        #expect(timeline.phase(at: at(5)) == .warmup)
        #expect(timeline.warmupDuration == TimeInterval(15 * 60))
    }
}

struct WarmupCorrectionTests {
    /// 9, 10, 12–14: Aufwärmen → 1. Halbzeit; Halbzeitpause und 2. Halbzeit bleiben getrennt und unverändert.
    @Test func warmupBecomesFirstHalf() {
        let original = legacyFriendly()
        #expect(original.canAssignWarmupToFirstHalf)
        #expect(original.segments(end: at(56)).map(\.title) == ["Aufwärmen", "1. Halbzeit", "Halbzeitpause", "2. Halbzeit"])

        let corrected = original.assigningWarmupToFirstHalf(at: at(100))
        let segments = corrected.segments(end: at(56))
        #expect(segments.map(\.title) == ["1. Halbzeit", "Halbzeitpause", "2. Halbzeit"])
        #expect(segments[0].start == at(0) && segments[0].end == at(30))
        #expect(segments[1].start == at(30) && segments[1].end == at(38))
        #expect(segments[2].start == at(38) && segments[2].end == at(56))
        #expect(corrected.kickoff == at(0))
        #expect(corrected.phase(at: at(5)) == .firstHalf)
        #expect(corrected.warmupDuration == 0)
        // Nettospielzeit enthält jetzt die frühere Aufwärmzeit: 30 + 18 min.
        #expect(corrected.playTime(at: at(56)) == TimeInterval(48 * 60))
        #expect(corrected.displayEntries.first == "\(MatchTimeline.warmupAssignedNote) (korrigiert)")
        #expect(!corrected.displayEntries.contains { $0.hasPrefix("Aufwärmen ") && $0.hasSuffix(" min") })
    }

    /// 11, 16: Keine Rohdaten verloren oder verändert – nur ein Ereignis angehängt, nichts Neues erfunden.
    @Test func rawEventsArePreserved() {
        let original = legacyFriendly()
        let corrected = original.assigningWarmupToFirstHalf(at: at(100))
        #expect(Array(corrected.events.prefix(original.events.count)) == original.events)
        #expect(corrected.events.count == original.events.count + 1)
        let added = corrected.events.last
        #expect(added?.kind == .matchStart && added?.date == at(0) && added?.source == .phone)
        #expect(corrected.id == original.id && corrected.activitySessionID == original.activitySessionID)
        // Neuer Stand gewinnt beim Speichern (Konfliktregel E10).
        #expect(corrected.updatedAt > original.updatedAt)
    }

    /// 17: Mehrfach anwenden erzeugt keine doppelten Abschnitte oder Ereignisse.
    @Test func idempotent() {
        let once = legacyFriendly().assigningWarmupToFirstHalf(at: at(100))
        let twice = once.assigningWarmupToFirstHalf(at: at(200))
        #expect(twice == once)
        #expect(twice.segments(end: at(56)).count == 3)
    }

    /// Zurücknehmen stellt den Originalzustand wieder her (bis auf den Bearbeitungszeitpunkt).
    @Test func undoRestoresOriginal() {
        let original = legacyFriendly()
        let restored = original.assigningWarmupToFirstHalf(at: at(100)).undoingWarmupAssignment(at: at(200))
        #expect(restored.events == original.events)
        #expect(restored.segments(end: at(56)) == original.segments(end: at(56)))
        #expect(!restored.warmupAssignedToFirstHalf && restored.canAssignWarmupToFirstHalf)
    }

    /// Aufgezeichnet nur mit Aufwärmen (kein Anpfiff gedrückt): danach ist die ganze Zeit 1. Halbzeit.
    @Test func warmupWithoutKickoff() {
        let onlyWarmup = MatchTimeline(activitySessionID: UUID(), events: [.init(date: at(0), kind: .warmupStart, source: .watch)])
        #expect(onlyWarmup.canAssignWarmupToFirstHalf)
        let corrected = onlyWarmup.assigningWarmupToFirstHalf(at: at(100))
        #expect(corrected.segments(end: at(40)).map(\.title) == ["1. Halbzeit"])
        #expect(corrected.kickoff == at(0))
    }

    /// 15: Rückwärtskompatibel – die korrigierte Timeline wird mit dem bestehenden Format gespeichert und gelesen,
    /// ältere Timelines ohne Aufwärmbeginn bieten keine Korrektur an.
    @Test func codableRoundTripAndLegacy() throws {
        let corrected = legacyFriendly().assigningWarmupToFirstHalf(at: at(100))
        let decoded = try JSONDecoder().decode(MatchTimeline.self, from: JSONEncoder().encode(corrected))
        #expect(decoded == corrected && decoded.warmupAssignedToFirstHalf)
        let preWarmup = MatchTimeline(activitySessionID: UUID(), events: [.init(date: at(0), kind: .matchStart, source: .watch)])
        #expect(!preWarmup.canAssignWarmupToFirstHalf && preWarmup.assigningWarmupToFirstHalf() == preWarmup)
    }

    /// Spielabschnitte: Ohne Aufwärm-Korrektur bleibt die Darstellung eines echten Spiels mit Aufwärmen unverändert.
    @Test func matchWithWarmupUnchangedWithoutCorrection() {
        let match = legacyFriendly()
        #expect(match.displayEntries.first == "Aufwärmen 15 min")
        #expect(!match.warmupAssignedToFirstHalf)
    }
}
