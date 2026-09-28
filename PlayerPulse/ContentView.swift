import SwiftUI

struct ContentView: View {
    @State private var store = TrainingStore()
    @State private var recovery = RecoveryStore()
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        TabView {
            Tab("Übersicht", systemImage: "gauge.with.dots.needle.67percent") {
                DashboardView(store: store, recovery: recovery)
            }
            Tab("Historie", systemImage: "list.bullet") {
                HistoryView(store: store)
            }
        }
        .tint(.green)
        .preferredColorScheme(.dark)
        // Health-Daten sind bei gesperrtem iPhone nicht lesbar → Abfrage nach Rückkehr aus dem Hintergrund neu starten.
        // Kurzes Inaktiv (Kontrollzentrum, Health-Dialog) startet sie bewusst nicht neu.
        .task(id: scenePhase == .background) {
            guard scenePhase != .background else { return }
            FeedbackStore.shared.flush()
            WellnessStore.shared.flush()
            MatchStore.shared.flush()
            await recovery.load() // fragt einmalig alle iPhone-Rechte an, danach läuft die Trainingsabfrage ohne Dialog
            await store.observe()
        }
    }
}

/// Zeigt Lade-, Fehler- oder Leerzustand – und den Inhalt erst, wenn Trainings da sind.
struct TrainingsContainer<Content: View>: View {
    let store: TrainingStore
    @ViewBuilder let content: Content

    var body: some View {
        if let error = store.errorMessage {
            ContentUnavailableView("Health nicht lesbar", systemImage: "exclamationmark.triangle", description: Text(error))
        } else if !store.isLoaded {
            ProgressView()
        } else if store.trainings.isEmpty {
            ContentUnavailableView(
                "Noch keine Trainings",
                systemImage: "soccerball",
                description: Text("Starte ein Training mit „Fußball starten“ auf der Apple Watch. Bleibt die Liste leer, prüfe in der Health-App unter Apps › PlayerPulse den Lesezugriff.")
            )
        } else {
            content
        }
    }
}

#Preview {
    ContentView()
}
