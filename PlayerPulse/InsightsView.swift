import SwiftUI

extension InsightInputs {
    /// Aus den Daten der Übersicht – nichts Neues gemessen.
    static func make(sessions: [ActivitySession], health: HealthHistory, performanceInputs: PerformanceInputs,
                     performance: PerformanceReport?) -> InsightInputs {
        InsightInputs(
            sessions: sessions, recovery: health.recent().recovery, wellness: Array(WellnessStore.shared.entries.values),
            profile: ProfileStore.shared.profile,
            speeds: sessions.filter { $0.kind.isFootball }.compactMap { session in
                guard let id = session.workoutID, let entry = SprintStore.shared.current(id), let speed = entry.maxSpeed else { return nil }
                return SpeedPoint(sessionID: session.id, date: session.start, speed: speed, accuracy: entry.medianAccuracy)
            },
            performance: performance, performanceInputs: performanceInputs,
            tests: Array(PerformanceTestStore.shared.tests.values))
    }
}

/// „Heute für dich“ (E44): höchstens ein Haupt-Insight und zwei weitere – sonst ehrlich „nichts Auffälliges“.
struct InsightsCard: View {
    let sessions: [ActivitySession]
    let health: HealthHistory
    let performanceInputs: PerformanceInputs
    let context: SessionContext
    let available: ClosedRange<Date>
    @State private var performance: PerformanceReport?

    var body: some View {
        let report = InsightEngine.report(.make(sessions: sessions, health: health, performanceInputs: performanceInputs, performance: performance))
        Card(title: "Heute für dich", icon: "lightbulb.fill", showsChevron: true) {
            if let main = report.main {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Text(main.domain.title.uppercased()).font(.caption2.weight(.bold)).foregroundStyle(.secondary)
                        if main.quality == .limited {
                            StatusChip(title: main.quality.title, symbol: "exclamationmark.circle")
                        }
                    }
                    Text(main.title).font(.headline)
                    // Messwert und Vorschlag sichtbar getrennt – je mit eigenem Symbol, nicht nur über die Farbe.
                    Label(main.deviation, systemImage: "ruler")
                        .font(.subheadline.monospacedDigit()).lineLimit(2)
                    if let suggestion = main.suggestion {
                        Label(suggestion, systemImage: "arrow.turn.down.right")
                            .font(.subheadline).foregroundStyle(.secondary).lineLimit(2)
                    }
                }
                if !report.secondary.isEmpty {
                    Divider()
                    ForEach(report.secondary) { insight in
                        Label(insight.title, systemImage: Self.symbol(insight.domain))
                            .font(.subheadline)
                    }
                }
            } else {
                if report.buildingUp {
                    EmptyHint(icon: "hourglass", title: "Noch im Aufbau",
                              message: "Erste Hinweise nach etwa 1–2 Wochen mit Uhr – PlayerPulse vergleicht nur mit deinem eigenen Verlauf.")
                } else {
                    EmptyHint(icon: "checkmark.circle", title: "Nichts Auffälliges",
                              message: "Wo genug Daten da sind, liegen deine Werte im Bereich deines eigenen Verlaufs.")
                }
            }
        }
        .cardLink { InsightsView(report: report, context: context, available: available, health: health, performance: performance) }
        .task(id: performanceInputs) { performance = await PerformanceIntelligence.compute(performanceInputs) }
    }

    static func symbol(_ domain: Insight.Domain) -> String {
        switch domain {
        case .recovery: "bed.double.fill"
        case .load: "chart.bar.fill"
        case .speed: "bolt.fill"
        case .endurance: "lungs.fill"
        case .performance: "figure.run"
        }
    }
}

/// Alle angezeigten Insights plus, wofür die persönliche Basis noch fehlt.
struct InsightsView: View {
    let report: InsightReport
    let context: SessionContext
    let available: ClosedRange<Date>
    let health: HealthHistory
    let performance: PerformanceReport?

    var body: some View {
        List {
            if report.shown.isEmpty {
                Section {
                    EmptyHint(icon: "checkmark.circle", title: "Nichts Auffälliges",
                              message: "PlayerPulse zeigt nur Hinweise, wenn ein Wert deutlich von deinem eigenen Verlauf abweicht – sonst bleibt es hier ruhig.")
                }
            } else {
                Section {
                    ForEach(report.shown) { insight in
                        NavigationLink {
                            InsightDetailView(insight: insight, context: context, available: available, health: health, performance: performance)
                        } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Label(insight.title, systemImage: InsightsCard.symbol(insight.domain)).font(.subheadline.weight(.semibold))
                                Text(insight.deviation).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                            }
                        }
                    }
                } header: {
                    Text("Wichtigste Hinweise")
                } footer: {
                    Text("Höchstens drei – sortiert nach Datenbasis, Stärke der Abweichung, Aktualität und Bedeutung für heute.")
                }
            }
            if !report.notEnoughData.isEmpty {
                Section {
                    ForEach(report.notEnoughData, id: \.self) { Text($0).font(.subheadline) }
                } header: {
                    Text("Noch keine Einordnung möglich")
                } footer: {
                    Text("Ohne deinen eigenen Vergleichswert bewertet PlayerPulse nichts – fehlende Daten zählen nie als schlecht.")
                }
            }
            Section {
                Text("Hinweise vergleichen nur mit deinem eigenen Verlauf – nicht mit anderen Spielern, Profis oder Altersgruppen. Sie unterstützen deine Planung, ersetzen aber weder Trainer noch ärztlichen Rat.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            } footer: {
                Text(ScoreExplanation.disclaimer)
            }
        }
        .navigationTitle("Heute für dich")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// Ein Insight: Messwert · Vergleich · Einordnung · Vorschlag · Daten · Grenzen · Quellen – klar getrennt.
struct InsightDetailView: View {
    let insight: Insight
    let context: SessionContext
    let available: ClosedRange<Date>
    let health: HealthHistory
    let performance: PerformanceReport?

    var body: some View {
        List {
            Section {
                Text(insight.title).font(.title3.bold())
                HStack {
                    StatusChip(title: insight.domain.title, symbol: InsightsCard.symbol(insight.domain))
                    StatusChip(title: insight.quality.title, symbol: insight.quality == .solid ? "checkmark.seal" : "exclamationmark.circle",
                               color: insight.quality == .solid ? .green : .orange)
                }
            }
            Section("Festgestellt (Messwert)") {
                Text(insight.observation)
            }
            Section("Vergleich mit deinem Verlauf") {
                Text(insight.comparison)
                LabeledContent("Abweichung", value: insight.deviation)
            }
            Section("Was das bedeuten kann (Einordnung)") {
                Text(insight.meaning)
            }
            if let suggestion = insight.suggestion {
                Section {
                    Text(suggestion)
                } header: {
                    Text("Was du daraus ableiten kannst")
                } footer: {
                    Text("Ein Vorschlag zur Unterstützung – du und dein Trainer entscheiden.")
                }
            }
            Section("Verwendete Daten") {
                ForEach(insight.dataUsed, id: \.self) { Text($0).font(.subheadline) }
            }
            Section("Grenzen der Aussage") {
                ForEach(insight.limitations, id: \.self) { Text($0).font(.subheadline) }
            }
            if !insight.references.isEmpty {
                Section("Wissenschaftliche Grundlage") {
                    ForEach(insight.references, id: \.citation) { reference in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(reference.supports).font(.subheadline)
                            Text(reference.citation).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            }
            Section {
                NavigationLink("Zu den Daten") { destination }
            } footer: {
                Text(ScoreExplanation.disclaimer)
            }
        }
        .navigationTitle(insight.domain.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { InfoButton(explanation: explanation) }
    }

    @ViewBuilder
    private var destination: some View {
        switch insight.destination {
        case .readiness:
            ReadinessDetailView(sessions: context.sessions, health: health.recent().recovery,
                                wellness: Array(WellnessStore.shared.entries.values), profile: ProfileStore.shared.profile)
        case .load: LoadDetailView(context: context, available: available)
        case .sprints: SprintDetailView(context: context, available: available)
        case .performance:
            if let performance {
                PerformanceDetailView(report: performance, age: nil, sessions: context.sessions)
            } else {
                PerformanceTestsView(sessions: context.sessions)
            }
        case .tests: PerformanceTestsView(sessions: context.sessions)
        }
    }

    private var explanation: ScoreExplanation {
        switch insight.domain {
        case .recovery: Explanations.readiness(nil)
        case .load: Explanations.load(nil)
        case .speed: Explanations.sprint
        case .endurance, .performance: PerformanceIntelligence.explanation(PerformanceSnapshot(date: .now, factors: [], missing: [:], coverage: 0, score: nil, confidence: .provisional))
        }
    }
}
