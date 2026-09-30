import Foundation

/// Ein Messwert der Watch-Workout-Anzeige. Rohwerte sind gespeichert und übertragen – nie umbenennen, nur anhängen.
nonisolated enum WorkoutField: String, CaseIterable, Codable, Sendable {
    case duration, heartRate, heartRateZone, distance, currentSpeed, topSpeed
    case lastSprint, sprintCount, averageSprintSpeed, averageSpeed, energy, load

    /// Für die Auswahl am iPhone.
    var title: String {
        switch self {
        case .duration: "Dauer"
        case .heartRate: "Herzfrequenz"
        case .heartRateZone: "HF-Zone"
        case .distance: "Distanz"
        case .currentSpeed: "Aktuelle Geschwindigkeit"
        case .topSpeed: "Top-Speed"
        case .lastSprint: "Letzter Sprint (live)"
        case .sprintCount: "Sprintanzahl (live)"
        case .averageSprintSpeed: "Ø Sprintgeschwindigkeit (live)"
        case .averageSpeed: "Ø Geschwindigkeit"
        case .energy: "Kalorien"
        case .load: "Belastung (HF)"
        }
    }

    /// Live nur vorläufig (E36) – die endgültigen Sprintwerte rechnet das iPhone aus der Route.
    var isSprint: Bool { self == .lastSprint || self == .sprintCount || self == .averageSprintSpeed }

    var symbol: String {
        switch self {
        case .duration: "timer"
        case .heartRate: "heart.fill"
        case .heartRateZone: "chart.bar.fill"
        case .distance: "point.topleft.down.to.point.bottomright.curvepath"
        case .currentSpeed, .averageSpeed: "speedometer"
        case .topSpeed: "gauge.with.dots.needle.100percent"
        case .lastSprint, .sprintCount, .averageSprintSpeed: "bolt.fill"
        case .energy: "flame.fill"
        case .load: "waveform.path.ecg"
        }
    }
}

/// Welche Werte auf welcher Messwerte-Seite stehen (Steuerung und Spielseite sind fest). Einfache Seiten/Slots statt
/// Dashboard-Engine: höchstens 3 Seiten à 4 Werte (auf 45 mm ohne Scrollen lesbar), jeder Wert höchstens einmal.
nonisolated struct WorkoutDisplay: Equatable, Sendable {
    static let maxPages = 3
    static let maxFieldsPerPage = 4

    var pages: [[WorkoutField]]

    /// Ohne Konfiguration: Live · Speed/Sprint · Belastung/Extra.
    static let standard = WorkoutDisplay(pages: [
        [.duration, .heartRate, .heartRateZone, .distance],
        [.currentSpeed, .topSpeed, .lastSprint, .sprintCount],
        [.load, .energy, .averageSpeed, .averageSprintSpeed],
    ])

    /// So wird gespeichert und angezeigt: Doppeltes einmal (erstes Vorkommen), je Seite höchstens 4, leere Seiten weg,
    /// höchstens 3 Seiten; bleibt nichts übrig → Standard. Nie leer.
    func sanitized() -> WorkoutDisplay {
        var seen = Set<WorkoutField>()
        // Nur Übernommenes gilt als vergeben – ein 5. Wert einer Seite darf auf einer späteren noch stehen.
        let cleaned = pages.map { page in
            page.reduce(into: [WorkoutField]()) { kept, field in
                if kept.count < Self.maxFieldsPerPage, seen.insert(field).inserted { kept.append(field) }
            }
        }
            .filter { !$0.isEmpty }
            .prefix(Self.maxPages)
        return cleaned.isEmpty ? .standard : WorkoutDisplay(pages: Array(cleaned))
    }

    /// Noch auf keiner Seite – für „Feld hinzufügen“.
    var unused: [WorkoutField] {
        WorkoutField.allCases.filter { field in !pages.contains { $0.contains(field) } }
    }

    // MARK: iPhone → Watch (Application Context, wie `MaxHeartRate`)

    private static let contextKey = "workoutDisplay"

    var context: [String: Any] {
        [Self.contextKey: pages.map { $0.map(\.rawValue) }]
    }

    /// Tolerant: fehlt der Schlüssel → nil (Watch behält ihren Stand); unbekannte Felder (neuere iPhone-Version) fallen weg.
    init?(context: [String: Any]) {
        guard let raw = context[Self.contextKey] as? [[String]] else { return nil }
        self = WorkoutDisplay(raw: raw)
    }

    init(pages: [[WorkoutField]]) {
        self.pages = pages
    }

    private init(raw: [[String]]) {
        self = WorkoutDisplay(pages: raw.map { $0.compactMap(WorkoutField.init(rawValue:)) }).sanitized()
    }
}

/// Gespeichert als `{"pages": [["duration", …], …]}` – tolerant gelesen wie der Kontext.
nonisolated extension WorkoutDisplay: Codable {
    private enum CodingKeys: String, CodingKey { case pages }

    init(from decoder: Decoder) throws {
        let raw = try decoder.container(keyedBy: CodingKeys.self).decode([[String]].self, forKey: .pages)
        self.init(raw: raw)
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(pages.map { $0.map(\.rawValue) }, forKey: .pages)
    }
}
