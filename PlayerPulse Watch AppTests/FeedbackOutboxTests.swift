import Foundation
import Testing
@testable import PlayerPulse_Watch_App

/// Watch-Ausgang: Eine Bewertung bleibt in `pending`, bis WatchConnectivity die Zustellung bestätigt – auch über einen
/// Neustart der App hinweg. WCSession gibt es im Test nicht: Übertragen, laufende Transfers und Aktivierung sind Attrappen.
@MainActor
final class FeedbackOutboxTests {
    private struct TransferFailed: Error {}

    /// Stellvertreter für WCSession.default.
    private final class FakeSession {
        var activated = true
        var transferred: [[String: Any]] = []
        var outstanding: [[String: Any]] = []
    }

    private let suiteName = "FeedbackOutboxTests-\(UUID().uuidString)"
    private let defaults: UserDefaults
    private let session = FakeSession()
    private let start = Date(timeIntervalSinceReferenceDate: 815_000_000)

    init() {
        defaults = UserDefaults(suiteName: suiteName)!
    }

    deinit {
        UserDefaults.standard.removePersistentDomain(forName: suiteName)
    }

    /// Neue Instanz mit denselben defaults = App-Neustart.
    private func makeOutbox() -> FeedbackOutbox {
        let session = session
        return FeedbackOutbox(
            defaults: defaults,
            transfer: { session.transferred.append($0) },
            outstanding: { session.outstanding },
            isActivated: { session.activated }
        )
    }

    private func rating(_ rpe: Int, id: UUID = UUID(), ratedAfter seconds: TimeInterval = 5400) throws -> TrainingFeedback {
        try #require(TrainingFeedback(workoutID: id, rpe: rpe, date: start, type: .training, ratedAt: start.addingTimeInterval(seconds)))
    }

    private var transferred: [TrainingFeedback?] {
        session.transferred.map(TrainingFeedback.init(userInfo:))
    }

    @Test func sendKeepsRatingPendingAndTransfersWhenActivated() throws {
        let outbox = makeOutbox()
        let feedback = try rating(7)
        outbox.send(feedback)

        #expect(outbox.pending == [feedback])
        #expect(transferred == [feedback])
    }

    /// Vor der Aktivierung würde WCSession die Übertragung verwerfen: Die Bewertung wartet und geht danach raus.
    @Test func sendBeforeActivationWaitsForResend() throws {
        session.activated = false
        let outbox = makeOutbox()
        let feedback = try rating(7)
        outbox.send(feedback)
        #expect(outbox.pending == [feedback])
        #expect(session.transferred.isEmpty)

        outbox.resendPending()
        #expect(session.transferred.isEmpty) // immer noch nicht aktiviert

        session.activated = true
        outbox.resendPending()
        #expect(transferred == [feedback])
        #expect(outbox.pending == [feedback]) // erst die Bestätigung räumt auf
    }

    /// App beendet, bevor das iPhone bestätigt hat: Der nächste Start kennt die Bewertung noch und sendet sie erneut.
    @Test func pendingSurvivesRelaunch() throws {
        let feedback = try rating(7, ratedAfter: Date.now.timeIntervalSince(start)) // wie WorkoutManager.rate: ratedAt = jetzt
        session.activated = false
        makeOutbox().send(feedback)

        session.activated = true
        let relaunched = makeOutbox()
        #expect(relaunched.pending == [feedback])
        relaunched.resendPending()
        #expect(transferred == [feedback])
    }

    @Test func confirmWithoutErrorRemovesRating() throws {
        let outbox = makeOutbox()
        let feedback = try rating(7)
        outbox.send(feedback)
        outbox.confirm(try #require(session.transferred.first), error: nil)

        #expect(outbox.pending.isEmpty)
        #expect(makeOutbox().pending.isEmpty)
    }

    /// Gescheiterte Übertragung: behalten, damit resendPending sie beim nächsten Mal erneut schickt.
    @Test func confirmWithErrorKeepsRating() throws {
        let outbox = makeOutbox()
        let feedback = try rating(7)
        outbox.send(feedback)
        outbox.confirm(try #require(session.transferred.first), error: TransferFailed())

        #expect(outbox.pending == [feedback])
        #expect(makeOutbox().pending == [feedback])
        session.transferred = []
        outbox.resendPending()
        #expect(transferred == [feedback])
    }

    /// Korrigiert, während die erste Fassung noch unterwegs war: Deren Bestätigung darf die neuere nicht löschen.
    @Test func confirmOfOlderVersionKeepsNewerRating() throws {
        let id = UUID()
        let first = try rating(5, id: id)
        let corrected = try rating(8, id: id, ratedAfter: 6000)
        let outbox = makeOutbox()
        outbox.send(first)
        outbox.send(corrected)

        outbox.confirm(first.userInfo, error: nil)
        #expect(outbox.pending == [corrected])
        #expect(makeOutbox().pending == [corrected])

        outbox.confirm(corrected.userInfo, error: nil)
        #expect(outbox.pending.isEmpty)
    }

    /// Fremde oder kaputte Rückmeldungen ändern nichts.
    @Test func confirmIgnoresUnreadableUserInfo() throws {
        let outbox = makeOutbox()
        let feedback = try rating(7)
        outbox.send(feedback)
        outbox.confirm([:], error: nil)
        outbox.confirm(["feedback": Data("kaputt".utf8)], error: nil)
        outbox.confirm(try rating(7).userInfo, error: nil) // anderes Workout
        #expect(outbox.pending == [feedback])
    }

    /// Was das System noch überträgt (auch aus einem früheren App-Start), nicht doppelt anstoßen.
    @Test func resendSkipsTransfersStillInFlight() throws {
        session.activated = false
        let outbox = makeOutbox()
        let inFlight = try rating(5)
        let waiting = try rating(8)
        outbox.send(inFlight)
        outbox.send(waiting)

        session.outstanding = [inFlight.userInfo]
        session.activated = true
        outbox.resendPending()
        #expect(transferred == [waiting])
        #expect(Set(outbox.pending.map(\.workoutID)) == [inFlight.workoutID, waiting.workoutID])
    }

    /// Zweimal bewertet: ein Eintrag je Workout (der neueste), beide Fassungen wurden gesendet.
    @Test func sendingSameWorkoutTwiceKeepsOnePendingEntry() throws {
        let id = UUID()
        let first = try rating(5, id: id)
        let corrected = try rating(8, id: id, ratedAfter: 6000)
        let other = try rating(3)
        let outbox = makeOutbox()
        outbox.send(first)
        outbox.send(other)
        outbox.send(corrected)

        #expect(outbox.pending.count == 2)
        #expect(outbox.pending.filter { $0.workoutID == id } == [corrected])
        #expect(makeOutbox().pending.filter { $0.workoutID == id } == [corrected])
        #expect(transferred == [first, other, corrected])
    }

    /// Unlesbarer Ausgang in den defaults: leer starten statt abstürzen; neue Bewertungen gehen trotzdem raus.
    @Test func unreadableStoredOutboxStartsEmpty() throws {
        defaults.set(Data("kaputt".utf8), forKey: "pendingFeedback")
        let outbox = makeOutbox()
        #expect(outbox.pending.isEmpty)

        let feedback = try rating(7)
        outbox.send(feedback)
        #expect(makeOutbox().pending == [feedback])
        #expect(transferred == [feedback])
    }
}
