import Foundation

/// Trainingsart. Die Rohwerte stehen in Apple Health und dürfen sich nie ändern.
nonisolated enum SessionType: String, CaseIterable, Identifiable, Codable {
    case training, match, friendly, individual

    var id: String { rawValue }

    var title: String {
        switch self {
        case .training: "Training"
        case .match: "Spiel"
        case .friendly: "Testspiel"
        case .individual: "Individuelles Training"
        }
    }

    var symbol: String {
        switch self {
        case .training: "soccerball"
        case .match: "trophy.fill"
        case .friendly: "sportscourt.fill"
        case .individual: "figure.soccer"
        }
    }
}

/// Alles, was PlayerPulse zusätzlich zu den HealthKit-Werten am Workout speichert – der einzige Lese-/Schreibweg dafür.
/// Gegner, Position und Notizen sind vorbereitet, werden aber noch nirgends erfasst. RPE: siehe TrainingFeedback.
nonisolated struct SessionMetadata: Equatable {
    var type: SessionType = .training
    var load: Double = 0
    var opponent: String?
    var position: String?
    var notes: String?
}

nonisolated extension SessionMetadata {
    /// Plausible Belastung; alles andere (NaN, ∞, fremde Riesenwerte) würde beim Runden auf Int abstürzen.
    static let loadRange = 0.0...100_000

    /// Lesen: Fehlendes oder Ungültiges fällt auf Standardwerte zurück.
    /// Einträge vor Phase 3.5 haben keine Art – sie entstanden alle über „Fußball starten“, also Training.
    init(healthKit metadata: [String: Any]?) {
        let metadata = metadata ?? [:]
        self.init(
            type: (metadata[PlayerPulseMetadata.sessionType] as? String).flatMap(SessionType.init(rawValue:)) ?? .training,
            load: (metadata[PlayerPulseMetadata.load] as? NSNumber).map(\.doubleValue).flatMap { Self.loadRange.contains($0) ? $0 : nil } ?? 0,
            opponent: Self.text(metadata[PlayerPulseMetadata.opponent]),
            position: Self.text(metadata[PlayerPulseMetadata.position]),
            notes: Self.text(metadata[PlayerPulseMetadata.notes])
        )
    }

    /// Schreiben: nur HealthKit-taugliche Werte (Text/Zahl); leere oder ungültige Felder werden weggelassen.
    var healthKitMetadata: [String: Any] {
        var metadata: [String: Any] = [PlayerPulseMetadata.sessionType: type.rawValue, PlayerPulseMetadata.load: load]
        metadata[PlayerPulseMetadata.opponent] = Self.text(opponent)
        metadata[PlayerPulseMetadata.position] = Self.text(position)
        metadata[PlayerPulseMetadata.notes] = Self.text(notes)
        return metadata
    }

    private static func text(_ value: Any?) -> String? {
        guard let text = (value as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return nil }
        return text
    }
}
