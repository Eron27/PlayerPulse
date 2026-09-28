import Foundation
import OSLog
import WatchConnectivity

/// Ein Eintrag, den die Watch per WatchConnectivity ans iPhone schickt: RPE-Bewertung oder Match-Timeline.
nonisolated protocol OutboxItem: Codable, Equatable {
    /// UserDefaults-Schlüssel des jeweiligen Ausgangs – getrennt, damit sich die Ausgänge nicht stören.
    static var outboxKey: String { get }
    /// Pro ID wartet nur die neueste Fassung (z. B. korrigierte Bewertung).
    var outboxID: UUID { get }
    var userInfo: [String: Any] { get }
    init?(userInfo: [String: Any])
}

nonisolated extension TrainingFeedback: OutboxItem {
    static let outboxKey = "pendingFeedback"
    var outboxID: UUID { workoutID }
}

nonisolated extension MatchTimeline: OutboxItem {
    static let outboxKey = "pendingTimelines"
    var outboxID: UUID { activitySessionID }
}

typealias FeedbackOutbox = Outbox<TrainingFeedback>
typealias TimelineOutbox = Outbox<MatchTimeline>

/// Die beiden Ausgänge der App (generische Typen können keine `static let shared` haben).
enum Outboxes {
    static let feedback = FeedbackOutbox.live()
    static let timeline = TimelineOutbox.live()

    static func resendPending() {
        feedback.resendPending()
        timeline.resendPending()
    }

    /// Rückmeldung des Systems → an den Ausgang, zu dem der Eintrag gehört.
    static func confirm(_ userInfo: [String: Any], error: Error?) {
        feedback.confirm(userInfo, error: error)
        timeline.confirm(userInfo, error: error)
    }
}

/// Ausgang Watch → iPhone: Jeder Eintrag bleibt lokal gespeichert, bis WatchConnectivity die Zustellung bestätigt.
/// Unbestätigtes wird bei Aktivierung und bei jedem Öffnen der App erneut gesendet – mindestens einmal zugestellt;
/// Duplikate verwirft das iPhone (Konfliktregel der Stores).
final class Outbox<Item: OutboxItem> {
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

    static func live() -> Outbox {
        Outbox(
            defaults: .standard,
            transfer: { WCSession.default.transferUserInfo($0) },
            outstanding: { WCSession.default.outstandingUserInfoTransfers.map(\.userInfo) },
            isActivated: { WCSession.default.activationState == .activated }
        )
    }

    private(set) var pending: [Item] {
        get { defaults.data(forKey: Item.outboxKey).flatMap { try? JSONDecoder().decode([Item].self, from: $0) } ?? [] }
        set { defaults.set(try? JSONEncoder().encode(newValue), forKey: Item.outboxKey) }
    }

    func send(_ item: Item) {
        pending = pending.filter { $0.outboxID != item.outboxID } + [item]
        guard isActivated() else {
            Log.sync.notice("WatchConnectivity noch nicht aktiv – Eintrag wartet im Ausgang: \(item.outboxID.uuidString, privacy: .public)")
            return
        }
        transfer(item.userInfo)
        Log.sync.info("Gesendet: \(item.outboxID.uuidString, privacy: .public)")
    }

    /// Rückmeldung des Systems zu einer Übertragung. Nur bei Erfolg und nur exakt diese Fassung verlässt den Ausgang;
    /// Einträge anderer Art (anderer Ausgang) werden ignoriert.
    func confirm(_ userInfo: [String: Any], error: Error?) {
        guard let sent = Item(userInfo: userInfo) else { return }
        if let error {
            Log.sync.error("Übertragung fehlgeschlagen, bleibt im Ausgang: \(sent.outboxID.uuidString, privacy: .public) – \(error.localizedDescription, privacy: .public)")
            return
        }
        pending.removeAll { $0 == sent }
        Log.sync.info("Zustellung bestätigt: \(sent.outboxID.uuidString, privacy: .public)")
    }

    /// Sendet alles Unbestätigte erneut, was das System nicht ohnehin noch überträgt.
    func resendPending() {
        guard isActivated() else { return }
        // Genauer Inhalt statt nur ID: Eine korrigierte Fassung wartet nicht auf die noch laufende alte.
        let inFlight = outstanding().compactMap(Item.init(userInfo:))
        for item in pending where !inFlight.contains(item) {
            transfer(item.userInfo)
            Log.sync.info("Ausstehend erneut gesendet: \(item.outboxID.uuidString, privacy: .public)")
        }
    }
}
