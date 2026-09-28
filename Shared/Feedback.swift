import Foundation

/// Subjektive Rückmeldung (RPE) zu einer Einheit – bewusst nicht in HealthKit, sondern im eigenen PlayerPulse-Speicher.
/// Verbindung zum Workout ausschließlich über dessen HealthKit-UUID.
nonisolated struct TrainingFeedback: Codable, Equatable, Identifiable {
    static let rpeRange = 1...10
    private static let userInfoKey = "feedback"

    let workoutID: UUID
    /// Immer 1–10: ungültige Werte lassen sich weder erzeugen noch dekodieren.
    let rpe: Int
    /// Start der Einheit.
    let date: Date
    let type: SessionType

    var id: UUID { workoutID }

    init?(workoutID: UUID, rpe: Int, date: Date, type: SessionType) {
        guard Self.rpeRange.contains(rpe) else { return nil }
        self.workoutID = workoutID
        self.rpe = rpe
        self.date = date
        self.type = type
    }

    private enum CodingKeys: String, CodingKey {
        case workoutID, rpe, date, type
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let rpe = try container.decode(Int.self, forKey: .rpe)
        guard Self.rpeRange.contains(rpe) else {
            throw DecodingError.dataCorruptedError(forKey: .rpe, in: container, debugDescription: "RPE \(rpe) außerhalb 1–10")
        }
        workoutID = try container.decode(UUID.self, forKey: .workoutID)
        self.rpe = rpe
        date = try container.decode(Date.self, forKey: .date)
        // Unbekannte Art (z. B. von einer neueren App-Version) → Training; die Bewertung selbst bleibt erhalten.
        type = (try? container.decode(SessionType.self, forKey: .type)) ?? .training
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
