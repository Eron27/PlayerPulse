import Foundation
import OSLog
import WatchConnectivity

/// Ausgang für RPE-Bewertungen: Jede Bewertung bleibt lokal gespeichert, bis WatchConnectivity die Zustellung bestätigt.
/// Unbestätigtes wird bei Aktivierung und bei jedem Öffnen der App erneut gesendet – mindestens einmal zugestellt;
/// Duplikate verwirft das iPhone (FeedbackStore.save).
final class FeedbackOutbox {
    static let shared = FeedbackOutbox(
        defaults: .standard,
        transfer: { WCSession.default.transferUserInfo($0) },
        outstanding: { WCSession.default.outstandingUserInfoTransfers.map(\.userInfo) },
        isActivated: { WCSession.default.activationState == .activated }
    )

    private static let key = "pendingFeedback"
    private let defaults: UserDefaults
    private let transfer: ([String: Any]) -> Void
    private let outstanding: () -> [[String: Any]]
    private let isActivated: () -> Bool

    init(
        defaults: UserDefaults,
        transfer: @escaping ([String: Any]) -> Void,
        outstanding: @escaping () -> [[String: Any]],
        isActivated: @escaping () -> Bool
    ) {
        self.defaults = defaults
        self.transfer = transfer
        self.outstanding = outstanding
        self.isActivated = isActivated
    }

    private(set) var pending: [TrainingFeedback] {
        get { defaults.data(forKey: Self.key).flatMap { try? JSONDecoder().decode([TrainingFeedback].self, from: $0) } ?? [] }
        set { defaults.set(try? JSONEncoder().encode(newValue), forKey: Self.key) }
    }

    func send(_ feedback: TrainingFeedback) {
        pending = pending.filter { $0.workoutID != feedback.workoutID } + [feedback]
        guard isActivated() else {
            Log.sync.notice("WatchConnectivity noch nicht aktiv – Bewertung wartet im Ausgang: \(feedback.workoutID.uuidString, privacy: .public)")
            return
        }
        transfer(feedback.userInfo)
        Log.sync.info("Bewertung gesendet: \(feedback.workoutID.uuidString, privacy: .public)")
    }

    /// Rückmeldung des Systems zu einer Übertragung. Nur bei Erfolg und nur exakt diese Fassung verlässt den Ausgang.
    func confirm(_ userInfo: [String: Any], error: Error?) {
        guard let sent = TrainingFeedback(userInfo: userInfo) else { return }
        if let error {
            Log.sync.error("Übertragung fehlgeschlagen, bleibt im Ausgang: \(sent.workoutID.uuidString, privacy: .public) – \(error.localizedDescription, privacy: .public)")
            return
        }
        pending.removeAll { $0 == sent }
        Log.sync.info("Zustellung bestätigt: \(sent.workoutID.uuidString, privacy: .public)")
    }

    /// Sendet alles Unbestätigte erneut, was das System nicht ohnehin noch überträgt.
    func resendPending() {
        guard isActivated() else { return }
        // Genauer Inhalt statt nur workoutID: Eine korrigierte Fassung wartet nicht auf die noch laufende alte.
        let inFlight = outstanding().compactMap { TrainingFeedback(userInfo: $0) }
        for feedback in pending where !inFlight.contains(feedback) {
            transfer(feedback.userInfo)
            Log.sync.info("Ausstehende Bewertung erneut gesendet: \(feedback.workoutID.uuidString, privacy: .public)")
        }
    }
}
