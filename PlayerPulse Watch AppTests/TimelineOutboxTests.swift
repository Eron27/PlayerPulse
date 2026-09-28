import Foundation
import Testing
@testable import PlayerPulse_Watch_App

/// Watch-Ausgang für Match-Timelines (Phase 5.7): gleiche Regeln wie für die RPE – eine Timeline bleibt in `pending`, bis
/// WatchConnectivity die Zustellung bestätigt, auch über einen Neustart hinweg; pro Einheit wartet nur die neueste Fassung.
/// Dazu: Bewertungs- und Timeline-Ausgang teilen sich WCSession und UserDefaults, dürfen sich aber nicht gegenseitig stören.
@MainActor
final class TimelineOutboxTests {
    private struct TransferFailed: Error {}

    /// Stellvertreter für WCSession.default – beide Ausgänge senden über dieselbe Sitzung.
    private final class FakeSession {
        var activated = true
        var transferred: [[String: Any]] = []
        var outstanding: [[String: Any]] = []
    }

    private let suiteName = "TimelineOutboxTests-\(UUID().uuidString)"
    private let defaults: UserDefaults
    private let session = FakeSession()
    private let kickoff = Date(timeIntervalSinceReferenceDate: 815_000_000)

    init() {
        defaults = UserDefaults(suiteName: suiteName)!
    }

    deinit {
        UserDefaults.standard.removePersistentDomain(forName: suiteName)
    }

    /// Neue Instanz mit denselben defaults = App-Neustart.
    private func makeOutbox<Item: OutboxItem>(_: Item.Type) -> Outbox<Item> {
        let session = session
        return Outbox<Item>(
            defaults: defaults,
            transfer: { session.transferred.append($0) },
            outstanding: { session.outstanding },
            isActivated: { session.activated }
        )
    }

    private func makeOutbox() -> TimelineOutbox {
        makeOutbox(MatchTimeline.self)
    }

    private func timeline(_ workoutID: UUID = UUID(), updatedAfter minutes: Double = 110, ended: Bool = true) -> MatchTimeline {
        var events = [MatchTimeline.Event(date: kickoff, kind: .matchStart, source: .watch),
                      MatchTimeline.Event(date: kickoff.addingTimeInterval(45 * 60), kind: .firstHalfEnd, source: .watch)]
        if ended { events.append(MatchTimeline.Event(date: kickoff.addingTimeInterval(105 * 60), kind: .matchEnd, source: .watch)) }
        return MatchTimeline(activitySessionID: workoutID, events: events, updatedAt: kickoff.addingTimeInterval(minutes * 60))
    }

    private var transferredTimelines: [MatchTimeline?] {
        session.transferred.map(MatchTimeline.init(userInfo:))
    }

    @Test func sendKeepsTimelinePendingAndTransfersWhenActivated() {
        let outbox = makeOutbox()
        let sent = timeline()
        outbox.send(sent)
        #expect(outbox.pending == [sent])
        #expect(transferredTimelines == [sent])
    }

    /// App beendet, bevor das iPhone bestätigt hat: Der nächste Start kennt die Timeline noch und sendet sie erneut.
    @Test func pendingSurvivesRelaunch() {
        let sent = MatchTimeline(activitySessionID: UUID(), events: timeline().events, updatedAt: .now) // wie WorkoutManager.finish
        session.activated = false
        makeOutbox().send(sent)
        #expect(session.transferred.isEmpty)

        session.activated = true
        let relaunched = makeOutbox()
        #expect(relaunched.pending == [sent])
        relaunched.resendPending()
        #expect(transferredTimelines == [sent])
    }

    @Test func confirmWithoutErrorRemovesTimeline() throws {
        let outbox = makeOutbox()
        outbox.send(timeline())
        outbox.confirm(try #require(session.transferred.first), error: nil)
        #expect(outbox.pending.isEmpty)
        #expect(makeOutbox().pending.isEmpty)
    }

    /// Gescheiterte Übertragung: behalten und beim nächsten resend erneut schicken.
    @Test func confirmWithErrorKeepsTimeline() throws {
        let outbox = makeOutbox()
        let sent = timeline()
        outbox.send(sent)
        outbox.confirm(try #require(session.transferred.first), error: TransferFailed())
        #expect(makeOutbox().pending == [sent])
        session.transferred = []
        outbox.resendPending()
        #expect(transferredTimelines == [sent])
    }

    /// Neuere Fassung derselben Einheit, während die ältere noch unterwegs war: Deren Bestätigung löscht die neuere nicht.
    @Test func confirmOfOlderVersionKeepsNewerTimeline() {
        let id = UUID()
        let first = timeline(id, ended: false), corrected = timeline(id, updatedAfter: 130)
        let outbox = makeOutbox()
        outbox.send(first)
        outbox.send(corrected)
        #expect(outbox.pending == [corrected])

        outbox.confirm(first.userInfo, error: nil)
        #expect(makeOutbox().pending == [corrected])
        outbox.confirm(corrected.userInfo, error: nil)
        #expect(outbox.pending.isEmpty)
    }

    /// Pro Einheit (activitySessionID) nur die neueste Fassung; andere Einheiten bleiben, alle Fassungen wurden gesendet.
    @Test func onePendingTimelinePerSession() {
        let id = UUID()
        let first = timeline(id, ended: false), other = timeline(), corrected = timeline(id, updatedAfter: 130)
        let outbox = makeOutbox()
        outbox.send(first)
        outbox.send(other)
        outbox.send(corrected)
        #expect(outbox.pending.count == 2)
        #expect(makeOutbox().pending.filter { $0.activitySessionID == id } == [corrected])
        #expect(transferredTimelines == [first, other, corrected])
    }

    /// Was das System noch überträgt, nicht doppelt anstoßen – eine laufende Bewertung hält keine Timeline zurück.
    @Test func resendSkipsTimelinesStillInFlight() throws {
        session.activated = false
        let outbox = makeOutbox()
        let inFlight = timeline(), waiting = timeline()
        outbox.send(inFlight)
        outbox.send(waiting)
        let rating = try #require(TrainingFeedback(workoutID: waiting.activitySessionID, rpe: 7, date: kickoff, type: .match))
        session.outstanding = [inFlight.userInfo, rating.userInfo]
        session.activated = true
        outbox.resendPending()
        #expect(transferredTimelines == [waiting])
    }

    /// Korrigierte Fassung, während die alte noch übertragen wird: Die neue wartet nicht auf die alte (Vergleich nach Inhalt, nicht ID).
    @Test func resendSendsNewerVersionWhileOlderIsInFlight() {
        let id = UUID()
        let first = timeline(id, ended: false), corrected = timeline(id, updatedAfter: 130)
        session.activated = false
        let outbox = makeOutbox()
        outbox.send(first)
        outbox.send(corrected)
        session.outstanding = [first.userInfo]
        session.activated = true
        outbox.resendPending()
        #expect(transferredTimelines == [corrected])
    }

    /// Unlesbarer Ausgang in den defaults: leer starten statt abstürzen; neue Timelines gehen trotzdem raus.
    @Test func unreadableStoredOutboxStartsEmpty() {
        defaults.set(Data("kaputt".utf8), forKey: MatchTimeline.outboxKey)
        let outbox = makeOutbox()
        #expect(outbox.pending.isEmpty)
        let sent = timeline()
        outbox.send(sent)
        #expect(makeOutbox().pending == [sent])
    }

    // MARK: - Zusammenspiel mit dem Bewertungs-Ausgang

    /// Verschiedene UserDefaults-Schlüssel; der Bewertungs-Ausgang behält seinen bisherigen Schlüssel (wartende Bewertungen
    /// einer älteren App-Version gehen beim Update nicht verloren).
    @Test func outboxesUseSeparateKeys() {
        #expect(TrainingFeedback.outboxKey == "pendingFeedback")
        #expect(MatchTimeline.outboxKey != TrainingFeedback.outboxKey)
    }

    /// Bewertung und Timeline desselben Workouts (gleiche ID!) liegen nebeneinander; jede Bestätigung räumt nur ihren Ausgang auf.
    @Test func feedbackAndTimelineDoNotInterfere() throws {
        let workoutID = UUID()
        let match = timeline(workoutID)
        let rating = try #require(TrainingFeedback(workoutID: workoutID, rpe: 8, date: kickoff, type: .match))
        let timelines = makeOutbox(MatchTimeline.self), ratings = makeOutbox(TrainingFeedback.self)
        timelines.send(match)
        ratings.send(rating)
        #expect(makeOutbox(MatchTimeline.self).pending == [match])
        #expect(makeOutbox(TrainingFeedback.self).pending == [rating])

        // Fremde Bestätigungen (wie Outboxes.confirm: jede Rückmeldung geht an beide Ausgänge) ändern nichts.
        timelines.confirm(rating.userInfo, error: nil)
        ratings.confirm(match.userInfo, error: nil)
        #expect(timelines.pending == [match])
        #expect(ratings.pending == [rating])

        timelines.confirm(match.userInfo, error: nil)
        #expect(timelines.pending.isEmpty)
        #expect(makeOutbox(TrainingFeedback.self).pending == [rating])
        ratings.confirm(rating.userInfo, error: nil)
        #expect(ratings.pending.isEmpty)
    }

    /// Kaputte oder fremde Rückmeldungen ändern nichts.
    @Test func confirmIgnoresUnreadableUserInfo() {
        let outbox = makeOutbox()
        let sent = timeline()
        outbox.send(sent)
        outbox.confirm([:], error: nil)
        outbox.confirm(["matchTimeline": Data("kaputt".utf8)], error: nil)
        outbox.confirm(timeline().userInfo, error: nil) // andere Einheit
        #expect(outbox.pending == [sent])
    }

    /// Resend beider Ausgänge schickt jede Art genau einmal – keine Timeline über den Bewertungs-Ausgang und umgekehrt.
    @Test func resendOfBothOutboxesSendsEachItemOnce() throws {
        session.activated = false
        let match = timeline()
        let rating = try #require(TrainingFeedback(workoutID: match.activitySessionID, rpe: 6, date: kickoff, type: .friendly))
        makeOutbox(MatchTimeline.self).send(match)
        makeOutbox(TrainingFeedback.self).send(rating)

        session.activated = true
        makeOutbox(TrainingFeedback.self).resendPending()
        makeOutbox(MatchTimeline.self).resendPending()
        #expect(session.transferred.compactMap(TrainingFeedback.init(userInfo:)) == [rating])
        #expect(session.transferred.compactMap(MatchTimeline.init(userInfo:)) == [match])
        #expect(session.transferred.count == 2)
    }
}
