import Foundation

/// Einheitliche Erklärung eines PlayerPulse-Scores (Grundlage des späteren ⓘ-Systems, E39): Was bedeutet der Wert, wie wird er
/// berechnet, welche Daten fließen ein oder fehlen, warum schwankt er, worauf stützt er sich, wo sind die Grenzen.
nonisolated struct ScoreExplanation: Equatable, Sendable {
    struct Reference: Equatable, Sendable {
        let citation: String
        /// Wofür die Quelle hier herangezogen wird.
        let supports: String
    }

    static let disclaimer = String(localized: "Keine medizinische Diagnose – Einordnung für Training und persönliche Entwicklung.")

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
    /// Phase 12.6: Wie ordnet PlayerPulse hoch/normal/niedrig ein – nur bestehende Regeln. nil = PlayerPulse bewertet den Wert
    /// nicht anhand einer Grenze (dann steht genau das da, statt eine Grenze zu erfinden).
    var assessment: String? = nil
    /// Phase 12.6: Woher der Wert stammt. nil = nicht angegeben (alte Aufrufer).
    var origin: DataOrigin? = nil
    /// Phase 12.6: Wird der Wert gegen deinen eigenen Verlauf eingeordnet? Nur dann fehlt ohne Verlauf etwas – sonst
    /// (feste Regel wie Zonen, reine Anzeige wie Kalorien) erscheint kein „noch nicht genug Daten“.
    var personalBaseline = false
    /// Phase 12.11: „Was kann ich tun?“ – nur aus vorhandenen Regeln abgeleitet, nie medizinisch oder als Vorgabe. nil = kein
    /// sinnvoller Hinweis (dann fehlt der Abschnitt).
    var action: String? = nil

    /// Satz, wenn es keine Einordnungsregel gibt.
    static let noAssessment = String(localized: "PlayerPulse bewertet diesen Wert aktuell nicht anhand einer festen Grenze.")
    /// Satz, wenn es eine persönliche Einordnung gäbe, aber der eigene Verlauf noch fehlt.
    static let notEnoughPersonalData = String(localized: "Noch nicht genug persönliche Daten für eine persönliche Einordnung.")
}

/// Woher ein Wert stammt (Phase 12.6, E55) – sichtbar an der Erklärung und in der Health-Übersicht. Bewusst keine
/// Prozentzahl für „Genauigkeit“: nur Herkunft und, je Wert, ob er unsicher ist oder Vergleichsdaten fehlen.
nonisolated enum DataOrigin: String, CaseIterable, Sendable {
    /// Von der Apple Watch gemessen (Herzfrequenz, HRV, GPS).
    case measured
    /// Aus Apple Health übernommen, dort berechnet (Ruhepuls, Distanz).
    case healthImported
    /// Eine Schätzung von Apple (VO₂max, Energie, Schlaf, GPS-Genauigkeit – die Geschwindigkeit selbst ist gemessen).
    case appleEstimate
    /// Von PlayerPulse aus deinen Daten berechnet (Tagesform, Index, Sprints, Zonen, Belastung).
    case personalCalculation
    /// Deine eigene Angabe (RPE, Wellness, Tests).
    case selfReported

    var title: String {
        switch self {
        case .measured: String(localized: "Gemessen (Apple Watch)")
        case .healthImported: String(localized: "Aus Apple Health übernommen")
        case .appleEstimate: String(localized: "Schätzung von Apple")
        case .personalCalculation: String(localized: "Berechnung von PlayerPulse")
        case .selfReported: String(localized: "Deine eigene Angabe")
        }
    }

    var symbol: String {
        switch self {
        case .measured: "applewatch"
        case .healthImported: "heart.text.square"
        case .appleEstimate: "wand.and.stars"
        case .personalCalculation: "function"
        case .selfReported: "hand.raised"
        }
    }
}

/// Was die Erklärung unter „Vergleich mit deinem Verlauf“ zeigt (Phase 12.6) – rein und testbar. Ohne Kontext nur die
/// allgemeine Einordnung; mit Kontext der eigene Vergleich oder ehrlich „noch nicht genug persönliche Daten“; nie eine
/// erfundene Norm.
nonisolated enum ExplanationContent {
    static func comparison(_ explanation: ScoreExplanation, _ context: MetricContext?) -> [String] {
        guard let context, !context.isEmpty else { return [] }
        if context.usual != nil || context.range != nil {
            return [context.usual.map { String(localized: "Dein Vergleichswert: \($0)") }, context.range.map { String(localized: "Dein üblicher Bereich: \($0)") }].compactMap { $0 }
        }
        // Ein Wert ist da, der eigene Verlauf noch nicht – ehrlich sagen statt eine Norm zu erfinden.
        return explanation.personalBaseline && context.value != nil ? [ScoreExplanation.notEnoughPersonalData] : []
    }

    /// „Wie ordnet PlayerPulse ein?“ – bestehende Regel oder der ehrliche Satz ohne Grenze.
    static func assessment(_ explanation: ScoreExplanation) -> String {
        explanation.assessment ?? ScoreExplanation.noAssessment
    }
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
    /// Phase 12.6: Warum dieser Wert unsicher ist (aus vorhandener Qualitätslogik: „vorläufig“, „GPS eingeschränkt“) – nil = kein Hinweis.
    var caution: String?

    var isEmpty: Bool { value == nil && status == nil && usual == nil && range == nil && caution == nil }
}
