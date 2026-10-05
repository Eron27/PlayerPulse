import SwiftUI

/// Suche, Filter und Monatsgruppen der Historie (Phase 11.3) – nur über vorhandene Felder der Einheiten und eigenen
/// Angaben (E43), nichts Neues gespeichert. Rein und testbar; die Ansicht hält nur den Zustand.
nonisolated struct HistoryFilter: Equatable {
    /// Arten wie im Rest der App: Training, Spiel, Testspiel, individuell – andere Sportarten getrennt.
    enum Category: String, CaseIterable, Identifiable {
        case all, training, match, friendly, individual, otherSport

        var id: String { rawValue }

        var title: String {
            switch self {
            case .all: "Alle"
            case .training: "Training"
            case .match: "Spiel"
            case .friendly: "Testspiel"
            case .individual: "Individuell"
            case .otherSport: "Andere Sportarten"
            }
        }

        func contains(_ kind: ActivitySession.Kind) -> Bool {
            switch self {
            case .all: true
            case .training: kind == .teamTraining || kind == .warmup
            case .match: kind == .match
            case .friendly: kind == .friendly
            case .individual: kind == .individual
            case .otherSport: !kind.isFootball
            }
        }
    }

    struct Month: Identifiable {
        let start: Date
        let sessions: [ActivitySession]
        var id: Date { start }
    }

    var category = Category.all
    var tag: SessionTag?
    var query = ""

    var isActive: Bool { category != .all || tag != nil || !query.trimmingCharacters(in: .whitespaces).isEmpty }

    /// Alle Suchwörter müssen vorkommen (Groß-/Kleinschreibung und Akzente egal).
    func matches(_ session: ActivitySession, note: SessionNote?) -> Bool {
        guard category.contains(session.kind) else { return false }
        if let tag, !(note?.tags.contains(tag) ?? false) { return false }
        let terms = query.split(whereSeparator: \.isWhitespace)
        guard !terms.isEmpty else { return true }
        let text = Self.searchText(session, note: note)
        return terms.allSatisfy { text.localizedStandardContains($0) }
    }

    /// Durchsuchbar ist, was in der Historie oder im Detail sichtbar ist.
    static func searchText(_ session: ActivitySession, note: SessionNote?) -> String {
        let football = session.football
        return ([session.title, session.kind.isFootball ? session.kind.sessionType.title : nil, session.source.title,
                 football?.opponent, football?.notes, football?.position, football?.result?.title,
                 note?.note, note?.position] + (note?.tags.map(\.title) ?? []))
            .compactMap { $0 }
            .joined(separator: " ")
    }

    /// Neueste Einheit zuerst, je Kalendermonat eine Gruppe – Reihenfolge innerhalb bleibt erhalten.
    static func months(_ sessions: [ActivitySession], calendar: Calendar = .current) -> [Month] {
        var result: [Month] = []
        for session in sessions {
            let start = calendar.dateInterval(of: .month, for: session.start)?.start ?? session.start
            if let last = result.last, last.start == start {
                result[result.count - 1] = Month(start: start, sessions: last.sessions + [session])
            } else {
                result.append(Month(start: start, sessions: [session]))
            }
        }
        return result
    }
}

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
    @State private var filter = HistoryFilter()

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
        let notes = SessionNoteStore.shared.notes
        let entries = Array(all.filter { range.contains($0.start) && filter.matches($0, note: notes[$0.id]) }.reversed())
        let months = HistoryFilter.months(entries)
        let rangeActive: Bool = if case .window(.all) = range { false } else { true }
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
                        // Tab „Training“ (Phase 12.2): Belastung und Kalenderwoche fest erreichbar, unabhängig von „Heute“.
                        Section {
                            NavigationLink {
                                LoadDetailView(context: context, available: RangePicker.available(sessions: visible, health: health.history))
                            } label: {
                                Label("Belastung & Kalenderwoche", systemImage: "chart.bar.fill")
                            }
                        }
                        if filter.isActive || rangeActive {
                            Section {
                                HStack {
                                    Text("\(entries.count) \(entries.count == 1 ? "Einheit" : "Einheiten")"
                                         + ([rangeActive ? range.title : nil, filter.category == .all ? nil : filter.category.title, filter.tag?.title]
                                            .compactMap { $0 }.map { " · \($0)" }.joined()))
                                        .font(.subheadline)
                                    Spacer()
                                    Button("Zurücksetzen") {
                                        filter = HistoryFilter()
                                        range = .window(.all)
                                    }
                                    .font(.subheadline)
                                }
                            }
                        }
                        if entries.isEmpty {
                            Section {
                                EmptyHint(icon: "magnifyingglass", title: "Keine passende Einheit",
                                          message: "Keine Einheit passt zu Zeitraum, Filter oder Suche – Filter zurücksetzen oder anders suchen.")
                            }
                        }
                        ForEach(months) { month in
                            Section {
                                ForEach(month.sessions) { session in
                                    NavigationLink(value: session.id) { SessionRow(session: session, note: notes[session.id]) }
                                        .opacity(hidden.contains(session.id) ? 0.5 : 1)
                                        .swipeActions { actions(session, isHidden: hidden.contains(session.id)) }
                                        .swipeActions(edge: .leading) {
                                            if session.kind.isFootball {
                                                Button("Bewerten", systemImage: "hand.raised") { rating = session }
                                                    .tint(MetricKind.wellness.color) // Bewerten = RPE
                                            }
                                        }
                                }
                            } header: {
                                Text("\(month.start.formatted(.dateTime.month(.wide).year())) · \(month.sessions.count) \(month.sessions.count == 1 ? "Einheit" : "Einheiten")")
                            } footer: {
                                if month.id == months.last?.id {
                                    Text("Nach links wischen: ausblenden oder löschen (nur eigene Einheiten; andere bleiben in Apple Health). Nach rechts: bewerten.")
                                }
                            }
                        }
                    }
                    .searchable(text: $filter.query, prompt: "Gegner, Notiz, Position, Schwerpunkt …")
                }
            }
            .navigationTitle("Training")
            .navigationDestination(for: UUID.self) { id in
                if let session = all.first(where: { $0.id == id }) {
                    SessionDetailView(session: session, best: context.best, maxHR: context.maxHR, others: visible)
                }
            }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Menu {
                        Picker("Art", selection: $filter.category) {
                            ForEach(HistoryFilter.Category.allCases) { Text($0.title).tag($0) }
                        }
                        Picker("Schwerpunkt", selection: $filter.tag) {
                            Text("Alle Schwerpunkte").tag(SessionTag?.none)
                            ForEach(SessionTag.allCases, id: \.self) { Text($0.title).tag(SessionTag?.some($0)) }
                        }
                        Divider()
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
                        Label("Filter", systemImage: filter.isActive || rangeActive ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle")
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
                .tint(StatusLevel.info.color) // weiße Schrift: Lime wäre hier unlesbar
        } else {
            if session.source.canDelete {
                Button("Löschen", role: .destructive) { pending = .session(session) }
            }
            Button("Ausblenden") { HiddenWorkouts.shared.hide(session.id) }
                .tint(StatusLevel.neutral.color)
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
/// Spieldaten und Schwerpunkte nur, wenn eingetragen – nichts ergänzt (Phase 11.3).
private struct SessionRow: View {
    let session: ActivitySession
    let note: SessionNote?
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        // Große Schrift: Belastung unter den Text statt daneben – nichts abgeschnitten.
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6)) : AnyLayout(HStackLayout())
        layout {
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Label(session.title, systemImage: session.kind.sessionType.symbol).font(.headline)
                    SourceBadge(source: session.source)
                }
                Text(session.start.formatted(.dateTime.weekday(.wide).day().month().year().hour().minute()))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                Text([
                    session.duration.map(Format.minutes),
                    session.distance.map(Format.km),
                    session.energy.map { "\(Int($0)) kcal" },
                    session.heartRate?.average.map { "Ø \(Format.bpm($0))" },
                ].compactMap { $0 }.joined(separator: " · "))
                .font(.footnote.monospacedDigit())
                if let football = session.football {
                    let match = [football.opponent.map { "gegen \($0)" },
                                 football.teamGoals.flatMap { goals in football.goalsConceded.map { "\(goals):\($0)" } },
                                 football.result?.title].compactMap { $0 }
                    if !match.isEmpty { Text(match.joined(separator: " · ")).font(.footnote) }
                    let personal = [football.minutesPlayed.map { "\($0) min" + (football.role.map { " · \($0.title)" } ?? "") },
                                    football.goals.map { "\($0) \($0 == 1 ? "Tor" : "Tore")" },
                                    football.assists.map { "\($0) \($0 == 1 ? "Vorlage" : "Vorlagen")" }].compactMap { $0 }
                    if !personal.isEmpty { Text(personal.joined(separator: " · ")).font(.footnote).foregroundStyle(.secondary) }
                }
                if let tags = note?.tags, !tags.isEmpty {
                    Label(tags.map(\.title).joined(separator: ", "), systemImage: "tag")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                if session.kind.isFootball {
                    Text(session.rating.map { "Eigene Einschätzung \($0.rpe)/10" } ?? "Noch nicht bewertet")
                        .font(.footnote)
                        .foregroundStyle(session.rating == nil ? .secondary : .primary)
                }
            }
            Spacer(minLength: 0)
            // Hauptzahl Session-RPE; ohne Bewertung bei PlayerPulse-Einheiten die HF-Belastung.
            let sessionRPE = session.load(.sessionRPE)
            if sessionRPE != nil || session.source == .playerPulse {
                VStack(alignment: typeSize.isAccessibilitySize ? .leading : .trailing) {
                    Text(Format.load(sessionRPE?.load ?? session.heartRate?.load))
                        .font(.title3.bold().monospacedDigit())
                        .foregroundStyle(sessionRPE == nil ? Palette.textSecondary : MetricKind.load.color)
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
            .background(source == .playerPulse ? Palette.brand.opacity(0.25) : StatusLevel.neutral.color.opacity(0.25), in: .capsule)
    }
}
