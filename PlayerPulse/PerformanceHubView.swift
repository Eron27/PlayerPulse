import SwiftUI

/// Tab „Leistung“ (Phase 12.2/12.3, E51/E52): Hero mit dem Athletic Performance Index, darunter was ihn treibt (Ausdauer,
/// Trainingszeit, Schnelligkeit – je eine Karte), dann Sprints, Leistungstests und Normalwerte. Nur vorhandene Werte;
/// jede Karte führt in ihr bestehendes Detail.
struct PerformanceHubView: View {
    let store: TrainingStore
    let health: HealthHistoryStore
    @State private var report: PerformanceReport?

    var body: some View {
        NavigationStack {
            DataContainer(store: store, health: health) {
                let data = AppData(store: store, health: health)
                ScrollView {
                    VStack(alignment: .leading, spacing: Spacing.m) {
                        if let report {
                            Card(title: String(localized: "Performance Index"), icon: "figure.run", showsChevron: true, style: .hero,
                                 tint: MetricKind.performance.color, context: String(localized: "langfristig")) {
                                PerformanceHero(report: report)
                            }
                            .cardLink { PerformanceDetailView(report: report, age: data.references.age, sessions: data.sessions) }
                            VStack(alignment: .leading, spacing: Spacing.s) {
                                SectionHeader(title: String(localized: "Was treibt deinen Index?"))
                                ForEach(PerformanceFactorKind.allCases, id: \.self) { kind in
                                    // Anteil steht im Inhalt – nicht doppelt im Kopf.
                                    Card(title: kind.title, icon: kind.symbol, showsChevron: true, tint: kind.metric.color) {
                                        PerformanceFactorSummary(kind: kind, report: report)
                                    }
                                    .cardLink { PerformanceDetailView(report: report, age: data.references.age, sessions: data.sessions) }
                                }
                            }
                        } else {
                            Card(title: String(localized: "Performance Index"), icon: "figure.run", style: .hero, tint: MetricKind.performance.color) {
                                LoadingState(text: String(localized: "Berechne Performance Index …"))
                            }
                        }
                        VStack(alignment: .leading, spacing: Spacing.s) {
                            SectionHeader(title: String(localized: "Bereiche"))
                            StatRow {
                                SprintTile(best: data.sprintBest, context: data.context, available: data.available)
                                LatestTestTile(sessions: data.sessions)
                            }
                            .fixedSize(horizontal: false, vertical: true)
                            Card(title: String(localized: "Dein Normalwert"), icon: "waveform.path.ecg", showsChevron: true, tint: MetricKind.recovery.color,
                                 context: String(localized: "Schlaf · Ruhepuls · HRV · Training")) {
                                Text("Was für dich üblich ist – mit eigenem Zeitraum und üblichem Bereich (10.–90. Perzentil).")
                                    .font(.ppSecondary)
                                    .foregroundStyle(Palette.textSecondary)
                            }
                            .cardLink { BaselineDetailView(sessions: data.sessions, health: data.history, references: data.references) }
                        }
                    }
                    .padding(Spacing.m)
                    // Entprellt wie auf Heute (Phase 12.9) – nur der letzte Eingabestand wird gerechnet.
                    .task(id: data.performanceInputs) {
                        try? await Task.sleep(for: .milliseconds(300))
                        guard !Task.isCancelled else { return }
                        let computed = await PerformanceIntelligence.compute(data.performanceInputs)
                        if !Task.isCancelled { report = computed }
                    }
                }
                .background(Palette.background)
            }
            .navigationTitle("Leistung")
            // ⓘ zur Hauptkennzahl wie auf „Heute“ (Phase 12.9).
            .toolbar {
                if let report {
                    InfoButton(explanation: PerformanceIntelligence.explanation(report.current), context: report.current.displayScore.map { score in
                        MetricContext(value: "\(score) / 100", status: report.current.score.map(PerformanceIntelligence.band),
                                      usual: String(localized: "50 = dein Übliches der letzten 12 Monate"),
                                      caution: report.current.confidence == .good ? nil : "Datenbasis \(report.current.confidence.title)")
                    })
                }
            }
        }
    }
}
