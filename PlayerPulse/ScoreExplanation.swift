import Foundation

/// Einheitliche Erklärung eines PlayerPulse-Scores (Grundlage des späteren ⓘ-Systems, E39): Was bedeutet der Wert, wie wird er
/// berechnet, welche Daten fließen ein oder fehlen, warum schwankt er, worauf stützt er sich, wo sind die Grenzen.
nonisolated struct ScoreExplanation: Equatable, Sendable {
    struct Reference: Equatable, Sendable {
        let citation: String
        /// Wofür die Quelle hier herangezogen wird.
        let supports: String
    }

    static let disclaimer = "Keine medizinische Diagnose – Einordnung für Training und persönliche Entwicklung."

    let title: String
    let meaning: String
    let calculation: String
    let used: [String]
    let missing: [String]
    let influences: [String]
    let dataSources: [String]
    let fluctuation: String
    let references: [Reference]
    let limitations: [String]
    /// Phase 12.5 (E54): Wofür nutzt PlayerPulse den Wert? nil = (noch) nicht beschrieben.
    var usage: String? = nil
    /// Phase 12.5: Wie zuverlässig ist die Messung? nil = nicht beschrieben (dann nur „Grenzen“).
    var reliability: String? = nil
}

/// Der aktuelle Wert zu einer Erklärung (Phase 12.5) – nur Anzeige bereits vorhandener Werte, nichts neu berechnet.
nonisolated struct MetricContext: Equatable, Sendable {
    /// z. B. „6,1 h · letzte Nacht“
    var value: String?
    /// Bewertung aus der bestehenden Logik, z. B. „etwas kurz“.
    var status: String?
    /// Persönlicher Vergleich, z. B. „Ø 7,3 h“.
    var usual: String?
    /// Üblicher Bereich, z. B. „6,7–7,9 h (90 Tage, 10.–90. Perzentil)“.
    var range: String?

    var isEmpty: Bool { value == nil && status == nil && usual == nil && range == nil }
}
