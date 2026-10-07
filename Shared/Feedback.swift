import Foundation
import OSLog

/// Subjektive Rückmeldung (RPE) zu einer Einheit – bewusst nicht in HealthKit, sondern im eigenen PlayerPulse-Speicher.
/// Verbindung zum Workout ausschließlich über dessen HealthKit-UUID.
nonisolated struct TrainingFeedback: Codable, Equatable, Identifiable {
    enum Source: String, Codable {
        case watch, phone
    }

    static let rpeRange = 1...10
    private static let userInfoKey = "feedback"

    let workoutID: UUID
    /// Immer 1–10: ungültige Werte lassen sich weder erzeugen noch dekodieren.
    let rpe: Int
    /// Start der Einheit.
    let date: Date
    let type: SessionType
    /// Zeitpunkt der Bewertung – bei Konflikten gewinnt die neuere (siehe FeedbackStore.save).
    let ratedAt: Date
    let source: Source

    var id: UUID { workoutID }

    init?(workoutID: UUID, rpe: Int, date: Date, type: SessionType, ratedAt: Date = .now, source: Source = .watch) {
        guard Self.rpeRange.contains(rpe) else { return nil }
        self.workoutID = workoutID
        self.rpe = rpe
        self.date = date
        self.type = type
        self.ratedAt = ratedAt
        self.source = source
    }

    private enum CodingKeys: String, CodingKey {
        case workoutID, rpe, date, type, ratedAt, source
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let rpe = try container.decode(Int.self, forKey: .rpe)
        guard Self.rpeRange.contains(rpe) else {
            throw DecodingError.dataCorruptedError(forKey: .rpe, in: container, debugDescription: String(localized: "RPE \(rpe) außerhalb 1–10"))
        }
        workoutID = try container.decode(UUID.self, forKey: .workoutID)
        self.rpe = rpe
        date = try container.decode(Date.self, forKey: .date)
        // Unbekannte Art (z. B. von einer neueren App-Version) → Training; die Bewertung selbst bleibt erhalten.
        type = (try? container.decode(SessionType.self, forKey: .type)) ?? .training
        // Einträge aus Phase 3.6 kennen beides noch nicht: bewertet wurde damals direkt nach der Einheit auf der Watch.
        ratedAt = (try? container.decode(Date.self, forKey: .ratedAt)) ?? date
        source = (try? container.decode(Source.self, forKey: .source)) ?? .watch
    }

    /// Transport Watch → iPhone per WatchConnectivity (nur Property-List-Typen).
    var userInfo: [String: Any] {
        [Self.userInfoKey: (try? JSONEncoder().encode(self)) ?? Data()]
    }

    init?(userInfo: [String: Any]) {
        guard let data = userInfo[Self.userInfoKey] as? Data,
              let feedback = try? JSONDecoder().decode(Self.self, from: data) else { return nil }
        self = feedback
    }
}

/// Nachvollziehbares Protokoll (Konsole.app / `log stream --predicate 'subsystem == "com.eronalija.PlayerPulse"'`).
/// Bewertungen selbst werden nicht geloggt, nur Workout-IDs und Fehler.
nonisolated enum Log {
    static let sync = Logger(subsystem: "com.eronalija.PlayerPulse", category: "sync")
    static let storage = Logger(subsystem: "com.eronalija.PlayerPulse", category: "storage")
    static let route = Logger(subsystem: "com.eronalija.PlayerPulse", category: "route")
    static let health = Logger(subsystem: "com.eronalija.PlayerPulse", category: "health")
}
