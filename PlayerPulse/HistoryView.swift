import SwiftUI

/// Eine Zeile der Historie: PlayerPulse-Einheit (live aus TrainingStore) oder anderes Health-Workout.
nonisolated struct HistoryEntry: Identifiable {
    let id: UUID
    let date: Date
    let training: Training?
    let workout: HistoricalWorkout?
    let isHidden: Bool

    var source: HistoricalWorkout.Source { training != nil ? .playerPulse : workout?.source ?? .other }

    /// PlayerPulse-Einheiten aus `trainings`, andere Health-Workouts aus der (deduplizierten) Historie; Ausgeblendete nur
    /// mit `showHidden`. Neueste zuerst.
    static func list(trainings: [Training], history: [HistoricalWorkout], hidden: Set<UUID>, showHidden: Bool) -> [HistoryEntry] {
        let own = Set(trainings.map(\.id))
        let entries = trainings.map { HistoryEntry(id: $0.id, date: $0.date, training: $0, workout: nil, isHidden: hidden.contains($0.id)) }
            + history.filter { $0.source != .playerPulse && !own.contains($0.id) }
            .map { HistoryEntry(id: $0.id, date: $0.start, training: nil, workout: $0, isHidden: hidden.contains($0.id)) }
        return entries.filter { showHidden || !$0.isHidden }.sorted { $0.date > $1.date }
    }
}

struct HistoryView: View {
    let store: TrainingStore
    let health: HealthHistoryStore
    @State private var editing: MatchRecord?
    @State private var addingMatch = false
    @State private var showHidden = false
    @State private var pending: PendingDeletion?
    @State private var deletionError: String?

    /// Löschen immer erst nach Bestätigung.
    private enum PendingDeletion: Identifiable {
        case training(Training)
        case match(MatchRecord)

        var id: UUID {
            switch self {
            case .training(let training): training.id
            case .match(let match): match.id
            }
        }
    }

    var body: some View {
        let hidden = HiddenWorkouts.shared.hidden
        let entries = HistoryEntry.list(trainings: store.trainings, history: health.history.workouts, hidden: hidden, showHidden: showHidden)
        let matches = MatchStore.shared.matches.values.sorted { $0.date > $1.date }
        NavigationStack {
            DataContainer(store: store, health: health) {
                if entries.isEmpty && matches.isEmpty {
                    ContentUnavailableView(
                        "Noch keine Einheiten",
                        systemImage: "soccerball",
                        description: Text("Workouts aus Apple Health erscheinen hier automatisch – Fußball, Läufe und andere Sportarten.")
                    )
                } else {
                    List {
                        Section {
                            ForEach(entries) { entry in
                                row(entry)
                                    .opacity(entry.isHidden ? 0.5 : 1)
                                    .swipeActions { actions(entry) }
                            }
                        } footer: {
                            Text("Löschen kann PlayerPulse nur eigene Einheiten. Workouts anderer Apps lassen sich ausblenden – sie bleiben in Apple Health.")
                        }
                        if !matches.isEmpty {
                            Section("Spiele ohne Uhr") {
                                ForEach(matches) { match in
                                    Button { editing = match } label: { MatchRow(match: match) }
                                        .buttonStyle(.plain)
                                        .swipeActions {
                                            Button("Löschen", role: .destructive) { pending = .match(match) }
                                        }
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle("Historie")
            .toolbar {
                if !hidden.isEmpty {
                    ToolbarItem(placement: .topBarLeading) {
                        Button(showHidden ? "Ausgeblendete verbergen" : "Ausgeblendete (\(hidden.count))") { showHidden.toggle() }
                    }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button { addingMatch = true } label: { Label("Spiel ohne Uhr", systemImage: "plus") }
                }
            }
            .sheet(isPresented: $addingMatch) { MatchForm() }
            .sheet(item: $editing) { MatchForm(match: $0) }
            .confirmationDialog(title(pending), isPresented: Binding(get: { pending != nil }, set: { if !$0 { pending = nil } }),
                                titleVisibility: .visible, presenting: pending) { deletion in
                Button("Löschen", role: .destructive) { delete(deletion) }
            } message: { deletion in
                switch deletion {
                case .training:
                    Text("Workout und GPS-Route werden aus Apple Health gelöscht, deine Bewertung aus PlayerPulse. Herzfrequenz- und Energiewerte bleiben in Apple Health. Eine parallel aufgezeichnete Kopie (z. B. Workout-App) erscheint danach hier. Das lässt sich nicht rückgängig machen.")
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
    private func row(_ entry: HistoryEntry) -> some View {
        if let training = entry.training {
            TrainingRow(training: training, rpe: FeedbackStore.shared.feedback[training.id]?.rpe)
        } else if let workout = entry.workout {
            WorkoutRow(workout: workout, rpe: FeedbackStore.shared.feedback[workout.id]?.rpe)
        }
    }

    @ViewBuilder
    private func actions(_ entry: HistoryEntry) -> some View {
        if entry.isHidden {
            Button("Einblenden") { HiddenWorkouts.shared.show(entry.id) }
                .tint(.green)
        } else {
            if let training = entry.training, entry.source.canDelete {
                Button("Löschen", role: .destructive) { pending = .training(training) }
            }
            Button("Ausblenden") { HiddenWorkouts.shared.hide(entry.id) }
                .tint(.gray)
        }
    }

    private func title(_ deletion: PendingDeletion?) -> String {
        switch deletion {
        case .training(let training): "\(training.type.title) vom \(training.date.formatted(date: .abbreviated, time: .shortened)) löschen?"
        case .match(let match): "Spiel vom \(match.date.formatted(date: .abbreviated, time: .shortened)) löschen?"
        case nil: ""
        }
    }

    private func delete(_ deletion: PendingDeletion) {
        switch deletion {
        case .match(let match):
            MatchStore.shared.delete(match.id)
        case .training(let training):
            Task {
                do {
                    try await store.delete(training.id)
                    await health.load(force: true)
                } catch {
                    deletionError = "Apple Health hat das Löschen abgelehnt (\(error.localizedDescription)). Du kannst die Einheit in der Health-App löschen oder hier ausblenden."
                }
            }
        }
    }
}

/// Workout einer anderen Quelle (Apple Watch, andere App) – nur gelesen. Fußball lässt sich per RPE bewerten (E12),
/// damit Session-RPE auch ohne PlayerPulse-Aufzeichnung die Hauptbelastung sein kann.
private struct WorkoutRow: View {
    let workout: HistoricalWorkout
    let rpe: Int?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(workout.activityName).font(.headline)
                SourceBadge(source: workout.source)
                Spacer()
                if let entry = LoadEntry.sessionRPE(workout, rpe: rpe) {
                    VStack(alignment: .trailing) {
                        Text(Format.load(entry.load)).font(.title3.bold().monospacedDigit()).foregroundStyle(.green)
                        Text("Session-RPE").font(.caption2).foregroundStyle(.secondary)
                    }
                }
            }
            Text(workout.start.formatted(.dateTime.weekday(.wide).day().month().year().hour().minute()))
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            Text([
                Format.minutes(workout.duration),
                workout.distance.map(Format.km),
                workout.energy.map { "\(Int($0)) kcal" },
            ].compactMap { $0 }.joined(separator: " · "))
            .font(.footnote.monospacedDigit())
            if workout.sport == .football {
                RatingMenu(id: workout.id, date: workout.start, type: .training, current: rpe)
                    .padding(.top, 2)
            }
        }
        .padding(.vertical, 4)
    }
}

private struct SourceBadge: View {
    let source: HistoricalWorkout.Source

    var body: some View {
        Text(source.title)
            .font(.caption2.weight(.semibold))
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(source == .playerPulse ? Color.green.opacity(0.25) : Color.gray.opacity(0.25), in: .capsule)
    }
}

private struct MatchRow: View {
    let match: MatchRecord

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 4) {
                Label(match.opponent.map { "Spiel gegen \($0)" } ?? "Spiel", systemImage: SessionType.match.symbol).font(.headline)
                Text(match.date.formatted(.dateTime.weekday(.wide).day().month().year().hour().minute()))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                Text([
                    match.teamGoals.flatMap { goals in match.goalsConceded.map { "\(goals):\($0)" + (match.result.map { " \($0.title)" } ?? "") } },
                    match.minutesPlayed.map { "\($0) min" },
                    match.role?.title,
                    match.rpe.map { "RPE \($0)" },
                ].compactMap { $0 }.joined(separator: " · "))
                .font(.footnote)
            }
            Spacer()
            if let load = match.sessionRPE?.load {
                VStack(alignment: .trailing) {
                    Text(Format.load(load)).font(.title3.bold().monospacedDigit()).foregroundStyle(.green)
                    Text("Session-RPE").font(.caption2).foregroundStyle(.secondary)
                }
            }
        }
        .padding(.vertical, 4)
    }
}

private struct TrainingRow: View {
    let training: Training
    /// Eigene Einschätzung; fehlt bei älteren oder nicht bewerteten Einheiten.
    let rpe: Int?

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Label(training.type.title, systemImage: training.type.symbol).font(.headline)
                    SourceBadge(source: .playerPulse)
                }
                Text(training.date.formatted(.dateTime.weekday(.wide).day().month().year().hour().minute()))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Text([
                    Format.minutes(training.duration),
                    Format.km(training.distance),
                    "\(Int(training.energy)) kcal",
                    "Ø \(Format.bpm(training.averageHR))",
                ].joined(separator: " · "))
                .font(.footnote.monospacedDigit())
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                RatingMenu(id: training.id, date: training.date, type: training.type, current: rpe)
                    .padding(.top, 2)
            }
            Spacer()
            // Hauptzahl Session-RPE; ohne Bewertung die HF-Belastung – immer mit ihrer Quelle beschriftet.
            let sessionRPE = LoadEntry.sessionRPE(training, rpe: rpe)
            VStack(alignment: .trailing) {
                Text(Format.load(sessionRPE?.load ?? training.load))
                    .font(.title3.bold().monospacedDigit())
                    .foregroundStyle(sessionRPE == nil ? Color.secondary : Color.green)
                Text(sessionRPE == nil ? "HF-Belastung" : "Session-RPE")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 4)
    }
}

/// Nachtragen oder Ändern der eigenen Einschätzung. Speichert als iPhone-Bewertung mit neuem Zeitstempel –
/// dadurch gewinnt sie gegen spätere Duplikate der älteren Watch-Bewertung.
private struct RatingMenu: View {
    /// Workout-UUID (PlayerPulse oder Fußball aus einer anderen App).
    let id: UUID
    let date: Date
    let type: SessionType
    let current: Int?

    private static let anchors = [1: "sehr leicht", 3: "moderat", 5: "schwer", 7: "sehr schwer", 10: "maximal"]

    var body: some View {
        HStack(spacing: 8) {
            Text(current.map { "Eigene Einschätzung \($0)/10" } ?? "Keine Einschätzung vorhanden")
                .font(.footnote)
                .foregroundStyle(current == nil ? .secondary : .primary)
            Menu(current == nil ? "Bewerten" : "Ändern") {
                ForEach(TrainingFeedback.rpeRange.reversed(), id: \.self) { value in
                    Button {
                        rate(value)
                    } label: {
                        if value == current {
                            Label(title(value), systemImage: "checkmark")
                        } else {
                            Text(title(value))
                        }
                    }
                }
            }
            .font(.footnote.bold())
        }
    }

    private func title(_ value: Int) -> String {
        Self.anchors[value].map { "\(value) – \($0)" } ?? "\(value)"
    }

    private func rate(_ value: Int) {
        // Gleichen Wert erneut gewählt: nichts ändern – sonst würde aus der zeitnahen Watch-Bewertung eine späte iPhone-Bewertung.
        guard value != current, let feedback = TrainingFeedback(workoutID: id, rpe: value, date: date, type: type, source: .phone) else { return }
        FeedbackStore.shared.save(feedback)
    }
}
