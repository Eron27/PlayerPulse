import SwiftUI

struct HistoryView: View {
    let store: TrainingStore
    let health: HealthHistoryStore
    @State private var editing: MatchRecord?
    @State private var addingMatch = false
    @State private var showHidden = false
    @State private var pending: PendingDeletion?
    @State private var deletionError: String?
    @State private var detail: UUID?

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
        // Aufzeichnungen aller Quellen, verknüpft wie in der Übersicht (E29), neueste zuerst. Spiele ohne Uhr stehen darunter
        // in ihrer eigenen, bearbeitbaren Liste.
        let entries = ActivitySession.merge(trainings: store.trainings, workouts: health.history.workouts, matches: matches,
                                            ratings: FeedbackStore.shared.feedback, hidden: showHidden ? [] : hidden,
                                            timelines: MatchTimelineStore.shared.timelines)
            .filter { $0.source != .manual }
            .reversed()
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
                            ForEach(entries) { session in
                                // Tipp öffnet die Details; das Bewertungsmenü in der Zeile bleibt eigenständig bedienbar.
                                SessionRow(session: session)
                                    .contentShape(.rect)
                                    .onTapGesture { detail = session.id }
                                    .opacity(hidden.contains(session.id) ? 0.5 : 1)
                                    .swipeActions { actions(session, isHidden: hidden.contains(session.id)) }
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
            .navigationDestination(item: $detail) { id in
                if let session = entries.first(where: { $0.id == id }) {
                    SessionDetailView(session: session, best: SprintStore.shared.best(sessions: entries.filter { !hidden.contains($0.id) })?.speed,
                                      maxHR: AthleteReferences(profile: ProfileStore.shared.profile, health: health.history, hidden: hidden).maxHR,
                                      others: entries.filter { !hidden.contains($0.id) })
                }
            }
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
        if isHidden {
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
                    deletionError = "Apple Health hat das Löschen abgelehnt (\(error.localizedDescription)). Du kannst die Einheit in der Health-App löschen oder hier ausblenden."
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
                if let timeline = session.timeline, session.timelineAvailable {
                    // Nur Anzeige der erfassten Zeitpunkte – keine Analyse (E30).
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Timeline").font(.caption.weight(.semibold))
                        ForEach(Array(timeline.displayEntries.enumerated()), id: \.offset) { Text($0.element) }
                    }
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                }
                if session.kind.isFootball {
                    RatingMenu(id: session.id, date: session.start, type: session.kind.sessionType, current: session.rating?.rpe)
                        .padding(.top, 2)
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
            Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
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
            if let load = ActivitySession(match: match).load(.sessionRPE)?.load {
                VStack(alignment: .trailing) {
                    Text(Format.load(load)).font(.title3.bold().monospacedDigit()).foregroundStyle(.green)
                    Text("Session-RPE").font(.caption2).foregroundStyle(.secondary)
                }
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
