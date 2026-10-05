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

/// Detailansicht des Athletic Performance Index (E39): Wert, Entwicklung, Faktoren, Datenbasis, Erklärung.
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
                VStack(alignment: .leading, spacing: 10) {
                    MetricHeader(value: current.displayScore.map(String.init) ?? "–", unit: "/ 100",
                                 title: "Athletic Performance Index", subtitle: current.score.map(PerformanceIntelligence.band))
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Persönlicher Leistungsindex – gegenüber deinen letzten 12 Monaten").font(.subheadline.bold())
                        if let score = current.score {
                            Text("Im Mittel liegen deine Werte höher als in rund \(Int((score / 5).rounded()) * 5) % deiner eigenen Vergleichswochen. 50 = dein Übliches.")
                                .font(.subheadline)
                        }
                    }
                    // Datenbasis auf einen Blick: Stufe, Abdeckung und welche Faktoren tragen – Details je Faktor unten.
                    VStack(alignment: .leading, spacing: 6) {
                        ConfidenceLabel(confidence: current.confidence, coverage: current.coverage)
                        Text(Self.basisLine(current)).font(.caption).foregroundStyle(.secondary)
                    }
                }
                .padding(.vertical, 4)
                if let age {
                    LabeledContent("Alter", value: "\(age) Jahre – fließt nicht ein")
                }
            } footer: {
                Text(ScoreExplanation.disclaimer)
            }
            if report.history.contains(where: { $0.score != nil }) {
                Section("Entwicklung") {
                    chart
                    ForEach([(4, "Index ~30 Tage"), (13, "Index ~90 Tage")], id: \.0) { weeks, title in
                        LabeledContent(title) {
                            if let change = report.change(weeks: weeks) {
                                let trend = PerformanceTrend(delta: change)
                                // HStack statt Label: Label stapelt in LabeledContent und verdoppelt die Zeilenhöhe.
                                HStack(spacing: 4) {
                                    Image(systemName: trend.symbol)
                                    Text(trend.title)
                                }
                            } else {
                                Text("kein Vergleich").foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
            // Je Faktor ein Block (Phase 11.1): Anteil am Index und Entwicklung in echten Einheiten zusammen – der Index selbst
            // ist über ein Jahr nicht vergleichbar (wandernde Referenz), die Rohwerte schon.
            ForEach(PerformanceFactorKind.allCases, id: \.self) { kind in
                Section {
                    if let factor = current.factors.first(where: { $0.kind == kind }) {
                        FactorRow(factor: factor)
                    } else {
                        Text("Fehlt – \(current.missing[kind] ?? "") Zählt nicht als schlecht; die anderen Faktoren werden anteilig gewichtet.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    if let stats = report.stats[kind], let now = stats.now {
                        VStack(alignment: .leading, spacing: 2) {
                            // Immer die Uhr-/GPS-Werte – Testwerte haben ihren eigenen Verlauf unter Leistungstests.
                            Text("Echte Werte · \(kind.proxyTitle)").font(.subheadline.bold())
                            Text(Self.yearLine(kind, stats: stats, now: now)).font(.caption)
                            Text([stats.baseline.map { "Dein Übliches (Median 12 Monate): \(kind.format($0))" },
                                  stats.best.map { "Bestwert 12 Monate: \(kind.format($0))" }].compactMap { $0 }.joined(separator: " · "))
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }
                } header: {
                    Label(kind.title, systemImage: Self.symbol(kind))
                } footer: {
                    Text((kind == PerformanceFactorKind.allCases.first
                          ? "Balken: Anteil deiner eigenen Wochen (letzte 52) bzw. früheren Tests, in denen der Wert niedriger lag – 50 = typisch für dich. "
                          : "") + "Innerhalb der Messgenauigkeit gilt ein Wert als gleich: \(Self.tolerance(kind)).")
                }
            }
            Section {
                let tested = current.factors.filter { $0.source != .proxy }
                if tested.isEmpty {
                    Text("Noch kein standardisierter Test im Index – bis dahin zählen die Uhr- und GPS-Werte.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(tested, id: \.kind) { factor in
                        Label(factor.title, systemImage: "checkmark.seal").font(.subheadline)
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
                        Text(item.factor).font(.subheadline)
                        Text(item.reason).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            Section("Erklärung") {
                Text(explanation.meaning).font(.subheadline)
                DisclosureGroup("Wie wird er berechnet?") { Text(explanation.calculation).font(.caption) }
                DisclosureGroup("Warum kann er schwanken?") { Text(explanation.fluctuation).font(.caption) }
                DisclosureGroup("Datenquellen") {
                    ForEach(explanation.dataSources, id: \.self) { Text($0).font(.caption) }
                }
                DisclosureGroup("Wissenschaftliche Grundlage") {
                    ForEach(explanation.references, id: \.citation) { reference in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(reference.supports).font(.caption)
                            Text(reference.citation).font(.caption2).foregroundStyle(.secondary)
                        }
                    }
                }
                DisclosureGroup("Grenzen") {
                    ForEach(explanation.limitations, id: \.self) { Text($0).font(.caption) }
                }
                DisclosureGroup("Methode v\(PerformanceIntelligence.methodVersion)") {
                    ForEach(PerformanceIntelligence.methodChanges, id: \.self) { Text($0).font(.caption) }
                }
            }
        }
        .navigationTitle("Performance")
        .navigationBarTitleDisplayMode(.inline)
    }

    /// „Mit Daten: Ausdauer, Schnelligkeit · fehlt: Trainingszeit“ – nur Darstellung der vorhandenen Faktoren.
    private static func basisLine(_ snapshot: PerformanceSnapshot) -> String {
        let present = PerformanceFactorKind.allCases.filter { kind in snapshot.factors.contains { $0.kind == kind } }.map(\.title)
        let missing = PerformanceFactorKind.allCases.filter { snapshot.missing[$0] != nil }.map(\.title)
        return ["\(present.count) von \(PerformanceFactorKind.allCases.count) Faktoren mit Daten" + (present.isEmpty ? "" : ": " + present.joined(separator: ", ")),
                missing.isEmpty ? nil : "fehlt: " + missing.joined(separator: ", ")].compactMap { $0 }.joined(separator: " · ")
    }

    private static func symbol(_ kind: PerformanceFactorKind) -> String {
        switch kind {
        case .aerobic: "lungs.fill"
        case .trainingBase: "clock.fill"
        case .speed: "bolt.fill"
        }
    }

    /// Dieselben Toleranzen wie `PerformanceFactorKind.tolerance(for:)` – hier nur als Text.
    private static func tolerance(_ kind: PerformanceFactorKind) -> String {
        switch kind {
        case .aerobic: "Cardio-Fitness ±3,0 ml/kg/min"
        case .trainingBase: "Trainingszeit ±10 %"
        case .speed: "Spitzengeschwindigkeit ±5 %"
        }
    }

    /// „vor 12 Monaten 46,0 → jetzt 48,5 ml/kg/min (höher)“ – mit Toleranz, sonst „etwa gleich“.
    private static func yearLine(_ kind: PerformanceFactorKind, stats: FactorStats, now: Double) -> String {
        guard let old = stats.yearAgo else { return "Jetzt \(kind.format(now)) – noch kein Wert von vor 12 Monaten" }
        let delta = now - old
        let word = abs(delta) <= kind.tolerance(for: now) ? "etwa gleich" : delta > 0 ? "höher" : "niedriger"
        return "Vor 12 Monaten \(kind.format(old)) → jetzt \(kind.format(now)) (\(word))"
    }

    /// Wochen mit anderen Faktoren oder Quellen (z. B. VO₂max statt Yo-Yo) grau: ein Bruch, kein Trend (E40).
    private var chart: some View {
        let sources = report.current.sources
        return Chart {
            ForEach(report.history.filter { $0.score != nil }, id: \.date) { snapshot in
                LineMark(x: .value("Woche", snapshot.date), y: .value("Index", snapshot.score ?? 0))
                    .foregroundStyle(.green)
                PointMark(x: .value("Woche", snapshot.date), y: .value("Index", snapshot.score ?? 0))
                    .foregroundStyle((snapshot.sources == sources ? Color.green : .gray).opacity(snapshot.confidence == .provisional ? 0.35 : 1))
                    .symbolSize(18)
            }
            RuleMark(y: .value("Dein Übliches", 50))
                .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
                .foregroundStyle(.secondary)
        }
        .chartYScale(domain: 0...100)
        .chartContainer(.large, label: "Wöchentlicher Verlauf des Performance Index")
        .overlay(alignment: .bottomLeading) {
            if report.history.contains(where: { $0.score != nil && $0.sources != sources }) {
                Text("Grau: andere Faktoren oder Quellen – nicht direkt vergleichbar").font(.caption2).foregroundStyle(.secondary)
                    .offset(y: 18)
            }
        }
        .padding(.bottom, report.history.contains(where: { $0.score != nil && $0.sources != sources }) ? 18 : 0)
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

private struct FactorRow: View {
    let factor: PerformanceFactor

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
                // Der Block trägt schon den Faktornamen; nur ein Test nennt seine Quelle im Titel.
                Text(factor.source == .proxy ? "Im Index" : factor.title).font(.subheadline.bold())
                Spacer()
                Text(factor.formattedValue).font(.headline.monospacedDigit())
            }
            ShareBar(share: factor.percentile / 100)
            Text("\(PerformanceIntelligence.band(factor.percentile)) · Anteil \(Int((factor.weight * 100).rounded())) % · \(factor.comparisonTitle)"
                 + (factor.provisional ? " · vorläufig" : ""))
                .font(.caption)
                .foregroundStyle(factor.provisional ? StatusLevel.moderate.color : Palette.textSecondary)
            if factor.source == .proxy {
                Text(factor.kind.measure + " – " + factor.kind.source).font(.caption2).foregroundStyle(.secondary)
            } else {
                Text("Standardisierter Test: " + factor.measure + " – ersetzt hier die Uhr-Schätzung").font(.caption2).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 2)
    }
}
