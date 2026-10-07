import Foundation

/// Trainingsart. Die Rohwerte stehen in Apple Health und dürfen sich nie ändern.
nonisolated enum SessionType: String, CaseIterable, Identifiable, Codable {
    case training, match, friendly, individual

    var id: String { rawValue }

    var title: String {
        switch self {
        case .training: String(localized: "Training")
        case .match: String(localized: "Spiel")
        case .friendly: String(localized: "Testspiel")
        case .individual: String(localized: "Individuelles Training")
        }
    }

    /// Spiel oder Testspiel – nur dafür erfasst die Watch eine Match-Timeline (E30).
    var isMatch: Bool { self == .match || self == .friendly }

    var symbol: String {
        switch self {
        case .training: "soccerball"
        case .match: "trophy.fill"
        case .friendly: "sportscourt.fill"
        case .individual: "figure.soccer"
        }
    }
}

/// Was PlayerPulse zusätzlich zu den HealthKit-Werten am Workout speichert – der einzige Lese-/Schreibweg dafür.
/// Nur, was beim Speichern des Workouts feststeht: HealthKit-Metadaten sind danach unveränderlich.
/// Alles, was später erfasst wird (RPE, Minuten gespielt, Gegner, Ergebnis, Notizen …), gehört in den eigenen
/// Speicher mit der Workout-UUID als Schlüssel – siehe ARCHITECTURE.md.
nonisolated struct SessionMetadata: Equatable {
    var type: SessionType = .training
    /// HF-basierte Belastung (Edwards-TRIMP). nil = keine HF-Messung – bewusst nicht 0.
    var load: Double?
    /// Protokoll eines standardisierten Tests (z. B. `SubmaxProtocol.id`); nil = normale Einheit.
    var test: String? = nil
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
            load: (metadata[PlayerPulseMetadata.load] as? NSNumber).map(\.doubleValue).flatMap { Self.loadRange.contains($0) ? $0 : nil },
            test: metadata[PlayerPulseMetadata.testProtocol] as? String
        )
    }

    /// Schreiben: Art immer, Belastung nur, wenn gemessen.
    var healthKitMetadata: [String: Any] {
        var metadata: [String: Any] = [PlayerPulseMetadata.sessionType: type.rawValue]
        metadata[PlayerPulseMetadata.load] = load
        metadata[PlayerPulseMetadata.testProtocol] = test
        return metadata
    }
}
