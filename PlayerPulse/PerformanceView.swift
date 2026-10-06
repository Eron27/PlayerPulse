import Charts
import SwiftUI

extension PerformanceInputs {
    /// Aus vorhandenen Daten (E39): VO₂max aus Apple Health, Minuten aller Einheiten (merge, E29 – nicht der Trainingsring),
    /// Spitzengeschwindigkeit aus dem Sprint-Cache (nur GPS-Median ≤ 15 m), getragene Tage aus dem Watch-Ruhepuls.
    /// Standardisierte Tests (E40): nur vergleichbare mit dem Label „standardisiert“, je Reihe – sie ersetzen ihren Proxy.
    static func make(sessions: [ActivitySession], vo2max: [DayValue], restingHR: [DayValue], sprints: SprintStore,
                     tests: [PerformanceTest] = []) -> PerformanceInputs {
        let measured = sessions.filter { $0.kind.isFootball }.compactMap { session -> (date: Date, speed: Double, accuracy: Double?)? in
            guard let id = session.workoutID, let entry = sprints.current(id), let speed = entry.maxSpeed else { return nil }
            return (session.start, speed, entry.medianAccuracy)
        }
        return PerformanceInputs(
            vo2max: vo2max.map { TimedValue(date: $0.date, value: $0.value) },
            training: sessions.compactMap { session in session.minutes.map { TimedValue(date: session.start, value: $0) } },
            topSpeeds: measured.filter { ($0.accuracy ?? .infinity) <= RouteQuality.limitedAccuracy }
                .map { TimedValue(date: $0.date, value: $0.speed) },
            wornDays: restingHR.map(\.date),
            tests: TestSeries.make(tests.filter { $0.type.factor != nil && $0.quality.level == .standardized }).map { series in
                TestEvidence(type: series.type, method: series.method, protocolVersion: series.protocolVersion,
                             results: series.tests.compactMap { test in
                                 test.result.map { TestEvidence.Result(date: test.date, recorded: test.recordedAt, value: $0) }
                             })
            }
        )
    }
}

extension PerformanceIntelligence {
    /// Abseits des Main Threads – bei langer Historie ~100 Wochenpunkte je Faktor.
    @concurrent static func compute(_ inputs: PerformanceInputs) async -> PerformanceReport {
        report(inputs: inputs)
    }
}

/// Darstellung der Performance-Faktoren (Phase 12.3) – Symbol, Messgrößenfarbe und Messgrenze an EINER Stelle.
/// Ausdauer = Cardio-Fitness (HF-basierte VO₂max-Schätzung) → Herzfrequenz-Farbe; Trainingszeit → Belastung; Schnelligkeit → Tempo.
extension PerformanceFactorKind {
    var symbol: String {
        switch self {
        case .aerobic: "lungs.fill"
        case .trainingBase: "clock.fill"
        case .speed: "bolt.fill"
        }
    }

    var metric: MetricKind {
        switch self {
        case .aerobic: .heartRate
        case .trainingBase: .load
        case .speed: .speed
        }
    }

    /// Dieselben Toleranzen wie `tolerance(for:)` – hier nur als Text.
    var toleranceText: String {
        switch self {
        case .aerobic: "Cardio-Fitness ±3,0 ml/kg/min"
        case .trainingBase: "Trainingszeit ±10 %"
        case .speed: "Spitzengeschwindigkeit ±5 %"
        }
    }
}

extension PerformanceReport {
    /// Rohwert eines Faktors je Woche aus den vorhandenen Wochenständen – nur Wochen mit derselben Quelle wie heute
    /// (Uhr-Schätzung und Test sind verschiedene Größen, E40). Nichts neu berechnet.
    func rawHistory(_ kind: PerformanceFactorKind) -> [(date: Date, value: Double)] {
        guard let key = current.factors.first(where: { $0.kind == kind })?.source.key else { return [] }
        return history.compactMap { snapshot in
            snapshot.factors.first { $0.kind == kind && $0.source.key == key }.map { (snapshot.date, $0.value) }
        }
    }

    /// „Vor 12 Monaten 46,0 → jetzt 48,5 ml/kg/min (höher)“ – mit Toleranz, sonst „etwa gleich“.
    func yearLine(_ kind: PerformanceFactorKind) -> String? {
        guard let stats = stats[kind], let now = stats.now else { return nil }
        guard let old = stats.yearAgo else { return "Jetzt \(kind.format(now)) – noch kein Wert von vor 12 Monaten" }
        let delta = now - old
        let word = abs(delta) <= kind.tolerance(for: now) ? "etwa gleich" : delta > 0 ? "höher" : "niedriger"
        return "Vor 12 Monaten \(kind.format(old)) → jetzt \(kind.format(now)) (\(word))"
    }

    /// „Mit Daten: Ausdauer, Schnelligkeit · fehlt: Trainingszeit“ – nur Darstellung der vorhandenen Faktoren.
    var basisLine: String {
        let present = PerformanceFactorKind.allCases.filter { kind in current.factors.contains { $0.kind == kind } }.map(\.title)
        let missing = PerformanceFactorKind.allCases.filter { current.missing[$0] != nil }.map(\.title)
        return ["\(present.count) von \(PerformanceFactorKind.allCases.count) Faktoren mit Daten" + (present.isEmpty ? "" : ": " + present.joined(separator: ", ")),
                missing.isEmpty ? nil : "fehlt: " + missing.joined(separator: ", ")].compactMap { $0 }.joined(separator: " · ")
    }
}

/// Index-Hero (Phase 12.3): Hauptkennzahl, Einordnung, Trend, Datenbasis, Zeitraum – im Leistung-Tab und im Detail gleich.
struct PerformanceHero: View {
    let report: PerformanceReport

    var body: some View {
        let current = report.current
        VStack(alignment: .leading, spacing: Spacing.s) {
            if current.score != nil {
                MetricHeader(value: current.displayScore.map(String.init) ?? "–", unit: "/ 100",
                             title: "Athletic Performance Index", subtitle: current.score.map(PerformanceIntelligence.band))
                ChipRow {
                    if let change = report.change(weeks: 13) {
                        let trend = PerformanceTrend(delta: change)
                        StatusChip(title: "90 Tage: \(trend.title)", symbol: trend.symbol)
                    }
                    ConfidenceLabel(confidence: current.confidence, coverage: current.coverage)
                }
                Text("Zeitraum: gegenüber deinen letzten 12 Monaten · 50 = dein Übliches · nur mit dir selbst verglichen")
                    .font(.ppFootnote)
                    .foregroundStyle(Palette.textSecondary)
            } else {
                // Auch ohne Index: Die Faktoren unten zeigen, was fehlt und warum.
                EmptyHint(.notEnoughPersonalData, title: "Noch kein Performance Index",
                          message: (PerformanceFactorKind.allCases.compactMap { current.missing[$0] }.first ?? "")
                            + " Gebraucht werden mindestens zwei Faktoren mit etwa 3–4 Monaten Verlauf, davon Cardio-Fitness (VO₂max) oder Sprints mit GPS.")
            }
            Text(report.basisLine).font(.ppFootnote).foregroundStyle(Palette.textSecondary)
        }
    }
}

/// Ein Faktor kompakt (Phase 12.3) – aktueller Wert, Einordnung gegen die eigenen Wochen, Anteil, 12-Monats-Vergleich,
/// „vorläufig“. Fehlt er, steht der Grund da. Nur vorhandene Werte.
struct PerformanceFactorSummary: View {
    let kind: PerformanceFactorKind
    let report: PerformanceReport

    var body: some View {
        let factor = report.current.factors.first { $0.kind == kind }
        VStack(alignment: .leading, spacing: Spacing.xs) {
            if let factor {
                // Unterzeile nur, wenn sie mehr sagt als der Faktorname (z. B. „Cardio-Fitness (VO₂max)“).
                let measure = factor.source == .proxy ? kind.proxyTitle : factor.title
                MetricHeader(value: factor.formattedValue, subtitle: measure == kind.title ? nil : measure)
                ShareBar(share: factor.percentile / 100, tint: kind.metric.color)
                    .accessibilityLabel("Einordnung gegen deine eigenen Wochen")
                    .accessibilityValue(PerformanceIntelligence.band(factor.percentile))
                ChipRow {
                    StatusChip(title: PerformanceIntelligence.band(factor.percentile), symbol: "chart.bar.xaxis")
                    if factor.provisional { StatusChip(status: .moderate, title: "vorläufig", symbol: "hourglass") }
                }
                Text("Anteil am Index \(Int((factor.weight * 100).rounded())) % · \(factor.comparisonTitle)")
                    .font(.ppFootnote)
                    .foregroundStyle(Palette.textSecondary)
                if let line = report.yearLine(kind) {
                    Text(line).font(.ppFootnote)
                }
            } else {
                Text("Fehlt – \(report.current.missing[kind] ?? "") Zählt nicht als schlecht; die anderen Faktoren werden anteilig gewichtet.")
                    .font(.ppFootnote)
                    .foregroundStyle(Palette.textSecondary)
            }
        }
    }
}

/// Detailansicht des Athletic Performance Index (E39, Phase 12.3): Index · Entwicklung · was ihn treibt (je Faktor
/// Anteil, Rohwert, Vergleich, Verlauf, Grenzen, Quelle) · Tests · bewusst nicht im Index · Erklärung.
struct PerformanceDetailView: View {
    let report: PerformanceReport
    /// Nur Kontext – fließt nicht ein.
    let age: Int?
    /// Für die Leistungstests (GPS-Vergleich beim Sprint).
    var sessions: [ActivitySession] = []

    var body: some View {
        let current = report.current
        let explanation = PerformanceIntelligence.explanation(current)
        List {
            Section {
                PerformanceHero(report: report).padding(.vertical, Spacing.xxs)
                if let score = current.score {
                    Text("Im Mittel liegen deine Werte höher als in rund \(Int((score / 5).rounded()) * 5) % deiner eigenen Vergleichswochen.")
                        .font(.ppSecondary)
                }
                if let age {
                    LabeledContent("Alter", value: "\(age) Jahre – fließt nicht ein")
                }
            } footer: {
                Text(ScoreExplanation.disclaimer)
            }
            if report.history.contains(where: { $0.score != nil }) {
                Section {
                    indexChart
                    ForEach([(4, "Index ~30 Tage"), (13, "Index ~90 Tage")], id: \.0) { weeks, title in
                        LabeledContent(title) {
                            if let change = report.change(weeks: weeks) {
                                let trend = PerformanceTrend(delta: change)
                                // HStack statt Label: Label stapelt in LabeledContent und verdoppelt die Zeilenhöhe.
                                HStack(spacing: Spacing.xxs) {
                                    Image(systemName: trend.symbol).accessibilityHidden(true)
                                    Text(trend.title)
                                }
                            } else {
                                Text("kein Vergleich").foregroundStyle(Palette.textSecondary)
                            }
                        }
                    }
                } header: {
                    Text("Entwicklung · letzte 52 Wochen")
                } footer: {
                    Text("Linie: dein Index je Woche · gestrichelt: 50 = dein Übliches"
                         + (report.history.contains { $0.score != nil && $0.sources != current.sources }
                            ? " · grau: andere Faktoren oder Quellen – nicht direkt vergleichbar" : "")
                         + " · blass: vorläufige Datenbasis.")
                }
            }
            // „Was treibt deinen Index?“ – je Faktor ein Block; der Index selbst ist über ein Jahr nicht vergleichbar
            // (wandernde Referenz), die Rohwerte schon.
            ForEach(PerformanceFactorKind.allCases, id: \.self) { kind in
                Section {
                    PerformanceFactorSummary(kind: kind, report: report).padding(.vertical, Spacing.xxs)
                    factorChart(kind)
                } header: {
                    Label(kind.title, systemImage: kind.symbol)
                        .foregroundStyle(kind.metric.color)
                } footer: {
                    let factor = current.factors.first { $0.kind == kind }
                    Text([factor.map { $0.source == .proxy ? "Quelle: \(kind.measure) – \(kind.source)." : "Quelle: Standardisierter Test (\($0.measure)) – ersetzt hier die Uhr-Schätzung." },
                          "Messgrenze: innerhalb von \(kind.toleranceText) gilt ein Wert als gleich."]
                        .compactMap { $0 }.joined(separator: " "))
                }
            }
            Section {
                let tested = current.factors.filter { $0.source != .proxy }
                if tested.isEmpty {
                    Text("Noch kein standardisierter Test im Index – bis dahin zählen die Uhr- und GPS-Werte.")
                        .font(.ppSecondary)
                        .foregroundStyle(Palette.textSecondary)
                } else {
                    ForEach(tested, id: \.kind) { factor in
                        Label(factor.title, systemImage: "checkmark.seal").font(.ppSecondary)
                    }
                }
                NavigationLink {
                    PerformanceTestsView(sessions: sessions)
                } label: {
                    Label("Leistungstests – Sprint, Submax, Yo-Yo", systemImage: "stopwatch")
                }
            } header: {
                Text("Standardisierte Tests")
            } footer: {
                Text("Ein standardisierter Test ersetzt die Uhr-Schätzung seines Bereichs, zählt aber nie zusätzlich.")
            }
            Section("Nicht im Index – bewusst") {
                ForEach(PerformanceIntelligence.excluded, id: \.factor) { item in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.factor).font(.ppSecondary)
                        Text(item.reason).font(.ppFootnote).foregroundStyle(Palette.textSecondary)
                    }
                }
            }
            Section("Erklärung") {
                Text(explanation.meaning).font(.ppSecondary)
                DisclosureGroup("Wie wird er berechnet?") { Text(explanation.calculation).font(.ppFootnote) }
                DisclosureGroup("Warum kann er schwanken?") { Text(explanation.fluctuation).font(.ppFootnote) }
                DisclosureGroup("Datenquellen") {
                    ForEach(explanation.dataSources, id: \.self) { Text($0).font(.ppFootnote) }
                }
                DisclosureGroup("Wissenschaftliche Grundlage") {
                    ForEach(explanation.references, id: \.citation) { reference in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(reference.supports).font(.ppFootnote)
                            Text(reference.citation).font(.caption2).foregroundStyle(Palette.textSecondary)
                        }
                    }
                }
                DisclosureGroup("Grenzen") {
                    ForEach(explanation.limitations, id: \.self) { Text($0).font(.ppFootnote) }
                }
                DisclosureGroup("Methode v\(PerformanceIntelligence.methodVersion)") {
                    ForEach(PerformanceIntelligence.methodChanges, id: \.self) { Text($0).font(.ppFootnote) }
                }
            }
        }
        .navigationTitle("Performance Index")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            InfoButton(explanation: explanation, context: current.displayScore.map { score in
                MetricContext(value: "\(score) / 100", status: current.score.map(PerformanceIntelligence.band),
                              usual: "50 = dein Übliches der letzten 12 Monate",
                              caution: current.confidence == .good ? nil : "Datenbasis \(current.confidence.title)")
            })
        }
    }

    /// Index je Woche in der Performance-Farbe. Wochen mit anderen Faktoren oder Quellen grau: ein Bruch, kein Trend (E40);
    /// vorläufige Wochen blass.
    private var indexChart: some View {
        let sources = report.current.sources
        let points = report.history.filter { $0.score != nil }
        return Chart {
            RuleMark(y: .value("Dein Übliches", 50))
                .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
                .foregroundStyle(Palette.textSecondary)
            ForEach(points, id: \.date) { snapshot in
                LineMark(x: .value("Woche", snapshot.date), y: .value("Index", snapshot.score ?? 0))
                    .foregroundStyle(MetricKind.performance.color)
                PointMark(x: .value("Woche", snapshot.date), y: .value("Index", snapshot.score ?? 0))
                    .foregroundStyle((snapshot.sources == sources ? MetricKind.performance.color : Palette.chartHistory)
                        .opacity(snapshot.confidence == .provisional ? 0.35 : 1))
                    .symbolSize(snapshot.date == points.last?.date ? 60 : 16)
            }
        }
        .chartYScale(domain: 0...100)
        .chartContainer(.large, label: "Wöchentlicher Verlauf des Performance Index, letzte 52 Wochen")
    }

    /// Rohwert je Woche (12 Monate) mit deinem Üblichen (Median) als Linie; aktueller Wert hervorgehoben. Unter 2 Wochen
    /// kein Diagramm – dann reicht der Text oben.
    @ViewBuilder
    private func factorChart(_ kind: PerformanceFactorKind) -> some View {
        let raw = report.rawHistory(kind)
        if raw.count >= 2 {
            let usual = report.stats[kind]?.baseline
            Chart {
                if let usual {
                    RuleMark(y: .value("Dein Übliches", usual))
                        .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
                        .foregroundStyle(Palette.textSecondary)
                }
                ForEach(raw, id: \.date) { point in
                    LineMark(x: .value("Woche", point.date), y: .value(kind.title, point.value))
                        .foregroundStyle(kind.metric.color)
                }
                if let last = raw.last {
                    PointMark(x: .value("Woche", last.date), y: .value(kind.title, last.value))
                        .foregroundStyle(kind.metric.color)
                        .symbolSize(60)
                }
            }
            .chartYScale(domain: .automatic(includesZero: false))
            .chartContainer(.medium, label: "\(kind.proxyTitle) je Woche, letzte 12 Monate")
            if let stats = report.stats[kind] {
                StatRow {
                    Stat(label: "Dein Übliches (Median)", value: stats.baseline.map(kind.format) ?? "–")
                    Stat(label: "Bestwert 12 Monate", value: stats.best.map(kind.format) ?? "–")
                }
            }
        }
    }
}

/// Datenbasis ehrlich: Stufe plus Abdeckung, nie nur eine Zahl.
struct ConfidenceLabel: View {
    let confidence: PerformanceConfidence
    let coverage: Double

    var body: some View {
        StatusChip(status: confidence == .good ? .neutral : .moderate, title: "Datenbasis \(confidence.title) · \(Int((coverage * 100).rounded())) % der Faktoren",
                   symbol: confidence == .good ? "checkmark.seal" : confidence == .limited ? "exclamationmark.circle" : "hourglass")
    }
}
