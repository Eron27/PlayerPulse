import SwiftUI

/// Tab „Leistung“ (Phase 12.2, E51): fester Einstieg in die langfristige Entwicklung – Performance Index, Leistungstests,
/// Sprints, Normalwerte. Die Ansichten dahinter bleiben vorerst unverändert (ihr Redesign folgt in 12.3); damit hängt
/// keine Route mehr davon ab, welche Abschnitte auf „Heute“ sichtbar sind.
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
                        PerformanceIndexCard(report: report, age: data.references.age, sessions: data.sessions)
                        StatRow {
                            SprintTile(best: data.sprintBest, context: data.context, available: data.available)
                            LatestTestTile(sessions: data.sessions)
                        }
                        .fixedSize(horizontal: false, vertical: true)
                        Card(title: "Normalwerte", icon: "waveform.path.ecg", showsChevron: true, tint: MetricKind.recovery.color,
                             context: "Schlaf · Ruhepuls · HRV · Training") {
                            Text("Was für dich üblich ist – mit eigenem Zeitraum und üblichem Bereich (10.–90. Perzentil).")
                                .font(.ppSecondary)
                                .foregroundStyle(Palette.textSecondary)
                        }
                        .cardLink { BaselineDetailView(sessions: data.sessions, health: data.history, references: data.references) }
                    }
                    .padding(Spacing.m)
                    .task(id: data.performanceInputs) { report = await PerformanceIntelligence.compute(data.performanceInputs) }
                }
                .background(Palette.background)
            }
            .navigationTitle("Leistung")
        }
    }
}
