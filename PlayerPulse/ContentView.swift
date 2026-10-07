import SwiftUI

struct ContentView: View {
    @State private var store = TrainingStore()
    @State private var health = HealthHistoryStore()
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage(Appearance.key) private var appearance = Appearance.dark

    var body: some View {
        // Vier Bereiche (Phase 12.2, E51): Heute · Training · Leistung · Profil.
        TabView {
            Tab("Heute", systemImage: "sun.max") {
                DashboardView(store: store, health: health)
            }
            Tab("Training", systemImage: "figure.soccer") {
                HistoryView(store: store, health: health)
            }
            Tab("Leistung", systemImage: "chart.line.uptrend.xyaxis") {
                PerformanceHubView(store: store, health: health)
            }
            Tab("Profil", systemImage: "person.crop.circle") {
                ProfileView(store: store, health: health)
            }
        }
        .tint(Palette.brand)
        .preferredColorScheme(appearance.colorScheme)
        // Neue Einheit (z. B. frisch von der Watch) → Historie sofort aktualisieren, nicht erst nach einer Stunde.
        // Erstes Laden der Trainings (nil → ID) nicht: Das übernimmt der parallele Start-Load.
        .onChange(of: store.trainings.first?.id) { old, _ in
            guard old != nil else { return }
            Task { await health.load(force: true) }
        }
        // Health-Daten sind bei gesperrtem iPhone nicht lesbar → Abfrage nach Rückkehr aus dem Hintergrund neu starten.
        // Kurzes Inaktiv (Kontrollzentrum, Health-Dialog) startet sie bewusst nicht neu.
        .task(id: scenePhase == .background) {
            guard scenePhase != .background else { return }
            FeedbackStore.shared.flush()
            WellnessStore.shared.flush()
            MatchStore.shared.flush()
            HiddenWorkouts.shared.flush()
            MatchTimelineStore.shared.flush()
            ProfileStore.shared.flush()
            SprintStore.shared.flush()
            WorkoutDisplayStore.shared.flush()
            PitchStore.shared.flush()
            PerformanceTestStore.shared.flush()
            DashboardLayoutStore.shared.flush()
            SessionNoteStore.shared.flush()
            await health.authorize() // einmal alle iPhone-Rechte, dann laden Historie und Trainings parallel
            async let history: Void = health.load()
            await store.observe()
            await history
        }
    }
}

/// Lade-, Leer- oder Inhaltszustand. Inhalt auch ohne eine einzige PlayerPulse-Einheit, sobald Apple Health
/// irgendetwas hat (Workouts, Schlaf, Herzwerte) – PlayerPulse funktioniert direkt nach der Installation (E27).
nonisolated enum DataState: Equatable {
    case loading, empty, ready

    /// Lädt, solange die Trainings fehlen – oder es keine gibt und die Historie noch lädt.
    static func of(trainingsLoaded: Bool, hasTrainings: Bool, historyLoaded: Bool, hasHistory: Bool, hasMatches: Bool) -> DataState {
        guard trainingsLoaded, hasTrainings || historyLoaded else { return .loading }
        return hasTrainings || hasHistory || hasMatches ? .ready : .empty
    }
}

/// Zeigt Fehler-, Lade- oder Leerzustand, sonst den Inhalt.
struct DataContainer<Content: View>: View {
    let store: TrainingStore
    let health: HealthHistoryStore
    @ViewBuilder let content: Content

    var body: some View {
        // Trainings nicht lesbar, aber Health-Historie da (Schlaf, Herzwerte, Workouts): trotzdem anzeigen.
        if let error = store.errorMessage, health.history.isEmpty {
            // Phase 12.5: eigener Grund „Datenquelle nicht verfügbar“ – nicht „keine Daten“.
            CenteredEmptyState {
                EmptyHint(.sourceUnavailable, title: String(localized: "Apple Health nicht lesbar"), message: UserMessage.health(error),
                          action: (String(localized: "Erneut versuchen"), { Task { await store.observe() } }))
                Link("Health-App öffnen", destination: URL(string: "x-apple-health://")!).frame(minHeight: TouchTarget.minimum)
            }
        } else {
            switch DataState.of(trainingsLoaded: store.isLoaded || store.errorMessage != nil, hasTrainings: !store.trainings.isEmpty, historyLoaded: health.isLoaded,
                                hasHistory: !health.history.isEmpty, hasMatches: !MatchStore.shared.matches.isEmpty) {
            case .loading:
                LoadingState(text: String(localized: "Lade Apple-Health-Daten …"))
            case .empty:
                // Apple verrät nicht, ob Lesen erlaubt ist – deshalb beide Möglichkeiten offen benennen.
                CenteredEmptyState {
                    EmptyHint(.noData, title: String(localized: "Noch keine Daten – oder keine Freigabe"),
                              message: String(localized: "PlayerPulse nutzt deine Apple-Health-Daten: Workouts, Schlaf, Ruhepuls, HRV. Starte ein Training mit „Fußball starten“ auf der Apple Watch – oder erlaube in der Health-App unter Profil › Apps › PlayerPulse den Lesezugriff."))
                    Link("Health-App öffnen", destination: URL(string: "x-apple-health://")!).frame(minHeight: TouchTarget.minimum)
                }
            case .ready:
                content
            }
        }
    }
}

#Preview {
    ContentView()
}

/// Leerzustand einer ganzen Seite (Phase 12.5) – `EmptyHint` mittig mit Rand, statt einer zweiten Leerzustands-Komponente.
struct CenteredEmptyState<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Spacing.s) { content }
                .padding(Spacing.l)
                .frame(maxWidth: 520)
                .frame(maxWidth: .infinity, minHeight: 320)
        }
        .background(Palette.background)
    }
}
