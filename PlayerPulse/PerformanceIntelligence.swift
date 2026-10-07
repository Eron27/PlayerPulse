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
    /// Standardisierte Testreihen, die einen Proxy ersetzen können (E40) – nur Tests mit dem Label „standardisiert“.
    var tests: [TestEvidence] = []
}

/// Eine Reihe standardisierter Tests (gleicher Test, gleiche Protokollversion, gleiche Methode) als Index-Eingabe (E40).
nonisolated struct TestEvidence: Equatable, Sendable {
    struct Result: Equatable, Sendable {
        let date: Date
        /// Seit wann PlayerPulse den Test kennt – frühere Wochen sehen ihn nicht (keine rückwirkende Umschreibung).
        let recorded: Date
        /// In der Einheit des Tests (Sprint s, Yo-Yo m).
        let value: Double
    }

    let type: PerformanceTestType
    let method: TestMethod
    let protocolVersion: Int
    let results: [Result]
}

/// Herkunft eines Faktors (E40): Uhr-/GPS-Proxy oder ein standardisierter Test, der ihn ersetzt.
nonisolated enum FactorSource: Equatable, Sendable {
    case proxy
    case test(type: PerformanceTestType, method: TestMethod, version: Int, date: Date)

    /// Trends vergleichen nur Werte mit derselben Quelle.
    var key: String {
        switch self {
        case .proxy: "proxy"
        case .test(let type, let method, let version, _): "\(type.rawValue).v\(version).\(method.rawValue)"
        }
    }
}

/// Faktoren des Athletic Performance Index (E39) – je Leistungsbereich genau EIN Signal, damit Korreliertes nicht doppelt
/// zählt (Ruhepuls, HRV, Schlaf, Session-RPE, Readiness bewusst nicht; Begründung in docs/performance-evidence.md).
nonisolated enum PerformanceFactorKind: String, CaseIterable, Sendable {
    case aerobic, trainingBase, speed

    var title: String {
        switch self {
        case .aerobic: String(localized: "Ausdauer")
        case .trainingBase: String(localized: "Trainingszeit")
        case .speed: String(localized: "Schnelligkeit")
        }
    }

    /// 75 % Leistungsfähigkeit, 25 % Trainingsbasis: Trainingszeit ist eine Eingangs-, keine Leistungsgröße und hängt mit
    /// den anderen zusammen; Schnelligkeit halb (1-Hz-GPS). Ein PlayerPulse-Modell, keine wissenschaftlich validierten
    /// Universalgewichte – bewusst einfache, begründete Setzung, nach 6–12 Monaten Daten prüfen. Ein standardisierter Test
    /// ersetzt den Proxy mit demselben Gewicht (E40): Das Modell bleibt gleich, mehr oder bessere Daten heben kein Gewicht an.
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
        case .aerobic: String(localized: "Cardio-Fitness (VO₂max, Apple-Schätzung), Median der letzten 30 Tage")
        case .trainingBase: String(localized: "Trainingszeit der letzten 28 Tage")
        case .speed: String(localized: "Zweithöchste Sprint-Spitzengeschwindigkeit der letzten 60 Tage")
        }
    }

    /// Name der Uhr-/GPS-Größe – im Rohwert-Verlauf, damit Testwerte nie mit ihr verwechselt werden.
    var proxyTitle: String {
        switch self {
        case .aerobic: String(localized: "Cardio-Fitness (VO₂max)")
        case .trainingBase: String(localized: "Trainingszeit")
        case .speed: "GPS-Spitzengeschwindigkeit"
        }
    }

    var source: String {
        switch self {
        case .aerobic: String(localized: "Apple Health – VO₂max-Schätzung der Apple Watch (aus Outdoor-Geh- und Lauf-Workouts), mind. 3 Werte")
        case .trainingBase: String(localized: "Apple-Health-Workouts aller erfassten Sportarten und Spiele ohne Uhr")
        case .speed: String(localized: "GPS-Route der Watch (1 Hz), nur Fußball-Einheiten mit mittlerer Genauigkeit ≤ 15 m, mind. 3 im Fenster")
        }
    }

    /// Innerhalb davon gilt ein Wert als gleich – eigene Setzung. Cardio-Fitness seit Methode v2 ±3,0 statt ±1,5: 1,5 war nur
    /// die kleinste relevante Änderung (Hopkins 2004), keine Rauschgrenze. Apple nennt als Streuung der Schätzung je Nutzer
    /// Median 1,2 und 90. Perzentil 2,6 ml/kg/min (Whitepaper 2021); Labor-VO₂max schwankt bei Trainierten um ±5,6 %
    /// (Katch 1982) – docs/performance-evidence.md.
    func tolerance(for value: Double) -> Double {
        switch self {
        case .aerobic: 3.0
        case .trainingBase: max(30, value * 0.1)
        case .speed: value * 0.05
        }
    }

    func format(_ value: Double) -> String {
        switch self {
        case .aerobic: value.formatted(.number.precision(.fractionLength(1))) + " ml/kg/min"
        case .trainingBase: String(localized: "\(Int(value.rounded())) min")
        case .speed: Format.kmh(value) + " km/h"
        }
    }
}

nonisolated enum PerformanceConfidence: Int, Comparable, Sendable {
    case provisional, limited, good

    static func < (lhs: Self, rhs: Self) -> Bool { lhs.rawValue < rhs.rawValue }

    var title: String {
        switch self {
        case .good: String(localized: "gut")
        case .limited: String(localized: "eingeschränkt")
        case .provisional: String(localized: "vorläufig")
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
    /// Vergleichswerte: Wochen ohne Überlappung mit dem aktuellen Fenster – bei einem Test die früheren Tests der Reihe.
    let historyWeeks: Int
    let provisional: Bool
    var source: FactorSource = .proxy

    var formattedValue: String {
        if case .test(let type, _, _, _) = source { return type.format(value) }
        return kind.format(value)
    }

    /// „Ausdauer – Yo-Yo IR1“: anderes Konstrukt als die Uhr-Schätzung, deshalb mit Quelle im Titel.
    var title: String {
        if case .test(let type, _, _, _) = source { return "\(kind.title) – \(type.title)" }
        return kind.title
    }

    var measure: String {
        guard case .test(let type, let method, let version, let date) = source else { return kind.measure }
        return String(localized: "\(type.title) (\(method.title), Protokoll v\(version)), letzter Test vom \(date.formatted(date: .abbreviated, time: .omitted))")
    }

    var comparisonTitle: String {
        source == .proxy ? "\(historyWeeks) Vergleichswochen" : String(localized: "\(historyWeeks) frühere Tests")
    }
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
    /// Berechnungsmethode (E40) – Trends vergleichen nur Werte derselben Methode.
    var methodVersion = PerformanceIntelligence.methodVersion

    /// Faktoren samt Quelle – Trends nur bei gleichem Satz (sonst wäre es ein anderer Index).
    var sources: [String] { factors.map { "\($0.kind.rawValue):\($0.source.key)" }.sorted() }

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
        case .rising: String(localized: "steigend")
        case .stable: String(localized: "stabil")
        case .falling: String(localized: "fallend")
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

    /// Veränderung des Index gegenüber `weeks` Wochen vorher – nur bei gleicher Methode und gleichen Faktoren samt Quelle
    /// (sonst wäre es ein anderer Index; E40).
    func change(weeks: Int) -> Double? {
        guard weeks >= 0, let now = current.score, history.count > weeks else { return nil }
        let then = history[history.count - 1 - weeks]
        guard let old = then.score, then.methodVersion == current.methodVersion, then.sources == current.sources else { return nil }
        return now - old
    }
}

/// Athletic Performance Index (E39): längerfristiges, leistungsbezogenes Profil gegen die EIGENE Historie – keine
/// Normtabelle, kein Alter, keine medizinische Aussage. Getrennt von der Readiness („Wie bereit bin ich heute?“).
nonisolated enum PerformanceIntelligence {
    /// v1 Phase 8; v2 Phase 9 (E40): Cardio-Fitness-Toleranz ±3,0, standardisierte Tests ersetzen ihren Proxy.
    /// Der ganze Verlauf wird einheitlich mit der aktuellen Methode berechnet – je Woche nur mit den damals bekannten Daten.
    static let methodVersion = 2
    static let methodChanges = [
        String(localized: "v1 (Phase 8): Cardio-Fitness, Trainingszeit und Spitzengeschwindigkeit gegen die eigene Historie."),
        String(localized: "v2 (Phase 9): Toleranz der Cardio-Fitness ±3,0 statt ±1,5 ml/kg/min; standardisierte Tests (30-m-Sprint mit Lichtschranke, Yo-Yo IR1 mit offiziellem Audio) ersetzen den Proxy ihres Bereichs."),
    ]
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
    /// Ein Test ersetzt den Proxy nur, solange er höchstens so alt ist …
    static let testMaxAge: TimeInterval = 90 * 86400
    /// … und mindestens so viele frühere Tests derselben Reihe aus den 18 Monaten davor vorliegen; „vorläufig“ unter 5.
    static let minimumEarlierTests = 3
    static let reliableEarlierTests = 5
    static let testLookback: TimeInterval = 548 * 86400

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
        var scored: [(kind: PerformanceFactorKind, value: Double, percentile: Double, weeks: Int, provisional: Bool, source: FactorSource)] = []
        var missing: [PerformanceFactorKind: String] = [:]
        for kind in PerformanceFactorKind.allCases {
            // Standardisierter Test statt Proxy – ersetzt, zählt nie zusätzlich (E40).
            if let test = testFactor(kind, inputs: inputs, at: grid[index]) {
                scored.append((kind, test.value, test.percentile, test.earlier, test.earlier < reliableEarlierTests, test.source))
                continue
            }
            let values = series[kind] ?? []
            guard let value = values[index] else {
                missing[kind] = missingReason(kind, inputs: inputs, at: grid[index])
                continue
            }
            let first = index + kind.referenceOffset, last = min(index + historyWeeks, values.count - 1)
            let history = first <= last ? values[first...last].compactMap { $0 } : []
            guard history.count >= minimumHistory else {
                missing[kind] = String(localized: "Erst \(history.count) Vergleichswochen – gewertet ab \(minimumHistory) (etwa 3–4 Monate Daten).")
                continue
            }
            scored.append((kind, value, percentile(value, among: history, tolerance: kind.tolerance(for: value)), history.count,
                           history.count < reliableHistory, .proxy))
        }
        let totalWeight = PerformanceFactorKind.allCases.reduce(0) { $0 + $1.weight }
        let usedWeight = scored.reduce(0) { $0 + $1.kind.weight }
        let factors = scored.map {
            PerformanceFactor(kind: $0.kind, value: $0.value, percentile: $0.percentile, weight: $0.kind.weight / usedWeight,
                              historyWeeks: $0.weeks, provisional: $0.provisional, source: $0.source)
        }
        let kinds = Set(factors.map(\.kind))
        // Mindestens zwei Faktoren, davon eine Leistungsgröße – Trainingszeit allein ist nie ein Leistungsindex.
        let enough = factors.count >= 2 && (kinds.contains(.aerobic) || kinds.contains(.speed))
        let coverage = usedWeight / totalWeight
        return PerformanceSnapshot(date: grid[index], factors: factors, missing: missing, coverage: coverage,
                                   score: enough ? factors.reduce(0) { $0 + $1.percentile * $1.weight } : nil,
                                   confidence: confidence(coverage: coverage, factors: factors))
    }

    /// Standardisierter Test zum Zeitpunkt (E40): letzter bis dahin bekannter Test der Reihe höchstens 90 Tage alt, mindestens
    /// 3 frühere Tests derselben Reihe aus den 18 Monaten davor – Perzentil gegen diese Tests (Sprintzeit: niedriger = besser),
    /// innerhalb der kleinsten echten Veränderung als Gleichstand. Mehrere Reihen → die mit dem jüngsten Test.
    static func testFactor(_ kind: PerformanceFactorKind, inputs: PerformanceInputs, at date: Date)
        -> (value: Double, percentile: Double, earlier: Int, source: FactorSource)? {
        let candidates = inputs.tests.filter { $0.type.factor == kind }.compactMap { evidence -> (value: Double, percentile: Double, earlier: Int, source: FactorSource)? in
            let known = evidence.results.filter { $0.date <= date && $0.recorded <= date && $0.value.isFinite }
                .sorted { $0.date < $1.date }
            guard let latest = known.last, date.timeIntervalSince(latest.date) <= testMaxAge else { return nil }
            let earlier = known.dropLast().filter { latest.date.timeIntervalSince($0.date) <= testLookback }.map(\.value)
            guard earlier.count >= minimumEarlierTests else { return nil }
            let sign = evidence.type.higherIsBetter ? 1.0 : -1.0
            let tolerance = evidence.type.meaningfulChange(at: latest.value, method: evidence.method)
            return (latest.value, percentile(sign * latest.value, among: earlier.map { sign * $0 }, tolerance: tolerance), earlier.count,
                    .test(type: evidence.type, method: evidence.method, version: evidence.protocolVersion, date: latest.date))
        }
        return candidates.max { a, b in
            guard case .test(_, _, _, let first) = a.source, case .test(_, _, _, let second) = b.source else { return false }
            return first < second
        }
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
                ? String(localized: "Keine VO₂max-Werte in Apple Health – die Watch schätzt sie bei Outdoor-Geh- und Lauf-Workouts.")
                : String(localized: "Weniger als 3 VO₂max-Werte in den letzten 30 Tagen.")
        case .trainingBase:
            none(inputs.training)
                ? String(localized: "Noch keine erfassten Einheiten.")
                : String(localized: "Zu wenig Daten: weniger als 28 Tage Historie oder Uhr zu selten getragen (0 Minuten zählen nur mit getragener Uhr).")
        case .speed:
            none(inputs.topSpeeds)
                ? String(localized: "Keine Fußball-Einheit mit ausreichend genauer GPS-Route.")
                : String(localized: "Weniger als 3 Einheiten mit genauer GPS-Route in den letzten 60 Tagen.")
        }
    }

    /// Bewusst nicht im Index – mit Grund (docs/performance-evidence.md). Angezeigt, damit klar ist, was fehlt und warum.
    static let excluded: [(factor: String, reason: String)] = [
        (String(localized: "Ruhepuls"), String(localized: "hängt mit der Ausdauer zusammen (würde doppelt zählen) und schwankt kurzfristig mit Schlaf, Stress und Tagesform – Teil der Tagesform")),
        ("HRV", String(localized: "die Watch misst SDNN punktuell, nicht standardisiert am Morgen – zu schwankend; Teil der Tagesform")),
        (String(localized: "Schlaf"), String(localized: "Erholungsverhalten, keine Leistungsgröße – Teil der Tagesform")),
        (String(localized: "Session-RPE / HF-Belastung"), String(localized: "beschreibt dieselbe Trainingsmenge wie die Trainingszeit – würde doppelt zählen")),
        (String(localized: "Tagesform"), String(localized: "beschreibt heute – würde Tagesschwankungen in den Langzeitwert tragen")),
        (String(localized: "Ø Sprinttempo, Sprintanzahl"), String(localized: "dieselbe Schnelligkeits-Komponente bzw. vom Spielverlauf abhängig")),
        (String(localized: "Submax-Lauf (Belastungs-HF, HF-Erholung)"), String(localized: "eigener Verlauf unter Leistungstests – reagiert auch auf Müdigkeit, Hitze und Flüssigkeit und würde neben der Ausdauer doppelt zählen")),
        (String(localized: "Yo-Yo IR2, Sprints mit Handstoppung"), String(localized: "nur eigener Verlauf: IR2 misst stärker die anaerobe Komponente, Handzeiten sind für den Index zu ungenau")),
        (String(localized: "Performance Age"), String(localized: "Uhr-Schätzwerte (Fehler ~7 ml/kg/min, breite Streuung) mit Altersnormen der Allgemeinbevölkerung ergäben eine Unsicherheit von Jahrzehnten")),
    ]

    // MARK: Erklärung (für das spätere ⓘ-System)

    static func explanation(_ snapshot: PerformanceSnapshot) -> ScoreExplanation {
        ScoreExplanation(
            title: String(localized: "Athletic Performance Index – dein persönlicher Leistungsindex"),
            meaning: String(localized: "Im Mittel liegen deine aktuellen Werte höher als in so vielen Prozent deiner eigenen Vergleichswochen der letzten 12 Monate: 50 = dein Übliches, darüber = über deinem Üblichen. Nur mit dir selbst verglichen – nicht zwischen Personen und nicht über die Jahre vergleichbar, weil der Vergleichszeitraum mitwandert. Kein Alter, keine Gesundheitsaussage."),
            calculation: String(localized: "Je Faktor wird der aktuelle, geglättete Wert (Fenster 4–8 Wochen) mit deinen eigenen Wochenwerten verglichen, deren Fenster vorher endet (bis 52 Wochen zurück): Anteil der Wochen darunter (0–100); Unterschiede innerhalb der Messgenauigkeit zählen als gleich. Der Index ist der gewichtete Mittelwert – Ausdauer 50 %, Trainingszeit 25 %, Schnelligkeit 25 % (ein PlayerPulse-Modell, keine wissenschaftlich validierten Gewichte). Fehlende Faktoren fallen weg, die übrigen werden anteilig hochgerechnet; ein Index entsteht erst mit mindestens zwei Faktoren, davon Ausdauer oder Schnelligkeit. Standardisierte Tests (30-m-Sprint mit Lichtschranke, Yo-Yo IR1 mit offiziellem Audio) ersetzen die Uhr-Schätzung ihres Bereichs, solange der letzte Test höchstens 90 Tage alt ist und mindestens 3 frühere vergleichbare Tests aus 18 Monaten vorliegen – verglichen wird dann mit diesen Tests, das Gewicht bleibt gleich."),
            used: snapshot.factors.map { "\($0.title): \($0.measure) – \($0.formattedValue)" },
            missing: PerformanceFactorKind.allCases.compactMap { kind in snapshot.missing[kind].map { "\(kind.title): \($0)" } },
            influences: snapshot.factors.sorted { abs($0.percentile - 50) > abs($1.percentile - 50) }.map { factor in
                String(localized: "\(factor.title) \(band(factor.percentile)) (höher als in \(Int(factor.percentile.rounded())) % deiner \(factor.source == .proxy ? String(localized: "Vergleichswochen") : String(localized: "\(factor.historyWeeks) früheren Tests")), Anteil \(Int((factor.weight * 100).rounded())) %)")
            },
            dataSources: PerformanceFactorKind.allCases.map { "\($0.title): \($0.source)" }
                + [String(localized: "Leistungstests (ersetzen, zählen nie zusätzlich): 30-m-Sprint mit Lichtschranke → Schnelligkeit, Yo-Yo IR1 mit offiziellem Audio → Ausdauer")],
            fluctuation: String(localized: "Der Wert bewegt sich, wenn sich deine Cardio-Fitness-Schätzung, deine Trainingszeit der letzten 4 Wochen oder deine Spitzengeschwindigkeit verändern – und weil der Vergleichszeitraum mitwandert: Wer ein Niveau hält, nähert sich wieder 50. Viel Training hebt die Trainingszeit und kann gleichzeitig die heutige Tagesform senken – das widerspricht sich nicht. Ein einzelner Tag ändert den Index kaum; Veränderungen unter 10 Punkten gelten als stabil."),
            references: [
                .init(citation: String(localized: "Lambe R et al. PLoS One 2025;20(5):e0323741"), supports: String(localized: "Apple-Watch-VO₂max: mittlerer absoluter Fehler ~7 ml/kg/min, breite Streuung – als Absolutwert ungenau")),
                .init(citation: String(localized: "Helgerud J et al. Med Sci Sports Exerc 2001;33(11):1925–31"), supports: String(localized: "VO₂max ist bei jungen Fußballern in Wochen trainierbar (Elite-Junioren, Labormessung)")),
                .init(citation: String(localized: "Thornton HR et al. Int J Sports Physiol Perform 2019;14(6):698–705"), supports: String(localized: "Angelehnt: Werte gegen die eigene Historie auswerten (individuelle Normen im Athleten-Monitoring)")),
                .init(citation: String(localized: "Hopkins WG. Sportscience 2004;8:1–7"), supports: String(localized: "Angelehnt: kleinste relevante Änderung – Trainingszeit und Spitzengeschwindigkeit")),
                .init(citation: String(localized: "Apple. Using Apple Watch to Estimate Cardio Fitness with VO₂ max. Whitepaper 2021"), supports: String(localized: "Streuung der Schätzung je Nutzer: Median 1,2, 90. Perzentil 2,6 ml/kg/min – Grundlage der Toleranz ±3,0 (eigene Setzung)")),
                .init(citation: String(localized: "Katch VL et al. Med Sci Sports Exerc 1982;14(1):21–5"), supports: String(localized: "Labor-VO₂max schwankt bei Trainierten von Test zu Test um bis zu ±5,6 % (5 Personen)")),
                .init(citation: String(localized: "Raysmith BP, Drew MK. J Sci Med Sport 2016;19(10):778–83"), supports: String(localized: "Indirekt: verfügbare Trainingswochen hängen mit Leistungsentwicklung zusammen (Elite-Leichtathletik)")),
                .init(citation: String(localized: "Jennings D et al. Int J Sports Physiol Perform 2010;5(3):328–41"), supports: String(localized: "1-Hz-GPS ist bei kurzen, schnellen Läufen ungenau – Schnelligkeit mit geringerem Gewicht")),
            ],
            limitations: [
                String(localized: "Nur so gut wie deine Daten: Cardio-Fitness braucht regelmäßige Outdoor-Läufe oder -Gehstrecken mit der Watch, Trainingszeit zählt nur erfasste Einheiten."),
                String(localized: "Relativ zu dir selbst: 70 heißt „höher als in 70 % deiner eigenen Vergleichswochen“, nicht „fitter als andere“ und nicht „fitter als vor einem Jahr“ – dafür steht die Entwicklung in echten Einheiten darunter."),
                String(localized: "Die Watch schätzt VO₂max nur; der Absolutwert kann deutlich vom Labor abweichen. Dass der eigene Verlauf robuster ist, ist plausibel, aber nicht belegt."),
                String(localized: "Ohne Sprinttest stammen Sprintwerte aus 1-Hz-GPS und unterschätzen kurze Spitzen; mehr Einheiten bieten mehr Gelegenheiten für hohe Spitzen."),
                String(localized: "Ein Test misst etwas anderes als sein Proxy (Yo-Yo IR1: intermittierende Ausdauer statt VO₂max; 30-m-Zeit: Beschleunigung und Tempo statt GPS-Spitze) – Trends gibt es deshalb nur bei gleicher Quelle."),
                String(localized: "Kein Performance Age: Mit Uhr-Schätzwerten und den vorhandenen Altersnormen wäre jede Alterszahl Scheingenauigkeit."),
                String(localized: "Methode v\(methodVersion): Der Verlauf wird einheitlich mit dieser Methode berechnet, je Woche nur mit den damals bekannten Daten – nachträglich eingetragene Tests zählen erst ab ihrer Erfassung."),
            ],
            usage: String(localized: "Tab „Leistung“ und Performance-Detail – zeigt deine langfristige Entwicklung. Fließt nicht in die Tagesform ein und ist keine Trainingsvorgabe."),
            reliability: String(localized: "Abhängig von der Datenbasis: Mit wenig Verlauf oder fehlenden Faktoren ist der Index „vorläufig“ und so gekennzeichnet. Uhr-Schätzungen (VO₂max, 1-Hz-GPS) sind ungenauer als standardisierte Tests."),
            assessment: String(localized: "Nur gegen dich selbst: ab 65 „über deinem Üblichen“, bis 35 „unter deinem Üblichen“, dazwischen „im Bereich deines Üblichen“. Veränderungen unter \(Int(trendThreshold)) Punkten gelten als stabil."),
            origin: .personalCalculation,
            personalBaseline: true,
            action: String(localized: "Lies den Index über Wochen, nicht von Tag zu Tag. Für einen belastbareren Wert helfen Einheiten mit guter GPS-Qualität, Outdoor-Läufe für die Cardio-Fitness und standardisierte Leistungstests.")
        )
    }

    static func band(_ percentile: Double) -> String {
        percentile >= 65 ? String(localized: "über deinem Üblichen") : percentile <= 35 ? String(localized: "unter deinem Üblichen") : String(localized: "im Bereich deines Üblichen")
    }
}
