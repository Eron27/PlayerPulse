import SwiftUI

struct HistoryView: View {
    let store: TrainingStore
    let health: HealthHistoryStore
    @State private var addingMatch = false
    @State private var showHidden = false
    @State private var pending: PendingDeletion?
    @State private var deletionError: String?
    @State private var rating: ActivitySession?
    @State private var range = HistoryRange.window(.all)
    @State private var choosingRange = false

    /// Löschen immer erst nach Bestätigung.
    private enum PendingDeletion: Identifiable {
        case session(ActivitySession)
        case match(MatchRecord)

        var id: UUID {
            switch self {
            case .session(let session): session.id
            case .match(let match): match.id
            }
        }
    }

    var body: some View {
        let hidden = HiddenWorkouts.shared.hidden
        let matches = MatchStore.shared.matches.values.sorted { $0.date > $1.date }
        // Alle Einheiten genau einmal, verknüpft wie in der Übersicht (E29) – Spiele ohne Uhr chronologisch dazwischen.
        let all = ActivitySession.merge(trainings: store.trainings, workouts: health.history.workouts, matches: matches,
                                        ratings: FeedbackStore.shared.feedback, hidden: showHidden ? [] : hidden,
                                        timelines: MatchTimelineStore.shared.timelines, notes: SessionNoteStore.shared.notes)
        let entries = all.filter { range.contains($0.start) }.reversed()
        let visible = all.filter { !hidden.contains($0.id) }
        let context = SessionContext(sessions: visible, best: SprintStore.shared.best(sessions: visible)?.speed,
                                     maxHR: AthleteReferences(profile: ProfileStore.shared.profile, health: health.history, hidden: hidden).maxHR)
        NavigationStack {
            DataContainer(store: store, health: health) {
                if all.isEmpty {
                    ContentUnavailableView {
                        Label("Noch keine Einheiten", systemImage: "soccerball")
                    } description: {
                        Text("Workouts aus Apple Health erscheinen hier automatisch – Fußball, Läufe und andere Sportarten. Spiele ohne Uhr trägst du selbst ein.")
                    } actions: {
                        Button("Spiel ohne Uhr eintragen") { addingMatch = true }
                    }
                } else {
                    List {
                        Section {
                            if entries.isEmpty {
                                Text("Keine Einheiten im gewählten Zeitraum.").foregroundStyle(.secondary)
                            }
                            ForEach(entries) { session in
                                NavigationLink(value: session.id) { SessionRow(session: session) }
                                    .opacity(hidden.contains(session.id) ? 0.5 : 1)
                                    .swipeActions { actions(session, isHidden: hidden.contains(session.id)) }
                                    .swipeActions(edge: .leading) {
                                        if session.kind.isFootball {
                                            Button("Bewerten", systemImage: "hand.raised") { rating = session }
                                                .tint(.orange)
                                        }
                                    }
                            }
                        } header: {
                            if case .window(.all) = range {} else {
                                Text("Zeitraum: \(range.title) · \(entries.count) \(entries.count == 1 ? "Einheit" : "Einheiten")")
                            }
                        } footer: {
                            Text("Nach links wischen: ausblenden oder löschen (nur eigene Einheiten; andere bleiben in Apple Health). Nach rechts: bewerten.")
                        }
                    }
                }
            }
            .navigationTitle("Historie")
            .navigationDestination(for: UUID.self) { id in
                if let session = all.first(where: { $0.id == id }) {
                    SessionDetailView(session: session, best: context.best, maxHR: context.maxHR, others: visible)
                }
            }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Menu {
                        Picker("Zeitraum", selection: Binding(get: { range }, set: { range = $0 })) {
                            ForEach(BaselineWindow.allCases, id: \.self) { Text($0.title).tag(HistoryRange.window($0)) }
                            if case .custom = range { Text(range.title).tag(range) }
                        }
                        Button("Eigener Zeitraum …", systemImage: "calendar") { choosingRange = true }
                        if !hidden.isEmpty {
                            Divider()
                            Button(showHidden ? "Ausgeblendete verbergen" : "Ausgeblendete zeigen (\(hidden.count))",
                                   systemImage: showHidden ? "eye.slash" : "eye") { showHidden.toggle() }
                        }
                    } label: {
                        Label("Filter", systemImage: "line.3.horizontal.decrease.circle")
                    }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button { addingMatch = true } label: { Label("Spiel ohne Uhr", systemImage: "plus") }
                }
            }
            .sheet(isPresented: $addingMatch) { MatchForm() }
            .sheet(item: $rating) { SessionEditForm(session: $0) }
            .sheet(isPresented: $choosingRange) {
                NavigationStack {
                    Form { RangePicker(range: $range, available: RangePicker.available(sessions: all, health: health.history)) }
                        .navigationTitle("Zeitraum")
                        .navigationBarTitleDisplayMode(.inline)
                        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Fertig") { choosingRange = false } } }
                }
                .presentationDetents([.medium])
            }
            .confirmationDialog(title(pending), isPresented: Binding(get: { pending != nil }, set: { if !$0 { pending = nil } }),
                                titleVisibility: .visible, presenting: pending) { deletion in
                Button("Löschen", role: .destructive) { delete(deletion) }
            } message: { deletion in
                switch deletion {
                case .session:
                    Text("Workout und GPS-Route werden aus Apple Health gelöscht, deine Bewertung und Timeline aus PlayerPulse. Herzfrequenz- und Energiewerte bleiben in Apple Health. Eine parallel aufgezeichnete Kopie (z. B. Workout-App) erscheint danach hier. Das lässt sich nicht rückgängig machen.")
                case .match:
                    Text("Der Eintrag wird aus PlayerPulse gelöscht. Das lässt sich nicht rückgängig machen.")
                }
            }
            .alert("Löschen nicht möglich", isPresented: Binding(get: { deletionError != nil }, set: { if !$0 { deletionError = nil } })) {
                Button("OK") {}
            } message: {
                Text(deletionError ?? "")
            }
        }
    }

    @ViewBuilder
    private func actions(_ session: ActivitySession, isHidden: Bool) -> some View {
        if session.source == .manual, let match = session.matchID.flatMap({ MatchStore.shared.matches[$0] }) {
            Button("Löschen", role: .destructive) { pending = .match(match) }
        } else if isHidden {
            Button("Einblenden") { HiddenWorkouts.shared.show(session.id) }
                .tint(.green)
        } else {
            if session.source.canDelete {
                Button("Löschen", role: .destructive) { pending = .session(session) }
            }
            Button("Ausblenden") { HiddenWorkouts.shared.hide(session.id) }
                .tint(.gray)
        }
    }

    private func title(_ deletion: PendingDeletion?) -> String {
        switch deletion {
        case .session(let session): "\(session.title) vom \(session.start.formatted(date: .abbreviated, time: .shortened)) löschen?"
        case .match(let match): "Spiel vom \(match.date.formatted(date: .abbreviated, time: .shortened)) löschen?"
        case nil: ""
        }
    }

    private func delete(_ deletion: PendingDeletion) {
        switch deletion {
        case .match(let match):
            MatchStore.shared.delete(match.id)
        case .session(let session):
            Task {
                do {
                    try await store.delete(session.id)
                    await health.load(force: true)
                } catch {
                    deletionError = "Apple Health hat das Löschen abgelehnt. Du kannst die Einheit in der Health-App löschen oder hier ausblenden."
                }
            }
        }
    }
}

/// Eine Aufzeichnung – PlayerPulse, Apple Watch oder andere App. Fußball lässt sich per RPE bewerten (E12), damit
/// Session-RPE auch ohne PlayerPulse-Aufzeichnung die Hauptbelastung sein kann. Jede Zahl trägt ihre Quelle.
private struct SessionRow: View {
    let session: ActivitySession

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Label(session.title, systemImage: session.kind.sessionType.symbol).font(.headline)
                    SourceBadge(source: session.source)
                }
                Text(session.start.formatted(.dateTime.weekday(.wide).day().month().year().hour().minute()))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Text([
                    session.duration.map(Format.minutes),
                    session.distance.map(Format.km),
                    session.energy.map { "\(Int($0)) kcal" },
                    session.heartRate?.average.map { "Ø \(Format.bpm($0))" },
                ].compactMap { $0 }.joined(separator: " · "))
                .font(.footnote.monospacedDigit())
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                if let football = session.football, football.opponent != nil || football.teamGoals != nil {
                    Text([football.opponent.map { "gegen \($0)" },
                          football.teamGoals.flatMap { goals in football.goalsConceded.map { "\(goals):\($0)" } }].compactMap { $0 }.joined(separator: " · "))
                        .font(.footnote)
                }
                if session.kind.isFootball {
                    Text(session.rating.map { "Eigene Einschätzung \($0.rpe)/10" } ?? "Noch nicht bewertet")
                        .font(.footnote)
                        .foregroundStyle(session.rating == nil ? .secondary : .primary)
                }
            }
            Spacer()
            // Hauptzahl Session-RPE; ohne Bewertung bei PlayerPulse-Einheiten die HF-Belastung.
            let sessionRPE = session.load(.sessionRPE)
            if sessionRPE != nil || session.source == .playerPulse {
                VStack(alignment: .trailing) {
                    Text(Format.load(sessionRPE?.load ?? session.heartRate?.load))
                        .font(.title3.bold().monospacedDigit())
                        .foregroundStyle(sessionRPE == nil ? Color.secondary : Color.green)
                    Text(sessionRPE == nil ? "HF-Belastung" : "Session-RPE")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(.vertical, 4)
    }
}

private struct SourceBadge: View {
    let source: ActivitySession.Source

    var body: some View {
        Text(source.title)
            .font(.caption2.weight(.semibold))
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(source == .playerPulse ? Color.green.opacity(0.25) : Color.gray.opacity(0.25), in: .capsule)
    }
}
