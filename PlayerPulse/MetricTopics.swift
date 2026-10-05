import Foundation

/// Lernebene (Phase 12.5, E54): alle Kennzahlen, die PlayerPulse zeigt, an EINER Stelle – jede mit derselben Gliederung
/// (`ScoreExplanation`): Was ist das? · Was bedeutet mein Wert? · Vergleich mit meinem Verlauf · Wie gemessen/berechnet? ·
/// Wofür nutzt PlayerPulse es? · Wie zuverlässig? · Was lässt sich NICHT ableiten?
/// Texte beschreiben nur die bestehende Rechnung und belegte Grenzen – keine neuen Schwellen, keine Diagnosen. Wo noch kein
/// geprüfter Text existiert, ist das Thema ehrlich „in Vorbereitung“ (`explanation == nil`) statt erfunden.
nonisolated enum MetricTopic: String, CaseIterable, Identifiable, Sendable {
    case readiness, sleep, restingHR, hrv, wellness
    case load, rpe
    case heartRate, heartRateZones
    case performance, vo2max, topSpeed, sprints, speed, gpsQuality
    case distance, energy

    var id: String { rawValue }

    var title: String {
        switch self {
        case .readiness: "Bereitschaft"
        case .sleep: "Schlaf"
        case .restingHR: "Ruhepuls"
        case .hrv: "HRV"
        case .wellness: "Wellness"
        case .load: "Belastung"
        case .rpe: "RPE"
        case .heartRate: "Herzfrequenz"
        case .heartRateZones: "Herzfrequenz-Zonen"
        case .performance: "Performance Index"
        case .vo2max: "Cardio-Fitness (VO₂max)"
        case .topSpeed: "Höchstgeschwindigkeit"
        case .sprints: "Sprints"
        case .speed: "Geschwindigkeit"
        case .gpsQuality: "GPS-Qualität"
        case .distance: "Distanz"
        case .energy: "Kalorien"
        }
    }

    /// Gruppen für die Übersicht der Erklärungen.
    enum Group: String, CaseIterable, Sendable {
        case recovery = "Bereitschaft & Erholung"
        case load = "Belastung"
        case heart = "Herz"
        case performance = "Leistung & Geschwindigkeit"
        case session = "Einheit"
    }

    var group: Group {
        switch self {
        case .readiness, .sleep, .restingHR, .hrv, .wellness: .recovery
        case .load, .rpe: .load
        case .heartRate, .heartRateZones: .heart
        case .performance, .vo2max, .topSpeed, .sprints, .speed, .gpsQuality: .performance
        case .distance, .energy: .session
        }
    }

    /// nil = Erklärung in Vorbereitung (bewusst nicht erfunden).
    var explanation: ScoreExplanation? {
        switch self {
        case .readiness: Explanations.readiness(nil)
        case .load: Explanations.load(nil)
        case .rpe: Explanations.rpe
        case .topSpeed, .sprints: Explanations.sprint
        case .gpsQuality: Explanations.gpsQuality
        case .performance:
            PerformanceIntelligence.explanation(PerformanceSnapshot(date: .now, factors: [], missing: [:], coverage: 0, score: nil,
                                                                    confidence: .provisional))
        case .sleep: Self.sleepText
        case .restingHR: Self.restingHRText
        case .hrv: Self.hrvText
        case .wellness: Self.wellnessText
        case .heartRateZones: Self.heartRateZonesText
        case .vo2max: Self.vo2maxText
        case .heartRate, .speed, .distance, .energy: nil
        }
    }

    // MARK: Texte aus der bestehenden Rechnung (Recovery, HeartRateZone, PerformanceIntelligence)

    private static func weight(_ kind: RecoveryFactor.Kind) -> Int { Readiness.weights[kind, default: 0] }

    static let sleepText = ScoreExplanation(
        title: "Schlaf",
        meaning: "Wie lange du letzte Nacht geschlafen hast – laut Apple Watch in Apple Health.",
        calculation: "Gezählt wird die Schlafdauer der letzten Nacht (sonst der Nacht davor). Verglichen wird mit deinem eigenen Schnitt der Nächte davor (bis 28 Nächte, ab 5 Nächten); ohne eigenen Schnitt gilt ein fester Richtwert. Schlaf, der ab 18 Uhr endet, zählt zur folgenden Nacht.",
        used: [], missing: [],
        influences: ["Uhr nachts getragen und geladen", "Schlafenszeit, Training am Abend, Stress"],
        dataSources: ["Apple Health: Schlafanalyse der Apple Watch"],
        fluctuation: "Gezeigt wird, wie weit die letzte Nacht unter oder über deinem eigenen Schnitt liegt. Einzelne kurze Nächte sind normal – aussagekräftiger ist der Verlauf über mehrere Tage.",
        references: [.init(citation: "Fullagar HHK et al. Sports Med 2015;45(2):161–86", supports: "Schlaf und sportliche Leistung")],
        limitations: [
            "Die Watch schätzt den Schlaf aus Bewegung und Herzfrequenz – Schlafphasen und Schlafqualität fließen nicht ein.",
            "Eine unvollständig aufgezeichnete Nacht (Akku leer, Uhr abgelegt) sieht kurz aus; deshalb zählt sie höchstens mäßig, nie extrem.",
            "Keine Aussage über Schlafstörungen oder Gesundheit.",
        ],
        usage: "Faktor der Bereitschaft (Gewicht \(weight(.sleep)) %). Auffällig kurze Nächte gegenüber deinem Schnitt können einen Hinweis unter „Heute“ auslösen.",
        reliability: "Die Dauer ist recht verlässlich, wenn die Uhr die ganze Nacht getragen wurde; fehlende Nächte bleiben leer."
    )

    static let restingHRText = ScoreExplanation(
        title: "Ruhepuls",
        meaning: "Deine Herzfrequenz in Ruhe, wie die Apple Watch sie über den Tag ermittelt.",
        calculation: "Wert von heute (sonst gestern) gegen deinen eigenen Schnitt der Tage davor (bis 28 Tage, ab 7 Tagen). Ohne eigenen Schnitt dient der Ruhepuls aus deinem Profil als Vergleich – dann gilt eine größere Toleranz, weil anders gemessen.",
        used: [], missing: [],
        influences: ["Training am Vortag", "Schlaf", "Stress, Hitze, Koffein, Alkohol", "Infekte"],
        dataSources: ["Apple Health: Ruhepuls der Apple Watch", "Profil (nur als Rückfall)"],
        fluctuation: "Liegt er im Bereich deines Schnitts, gilt er als stabil; einige Schläge darüber als leicht erhöht bzw. erhöht. Gezeigt wird die Abweichung in Schlägen.",
        references: [.init(citation: "Buchheit M. Front Physiol 2014;5:73", supports: "Ruhepuls und HRV im Athleten-Monitoring, viele Einflüsse")],
        limitations: [
            "Viele Einflüsse außerhalb des Trainings – ein erhöhter Wert hat keine eindeutige Ursache.",
            "Keine Diagnose: Krankheit oder Übertraining erkennt PlayerPulse nicht.",
        ],
        usage: "Faktor der Bereitschaft (Gewicht \(weight(.restingHR)) %); Hinweis unter „Heute“, wenn er deutlich über deinem Schnitt liegt.",
        reliability: "Von der Watch über den Tag ermittelt, nicht unter festen Bedingungen gemessen – deshalb nur gegen deinen eigenen Verlauf gelesen."
    )

    static let hrvText = ScoreExplanation(
        title: "HRV",
        meaning: "Herzfrequenzvariabilität: wie stark die Abstände zwischen Herzschlägen schwanken. Die Apple Watch misst sie als SDNN.",
        calculation: "Mittel der letzten 3 Tage (mindestens 2 Werte) gegen deinen eigenen Schnitt der Tage 3–30 (mindestens 7 Werte). Gezeigt wird, um wie viel Prozent der aktuelle Wert darunter oder darüber liegt.",
        used: [], missing: [],
        influences: ["Schlaf und Erholung", "Training", "Stress", "Tageszeit und Bewegung während der Messung"],
        dataSources: ["Apple Health: HRV (SDNN) der Apple Watch"],
        fluctuation: "Im Bereich deines Schnitts gilt sie als stabil; deutlich darunter als niedriger. Einzelwerte schwanken stark – deshalb das Mittel mehrerer Tage.",
        references: [.init(citation: "Plews DJ et al. Sports Med 2013;43(9):773–81", supports: "HRV-Verläufe im Training eher im Trend als als Einzelwert lesen")],
        limitations: [
            "Punktuelle SDNN-Messungen der Watch, nicht standardisiert am Morgen – nicht mit Messungen anderer Geräte vergleichbar.",
            "Gilt in den Hinweisen immer als „eingeschränkte“ Datenbasis.",
            "Keine Diagnose.",
        ],
        usage: "Faktor der Bereitschaft (Gewicht \(weight(.hrv)) %); Hinweis unter „Heute“, wenn sie deutlich unter deinem Schnitt liegt.",
        reliability: "Eingeschränkt: wenige, unterschiedlich gemessene Einzelwerte pro Tag – nur der eigene Trend ist aussagekräftig."
    )

    static let wellnessText = ScoreExplanation(
        title: "Wellness",
        meaning: "Deine eigene Tageseinschätzung: Müdigkeit, Schlafqualität, Muskelkater, Stress und Stimmung, je auf einer Skala von 1 bis 5.",
        calculation: "Jede Frage wird gegen ihren eigenen Schnitt verglichen (ab 5 Antworten), ohne Schnitt absolut auf der Skala. Ein einzelner sehr niedriger Wert kann den Faktor auffällig machen. Tage ohne Eintrag fehlen – nichts wird ergänzt.",
        used: [], missing: [],
        influences: ["Wie ehrlich und regelmäßig du einträgst", "Tagesform"],
        dataSources: ["Wellness-Fragebogen in PlayerPulse (freiwillig)"],
        fluctuation: "Der Verlauf zeigt das Tagesmittel der beantworteten Fragen; aussagekräftiger als ein einzelner Tag ist die Veränderung gegenüber deinem Üblichen.",
        references: [.init(citation: "McLean BD et al. Int J Sports Physiol Perform 2010;5(3):367–83", supports: "Wellness-Fragebogen im Mannschaftssport")],
        limitations: ["Subjektiv – nur mit dir selbst vergleichbar.", "Keine medizinische Einschätzung."],
        usage: "Faktor der Bereitschaft (Gewicht \(weight(.wellness)) %), nur an Tagen mit Eintrag.",
        reliability: "So verlässlich wie deine Einträge; über die Zeit vergleichbar, wenn du die Skala gleich nutzt."
    )

    static let heartRateZonesText = ScoreExplanation(
        title: "Herzfrequenz-Zonen",
        meaning: "Wie lange deine Herzfrequenz in einer Einheit in welchem Bereich deiner maximalen Herzfrequenz (HFmax) lag.",
        calculation: "Zonen nach Anteil an deiner HFmax: Z1 ab \(Int(HeartRateZone.lowerBounds[0] * 100)) %, Z2 ab \(Int(HeartRateZone.lowerBounds[1] * 100)) %, Z3 ab \(Int(HeartRateZone.lowerBounds[2] * 100)) %, Z4 ab \(Int(HeartRateZone.lowerBounds[3] * 100)) %, Z5 ab \(Int(HeartRateZone.lowerBounds[4] * 100)) %. Jeder Messwert gilt bis zum nächsten, Lücken über \(Int(HeartRateZone.maxSampleGap)) s zählen nicht. HFmax: ein Testwert aus dem Profil, sonst dein gemessener Höchstwert aus Fußball und Laufen, sonst 220 − Alter.",
        used: [], missing: [],
        influences: ["Welche HFmax gilt (Profil › Referenzwerte)", "Sitz der Uhr am Handgelenk"],
        dataSources: ["Apple Health: Herzfrequenz der Einheit", "HFmax aus Profil, Messung oder Alter"],
        fluctuation: "Spiele und intensive Einheiten haben mehr Zeit in Z4–Z5, lockere Einheiten in Z1–Z3. Die Anteile ergeben zusammen 100 %.",
        references: [],
        limitations: [
            "Mit „220 − Alter“ ist die HFmax nur grob geschätzt – die Zonen verschieben sich dann für dich.",
            "Optische Messung am Handgelenk kann bei Armbewegungen kurz abweichen.",
        ],
        usage: "Session-Detail (Zeit je Zone) und live auf der Watch (Zonenanzeige). Dieselbe HFmax gilt für die HF-Belastung.",
        reliability: "So gut wie die HFmax: am genauesten mit einem eigenen Testwert, am gröbsten mit 220 − Alter."
    )

    static let vo2maxText = ScoreExplanation(
        title: "Cardio-Fitness (VO₂max)",
        meaning: "Eine Schätzung deiner maximalen Sauerstoffaufnahme durch die Apple Watch – ein Maß für deine Ausdauer.",
        calculation: "Apple schätzt den Wert aus Outdoor-Geh- und Lauf-Workouts. PlayerPulse nutzt für den Faktor Ausdauer den Median der letzten 30 Tage (mindestens 3 Werte) und vergleicht ihn nur mit deinen eigenen Wochen.",
        used: [], missing: [],
        influences: ["Wie oft du draußen gehst oder läufst", "Tempo und Gelände dieser Workouts"],
        dataSources: ["Apple Health: VO₂max-Schätzung der Apple Watch"],
        fluctuation: "Unterschiede bis ±3,0 ml/kg/min gelten in PlayerPulse als gleich – kleinere Veränderungen sind von der Schätzung nicht zu trennen.",
        references: [.init(citation: "Apple Inc. Using Apple Watch to Estimate Cardio Fitness with VO₂ max. 2021", supports: "Streuung der Schätzung je Nutzer")],
        limitations: [
            "Eine Schätzung, keine Labormessung; Fußballeinheiten selbst fließen nicht ein.",
            "Ohne Outdoor-Geh- oder Lauf-Workouts gibt es keine neuen Werte.",
        ],
        usage: "Faktor Ausdauer im Performance Index – außer ein standardisierter Ausdauertest ersetzt ihn.",
        reliability: "Eingeschränkt: Apple nennt eine typische Streuung je Nutzer von rund 1–3 ml/kg/min."
    )
}
