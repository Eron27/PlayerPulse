import Foundation

/// Zeitpunkt + Wert – Eingabe der Performance-Auswertung (testbar ohne Health).
nonisolated struct TimedValue: Equatable, Sendable {
    let date: Date
    let value: Double
}

/// Eingaben aus vorhandenen Daten (E39) – nichts wird neu gemessen oder geschätzt.
nonisolated struct PerformanceInputs: Equatable, Sendable {
    /// VO₂max-Tageswerte aus Apple Health (Schätzung der Apple Watch), ml/kg/min.
    var vo2max: [TimedValue] = []
    /// Minuten je Einheit: alle erfassten Health-Workouts und Spiele ohne Uhr (nicht der Trainingsring).
    var training: [TimedValue] = []
    /// Spitzengeschwindigkeit je Fußball-Einheit mit ausreichend genauer GPS-Route, m/s.
    var topSpeeds: [TimedValue] = []
    /// Tage, an denen die Uhr nachweislich getragen wurde (Watch-Ruhepuls) – nur so heißt „0 Minuten“ wirklich „kein Training“.
    var wornDays: [Date] = []
}

/// Faktoren des Athletic Performance Index (E39) – je Leistungsbereich genau EIN Signal, damit Korreliertes nicht doppelt
/// zählt (Ruhepuls, HRV, Schlaf, Session-RPE, Readiness bewusst nicht; Begründung in docs/performance-evidence.md).
nonisolated enum PerformanceFactorKind: String, CaseIterable, Sendable {
    case aerobic, trainingBase, speed

    var title: String {
        switch self {
        case .aerobic: "Ausdauer"
        case .trainingBase: "Trainingszeit"
        case .speed: "Schnelligkeit"
        }
    }

    /// 75 % Leistungsfähigkeit, 25 % Trainingsbasis: Trainingszeit ist eine Eingangs-, keine Leistungsgröße und hängt mit
    /// den anderen zusammen; Schnelligkeit halb wegen 1-Hz-GPS. Keine validierten Gewichte für Amateurfußball vorhanden –
    /// bewusst einfache, begründete Setzung, nach 6–12 Monaten Daten prüfen.
    var weight: Double {
        switch self {
        case .aerobic: 1
        case .trainingBase, .speed: 0.5
        }
    }

    /// Zeitfenster des aktuellen Werts – geglättet, damit ein einzelner Tag den Index nicht bewegt.
    var window: TimeInterval {
        switch self {
        case .aerobic: 30 * 86400
        case .trainingBase: 28 * 86400
        case .speed: 60 * 86400
        }
    }

    /// Vergleichswerte beginnen erst, wenn ihr Fenster vor dem aktuellen endet (keine Überlappung), in Wochen.
    var referenceOffset: Int { Int((window / PerformanceIntelligence.week).rounded(.up)) }

    var measure: String {
        switch self {
        case .aerobic: "Cardio-Fitness (VO₂max, Apple-Schätzung), Median der letzten 30 Tage"
        case .trainingBase: "Trainingszeit der letzten 28 Tage"
        case .speed: "Zweithöchste Sprint-Spitzengeschwindigkeit der letzten 60 Tage"
        }
    }

    var source: String {
        switch self {
        case .aerobic: "Apple Health – VO₂max-Schätzung der Apple Watch (aus Outdoor-Geh- und Lauf-Workouts), mind. 3 Werte"
        case .trainingBase: "Apple-Health-Workouts aller erfassten Sportarten und Spiele ohne Uhr"
        case .speed: "GPS-Route der Watch (1 Hz), nur Fußball-Einheiten mit mittlerer Genauigkeit ≤ 15 m, mind. 3 im Fenster"
        }
    }

    /// Innerhalb davon gilt ein Wert als gleich – angelehnt an die kleinste relevante Änderung (Hopkins 2004), eigene Setzung.
    func tolerance(for value: Double) -> Double {
        switch self {
        case .aerobic: 1.5
        case .trainingBase: max(30, value * 0.1)
        case .speed: value * 0.05
        }
    }

    func format(_ value: Double) -> String {
        switch self {
        case .aerobic: value.formatted(.number.precision(.fractionLength(1))) + " ml/kg/min"
        case .trainingBase: "\(Int(value.rounded())) min"
        case .speed: Format.kmh(value) + " km/h"
        }
    }
}

nonisolated enum PerformanceConfidence: Int, Comparable, Sendable {
    case provisional, limited, good

    static func < (lhs: Self, rhs: Self) -> Bool { lhs.rawValue < rhs.rawValue }

    var title: String {
        switch self {
        case .good: "gut"
        case .limited: "eingeschränkt"
        case .provisional: "vorläufig"
        }
    }
}

nonisolated struct PerformanceFactor: Equatable, Sendable {
    let kind: PerformanceFactorKind
    /// Aktueller Rohwert im Zeitfenster.
    let value: Double
    /// 0…100: Anteil der eigenen Vergleichswochen (letzte 52), in denen der Wert niedriger lag – 50 = dein Übliches.
    let percentile: Double
    /// Wirksamer Anteil am Index nach Neugewichtung (0…1).
    let weight: Double
    /// Vergleichswerte (Wochen ohne Überlappung mit dem aktuellen Fenster).
    let historyWeeks: Int
    let provisional: Bool
}

nonisolated struct PerformanceSnapshot: Equatable, Sendable {
    let date: Date
    let factors: [PerformanceFactor]
    /// Warum ein Faktor fehlt – fehlend zählt nie als schlecht.
    let missing: [PerformanceFactorKind: String]
    /// Anteil der Gewichte mit Daten (0…1).
    let coverage: Double
    /// 0…100; nil ohne mindestens zwei Faktoren (davon Ausdauer oder Schnelligkeit).
    let score: Double?
    let confidence: PerformanceConfidence

    /// Auf 5 gerundet – feiner wäre Scheingenauigkeit.
    var displayScore: Int? { score.map { Int(($0 / 5).rounded()) * 5 } }

    func factor(_ kind: PerformanceFactorKind) -> PerformanceFactor? { factors.first { $0.kind == kind } }
}

nonisolated enum PerformanceTrend: Sendable {
    case rising, stable, falling

    /// Unter 10 Punkten gilt als stabil – kleinere Bewegungen entstehen schon durch einzelne kippende Gleichstände.
    init(delta: Double) {
        self = delta >= PerformanceIntelligence.trendThreshold ? .rising : delta <= -PerformanceIntelligence.trendThreshold ? .falling : .stable
    }

    var title: String {
        switch self {
        case .rising: "steigend"
        case .stable: "stabil"
        case .falling: "fallend"
        }
    }

    var symbol: String {
        switch self {
        case .rising: "arrow.up.right"
        case .stable: "arrow.right"
        case .falling: "arrow.down.right"
        }
    }
}

/// Rohwerte eines Faktors über das letzte Jahr – Entwicklung in echten Einheiten statt über den wandernden Index.
nonisolated struct FactorStats: Equatable, Sendable {
    let now: Double?
    /// Vor 52 Wochen.
    let yearAgo: Double?
    /// Median der Wochenwerte der letzten 52 Wochen.
    let baseline: Double?
    let best: Double?
}

nonisolated struct PerformanceReport: Equatable, Sendable {
    let current: PerformanceSnapshot
    /// Wöchentliche Werte der letzten 52 Wochen, ältester zuerst, letzter = aktuell; jeweils nur mit damals vorhandenen Daten.
    let history: [PerformanceSnapshot]
    let stats: [PerformanceFactorKind: FactorStats]

    /// Veränderung des Index gegenüber `weeks` Wochen vorher – nur bei gleichem Faktor-Set (sonst wäre es ein anderer Index).
    func change(weeks: Int) -> Double? {
        guard weeks >= 0, let now = current.score, history.count > weeks else { return nil }
        let then = history[history.count - 1 - weeks]
        guard let old = then.score, Set(then.factors.map(\.kind)) == Set(current.factors.map(\.kind)) else { return nil }
        return now - old
    }
}

/// Athletic Performance Index (E39): längerfristiges, leistungsbezogenes Profil gegen die EIGENE Historie – keine
/// Normtabelle, kein Alter, keine medizinische Aussage. Getrennt von der Readiness („Wie bereit bin ich heute?“).
nonisolated enum PerformanceIntelligence {
    static let historyWeeks = 52
    /// Ab so vielen Vergleichswerten wird ein Faktor gewertet …
    static let minimumHistory = 8
    /// … und ab so vielen gilt er als belastbar (~6 Monate).
    static let reliableHistory = 26
    /// Mindestens 3 Werte: Bei 2 bestimmte der höhere allein den Median – ein Ausreißer schlüge durch.
    static let minimumVO2maxValues = 3
    static let minimumSpeedSessions = 3
    /// Uhr an mindestens so vielen Fenstertagen getragen, damit „0 Minuten“ als „kein Training“ zählt.
    static let wornShare = 0.5
    static let trendThreshold = 10.0
    static let week: TimeInterval = 7 * 86400

    /// Aktueller Stand, Wochenverlauf und Rohwert-Entwicklung; jede Woche nur mit den Daten bis zu diesem Tag (kein Look-ahead).
    static func report(inputs: PerformanceInputs, now: Date = .now) -> PerformanceReport {
        // Wochenraster rückwärts: 52 Wochen Verlauf + je 52 Wochen Vergleichshistorie.
        let grid = (0...(historyWeeks * 2)).map { now.addingTimeInterval(-Double($0) * week) }
        let wornDays = Set(inputs.wornDays.map { Calendar(identifier: .gregorian).startOfDay(for: $0) })
        var series: [PerformanceFactorKind: [Double?]] = [:]
        for kind in PerformanceFactorKind.allCases {
            series[kind] = grid.map { value(kind, inputs: inputs, at: $0, wornDays: wornDays) }
        }
        let snapshots = (0...historyWeeks).map { snapshot(index: $0, grid: grid, series: series, inputs: inputs) }
        let stats = Dictionary(uniqueKeysWithValues: PerformanceFactorKind.allCases.map { kind in
            let year = (series[kind] ?? [])[0...historyWeeks]
            let values = year.compactMap { $0 }.sorted()
            return (kind, FactorStats(now: year.first ?? nil, yearAgo: year.last ?? nil,
                                      baseline: values.isEmpty ? nil : values[values.count / 2], best: values.last))
        })
        return PerformanceReport(current: snapshots[0], history: Array(snapshots.reversed()), stats: stats)
    }

    /// Wert eines Faktors zum Zeitpunkt – nur Daten mit Datum im Fenster (t − Fenster, t].
    static func value(_ kind: PerformanceFactorKind, inputs: PerformanceInputs, at date: Date, wornDays: Set<Date>? = nil) -> Double? {
        let start = date.addingTimeInterval(-kind.window)
        func inWindow(_ values: [TimedValue]) -> [Double] {
            values.filter { $0.date > start && $0.date <= date && $0.value.isFinite }.map(\.value)
        }
        switch kind {
        case .aerobic:
            let values = inWindow(inputs.vo2max).sorted()
            return values.count >= minimumVO2maxValues ? values[values.count / 2] : nil
        case .trainingBase:
            // Vor der ersten erfassten Einheit hieße 0 „keine Daten“; ohne getragene Uhr ebenso – nie als „kein Training“ werten.
            guard let first = inputs.training.map(\.date).min(), first <= start else { return nil }
            let minutes = inWindow(inputs.training).reduce(0, +)
            guard minutes <= 0 else { return minutes }
            let calendar = Calendar(identifier: .gregorian)
            let worn = wornDays ?? Set(inputs.wornDays.map { calendar.startOfDay(for: $0) })
            let days = worn.filter { $0 > start.addingTimeInterval(-86400) && $0 <= date }.count
            return Double(days) >= kind.window / 86400 * wornShare ? 0 : nil
        case .speed:
            // Zweithöchste Spitze aus mind. 3 Einheiten: ein einzelner Ausreißer bestimmt den Wert nie.
            let values = inWindow(inputs.topSpeeds).sorted(by: >)
            return values.count >= minimumSpeedSessions ? values[1] : nil
        }
    }

    /// Perzentil des aktuellen Werts unter den eigenen Vergleichswerten; innerhalb der Toleranz zählt ein Wert halb (Gleichstand).
    static func percentile(_ value: Double, among history: [Double], tolerance: Double) -> Double {
        guard !history.isEmpty else { return 50 }
        let below = history.filter { $0 < value - tolerance }.count
        let ties = history.filter { abs($0 - value) <= tolerance }.count
        return (Double(below) + Double(ties) / 2) / Double(history.count) * 100
    }

    private static func snapshot(index: Int, grid: [Date], series: [PerformanceFactorKind: [Double?]],
                                 inputs: PerformanceInputs) -> PerformanceSnapshot {
        var scored: [(kind: PerformanceFactorKind, value: Double, percentile: Double, weeks: Int)] = []
        var missing: [PerformanceFactorKind: String] = [:]
        for kind in PerformanceFactorKind.allCases {
            let values = series[kind] ?? []
            guard let value = values[index] else {
                missing[kind] = missingReason(kind, inputs: inputs, at: grid[index])
                continue
            }
            let first = index + kind.referenceOffset, last = min(index + historyWeeks, values.count - 1)
            let history = first <= last ? values[first...last].compactMap { $0 } : []
            guard history.count >= minimumHistory else {
                missing[kind] = "Erst \(history.count) Vergleichswochen – gewertet ab \(minimumHistory) (etwa 3–4 Monate Daten)."
                continue
            }
            scored.append((kind, value, percentile(value, among: history, tolerance: kind.tolerance(for: value)), history.count))
        }
        let totalWeight = PerformanceFactorKind.allCases.reduce(0) { $0 + $1.weight }
        let usedWeight = scored.reduce(0) { $0 + $1.kind.weight }
        let factors = scored.map {
            PerformanceFactor(kind: $0.kind, value: $0.value, percentile: $0.percentile, weight: $0.kind.weight / usedWeight,
                              historyWeeks: $0.weeks, provisional: $0.weeks < reliableHistory)
        }
        let kinds = Set(factors.map(\.kind))
        // Mindestens zwei Faktoren, davon eine Leistungsgröße – Trainingszeit allein ist nie ein Leistungsindex.
        let enough = factors.count >= 2 && (kinds.contains(.aerobic) || kinds.contains(.speed))
        let coverage = usedWeight / totalWeight
        return PerformanceSnapshot(date: grid[index], factors: factors, missing: missing, coverage: coverage,
                                   score: enough ? factors.reduce(0) { $0 + $1.percentile * $1.weight } : nil,
                                   confidence: confidence(coverage: coverage, factors: factors))
    }

    /// Vorläufig: ein Faktor mit weniger als ~6 Monaten Vergleich. Gut: mindestens Ausdauer + ein weiterer Faktor, alle belastbar.
    static func confidence(coverage: Double, factors: [PerformanceFactor]) -> PerformanceConfidence {
        if factors.isEmpty || factors.contains(where: \.provisional) { return .provisional }
        return coverage >= 0.75 ? .good : .limited
    }

    /// Grund bezogen auf den jeweiligen Zeitpunkt – ältere Wochen sehen nur die Daten bis dahin.
    private static func missingReason(_ kind: PerformanceFactorKind, inputs: PerformanceInputs, at date: Date) -> String {
        func none(_ values: [TimedValue]) -> Bool { !values.contains { $0.date <= date } }
        return switch kind {
        case .aerobic:
            none(inputs.vo2max)
                ? "Keine VO₂max-Werte in Apple Health – die Watch schätzt sie bei Outdoor-Geh- und Lauf-Workouts."
                : "Weniger als 3 VO₂max-Werte in den letzten 30 Tagen."
        case .trainingBase:
            none(inputs.training)
                ? "Noch keine erfassten Einheiten."
                : "Zu wenig Daten: weniger als 28 Tage Historie oder Uhr zu selten getragen (0 Minuten zählen nur mit getragener Uhr)."
        case .speed:
            none(inputs.topSpeeds)
                ? "Keine Fußball-Einheit mit ausreichend genauer GPS-Route."
                : "Weniger als 3 Einheiten mit genauer GPS-Route in den letzten 60 Tagen."
        }
    }

    /// Bewusst nicht im Index – mit Grund (docs/performance-evidence.md). Angezeigt, damit klar ist, was fehlt und warum.
    static let excluded: [(factor: String, reason: String)] = [
        ("Ruhepuls", "hängt mit der Ausdauer zusammen (würde doppelt zählen) und schwankt kurzfristig mit Schlaf, Stress und Tagesform – Teil der Bereitschaft"),
        ("HRV", "die Watch misst SDNN punktuell, nicht standardisiert am Morgen – zu schwankend; Teil der Bereitschaft"),
        ("Schlaf", "Erholungsverhalten, keine Leistungsgröße – Teil der Bereitschaft"),
        ("Session-RPE / HF-Belastung", "beschreibt dieselbe Trainingsmenge wie die Trainingszeit – würde doppelt zählen"),
        ("Bereitschaft (Readiness)", "beschreibt heute – würde Tagesschwankungen in den Langzeitwert tragen"),
        ("Ø Sprinttempo, Sprintanzahl", "dieselbe Schnelligkeits-Komponente bzw. vom Spielverlauf abhängig"),
        ("HF-Erholung", "keine standardisierte Messung vorhanden"),
        ("Performance Age", "Uhr-Schätzwerte (Fehler ~7 ml/kg/min, breite Streuung) mit Altersnormen der Allgemeinbevölkerung ergäben eine Unsicherheit von Jahrzehnten"),
    ]

    // MARK: Erklärung (für das spätere ⓘ-System)

    static func explanation(_ snapshot: PerformanceSnapshot) -> ScoreExplanation {
        ScoreExplanation(
            title: "Athletic Performance Index – dein persönlicher Leistungsindex",
            meaning: "Im Mittel liegen deine aktuellen Werte höher als in so vielen Prozent deiner eigenen Vergleichswochen der letzten 12 Monate: 50 = dein Übliches, darüber = über deinem Üblichen. Nur mit dir selbst verglichen – nicht zwischen Personen und nicht über die Jahre vergleichbar, weil der Vergleichszeitraum mitwandert. Kein Alter, keine Gesundheitsaussage.",
            calculation: "Je Faktor wird der aktuelle, geglättete Wert (Fenster 4–8 Wochen) mit deinen eigenen Wochenwerten verglichen, deren Fenster vorher endet (bis 52 Wochen zurück): Anteil der Wochen darunter (0–100); Unterschiede innerhalb der Messgenauigkeit zählen als gleich. Der Index ist der gewichtete Mittelwert – Ausdauer 50 %, Trainingszeit 25 %, Schnelligkeit 25 %. Fehlende Faktoren fallen weg, die übrigen werden anteilig hochgerechnet; ein Index entsteht erst mit mindestens zwei Faktoren, davon Ausdauer oder Schnelligkeit.",
            used: snapshot.factors.map { "\($0.kind.title): \($0.kind.measure) – \($0.kind.format($0.value))" },
            missing: PerformanceFactorKind.allCases.compactMap { kind in snapshot.missing[kind].map { "\(kind.title): \($0)" } },
            influences: snapshot.factors.sorted { abs($0.percentile - 50) > abs($1.percentile - 50) }.map { factor in
                "\(factor.kind.title) \(band(factor.percentile)) (höher als in \(Int(factor.percentile.rounded())) % deiner Vergleichswochen, Anteil \(Int((factor.weight * 100).rounded())) %)"
            },
            dataSources: PerformanceFactorKind.allCases.map { "\($0.title): \($0.source)" },
            fluctuation: "Der Wert bewegt sich, wenn sich deine Cardio-Fitness-Schätzung, deine Trainingszeit der letzten 4 Wochen oder deine Spitzengeschwindigkeit verändern – und weil der Vergleichszeitraum mitwandert: Wer ein Niveau hält, nähert sich wieder 50. Viel Training hebt die Trainingszeit und kann gleichzeitig die heutige Bereitschaft senken – das widerspricht sich nicht. Ein einzelner Tag ändert den Index kaum; Veränderungen unter 10 Punkten gelten als stabil.",
            references: [
                .init(citation: "Lambe R et al. PLoS One 2025;20(5):e0323741", supports: "Apple-Watch-VO₂max: mittlerer absoluter Fehler ~7 ml/kg/min, breite Streuung – als Absolutwert ungenau"),
                .init(citation: "Helgerud J et al. Med Sci Sports Exerc 2001;33(11):1925–31", supports: "VO₂max ist bei jungen Fußballern in Wochen trainierbar (Elite-Junioren, Labormessung)"),
                .init(citation: "Thornton HR et al. Int J Sports Physiol Perform 2019;14(6):698–705", supports: "Angelehnt: Werte gegen die eigene Historie auswerten (individuelle Normen im Athleten-Monitoring)"),
                .init(citation: "Hopkins WG. Sportscience 2004;8:1–7", supports: "Angelehnt: kleinste relevante Änderung statt Messrauschen"),
                .init(citation: "Raysmith BP, Drew MK. J Sci Med Sport 2016;19(10):778–83", supports: "Indirekt: verfügbare Trainingswochen hängen mit Leistungsentwicklung zusammen (Elite-Leichtathletik)"),
                .init(citation: "Jennings D et al. Int J Sports Physiol Perform 2010;5(3):328–41", supports: "1-Hz-GPS ist bei kurzen, schnellen Läufen ungenau – Schnelligkeit mit geringerem Gewicht"),
            ],
            limitations: [
                "Nur so gut wie deine Daten: Cardio-Fitness braucht regelmäßige Outdoor-Läufe oder -Gehstrecken mit der Watch, Trainingszeit zählt nur erfasste Einheiten.",
                "Relativ zu dir selbst: 70 heißt „höher als in 70 % deiner eigenen Vergleichswochen“, nicht „fitter als andere“ und nicht „fitter als vor einem Jahr“ – dafür steht die Entwicklung in echten Einheiten darunter.",
                "Die Watch schätzt VO₂max nur; der Absolutwert kann deutlich vom Labor abweichen. Dass der eigene Verlauf robuster ist, ist plausibel, aber nicht belegt.",
                "Sprintwerte stammen aus 1-Hz-GPS und unterschätzen kurze Spitzen; mehr Einheiten bieten mehr Gelegenheiten für hohe Spitzen.",
                "Kein Performance Age: Mit Uhr-Schätzwerten und den vorhandenen Altersnormen wäre jede Alterszahl Scheingenauigkeit.",
            ]
        )
    }

    static func band(_ percentile: Double) -> String {
        percentile >= 65 ? "über deinem Üblichen" : percentile <= 35 ? "unter deinem Üblichen" : "im Bereich deines Üblichen"
    }
}
