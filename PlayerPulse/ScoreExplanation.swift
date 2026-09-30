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
}
