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
            case .all: String(localized: "Alle")
            case .training: String(localized: "Training")
            case .match: String(localized: "Spiel")
            case .friendly: String(localized: "Testspiel")
            case .individual: String(localized: "Individuell")
            case .otherSport: String(localized: "Andere Sportarten")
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

        /// Summe der Dauer – nur wenn JEDE Einheit eine Dauer hat (z. B. Spiele ohne Uhr haben keine), sonst nil statt
        /// einer zu kleinen Summe.
        var totalDuration: TimeInterval? {
            let durations = sessions.compactMap(\.duration)
            return durations.count == sessions.count && !durations.isEmpty ? durations.reduce(0, +) : nil
        }

        /// „8:42 h“
        static func format(_ duration: TimeInterval) -> String {
            let minutes = Int((duration / 60).rounded())
            return "\(minutes / 60):" + String(format: "%02d", minutes % 60) + " h"
        }
    }

    /// Direkt sichtbare Arten (Phase 12.4) – „Andere Sportarten“ bleibt im Filtermenü.
    static let quickCategories: [Category] = [.all, .training, .match, .friendly, .individual]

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
        let context = SessionContext(sessions: visible, best: SprintStore.shared.best(sessions: visible),
                                     maxHR: AthleteReferences(profile: ProfileStore.shared.profile, health: health.history, hidden: hidden).maxHR)
        NavigationStack {
            DataContainer(store: store, health: health) {
                if all.isEmpty {
                    CenteredEmptyState {
                        EmptyHint(.noData, title: String(localized: "Noch keine Einheiten"),
                                  message: String(localized: "Workouts aus Apple Health erscheinen hier automatisch – Fußball, Läufe und andere Sportarten. Spiele ohne Uhr trägst du selbst ein."),
                                  action: (String(localized: "Spiel ohne Uhr eintragen"), { addingMatch = true }))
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
                        // Sichtbare Art-Filter (Phase 12.4) – dieselbe Logik `HistoryFilter`; Schwerpunkt, Zeitraum und
                        // andere Sportarten weiter im Filtermenü oben links. Kombinierbar mit Suche und Menü.
                        Section {
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: Spacing.xs) {
                                    ForEach(HistoryFilter.quickCategories) { category in
                                        FilterChip(title: category.title, isSelected: filter.category == category) {
                                            withAnimation(.snappy) { filter.category = category }
                                        }
                                    }
                                }
                                .padding(.horizontal, Spacing.m)
                            }
                            .listRowInsets(EdgeInsets())
                            .listRowBackground(Color.clear)
                            if filter.isActive || rangeActive {
                                HStack {
                                    Text("\(entries.count) \(entries.count == 1 ? String(localized: "Einheit") : String(localized: "Einheiten"))"
                                         + ([rangeActive ? range.title : nil, filter.category == .all ? nil : filter.category.title, filter.tag?.title]
                                            .compactMap { $0 }.map { " · \($0)" }.joined()))
                                        .font(.ppSecondary)
                                    Spacer(minLength: Spacing.xs)
                                    Button("Filter zurücksetzen") {
                                        filter = HistoryFilter()
                                        range = .window(.all)
                                    }
                                    .font(.ppSecondary)
                                    .frame(minHeight: TouchTarget.minimum)
                                }
                            }
                        }
                        if entries.isEmpty {
                            Section {
                                EmptyHint(icon: "magnifyingglass", title: String(localized: "Keine passende Einheit"),
                                          message: String(localized: "Keine Einheit passt zu Zeitraum, Filter oder Suche – Filter zurücksetzen oder anders suchen."))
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
                                // Monat groß, darunter Anzahl und – nur wenn jede Einheit eine Dauer hat – die Summe.
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(month.start.formatted(.dateTime.month(.wide).year())).font(.ppTitle).foregroundStyle(Palette.textPrimary)
                                    Text(["\(month.sessions.count) \(month.sessions.count == 1 ? String(localized: "Einheit") : String(localized: "Einheiten"))",
                                          month.totalDuration.map(HistoryFilter.Month.format)].compactMap { $0 }.joined(separator: " · "))
                                        .font(.ppFootnote.monospacedDigit())
                                }
                                .textCase(nil)
                                .accessibilityElement(children: .combine)
                                .accessibilityAddTraits(.isHeader)
                            }
                        }
                    }
                    .searchable(text: $filter.query, prompt: String(localized: "Gegner, Notiz, Position, Schwerpunkt …"))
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
                            Button(showHidden ? String(localized: "Ausgeblendete verbergen") : String(localized: "Ausgeblendete zeigen (\(hidden.count))"),
                                   systemImage: showHidden ? "eye.slash" : "eye") { showHidden.toggle() }
                        }
                    } label: {
                        Label("Filter", systemImage: filter.isActive || rangeActive ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle")
                    }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button { addingMatch = true } label: { Label("Spiel ohne Uhr", systemImage: "plus") }
                }
                // Phase 12.6: Die Liste zeigt je Einheit EINE Belastungsgröße (S-RPE, sonst HF, sonst Minuten) – erklärt hier.
                ToolbarItem(placement: .primaryAction) { InfoButton(explanation: Explanations.load(nil)) }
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
        case .session(let session): String(localized: "\(session.title) vom \(session.start.formatted(date: .abbreviated, time: .shortened)) löschen?")
        case .match(let match): String(localized: "Spiel vom \(match.date.formatted(date: .abbreviated, time: .shortened)) löschen?")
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
                    deletionError = String(localized: "Apple Health hat das Löschen abgelehnt. Du kannst die Einheit in der Health-App löschen oder hier ausblenden.")
                }
            }
        }
    }
}

/// Eine Aufzeichnung (Phase 12.4) in Prioritätsreihenfolge: Art · Datum · Gegner/Ergebnis · Dauer und Distanz ·
/// Belastung (rechts) · Einsatz/Tore · Schwerpunkte. Nur Vorhandenes, kein Platz für leere Werte; Kalorien und HF stehen
/// im Detail. Fußball lässt sich per RPE bewerten (E12). Bei großer Schrift alles untereinander.
private struct SessionRow: View {
    let session: ActivitySession
    let note: SessionNote?
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: Spacing.xs)) : AnyLayout(HStackLayout(alignment: .top))
        layout {
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                // Titel und Quelle nebeneinander, sonst untereinander – nie ein Titel mitten im Wort getrennt.
                let titleLayout = typeSize.isAccessibilitySize
                    ? AnyLayout(VStackLayout(alignment: .leading, spacing: Spacing.xxs))
                    : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: Spacing.xs))
                titleLayout {
                    Label(session.title, systemImage: session.kind.sessionType.symbol)
                        .font(.ppTitle)
                        .fixedSize(horizontal: false, vertical: true)
                    if session.source != .playerPulse { SourceBadge(source: session.source) }
                }
                Text(session.start.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated).hour().minute()))
                    .font(.ppFootnote)
                    .foregroundStyle(Palette.textSecondary)
                if let football = session.football {
                    let match = [football.opponent.map { "gegen \($0)" },
                                 football.teamGoals.flatMap { goals in football.goalsConceded.map { "\(goals):\($0)" } },
                                 football.result?.title].compactMap { $0 }
                    if !match.isEmpty { Text(match.joined(separator: " · ")).font(.ppSecondary.weight(.semibold)) }
                }
                let metrics = [session.duration.map(Format.minutes), session.distance.map(Format.km)].compactMap { $0 }
                if !metrics.isEmpty {
                    Text(metrics.joined(separator: " · ")).font(.ppSecondary.monospacedDigit())
                }
                if let football = session.football {
                    let personal = [football.minutesPlayed.map { "\($0) min" + (football.role.map { " · \($0.title)" } ?? "") },
                                    football.goals.flatMap { $0 > 0 ? "\($0) \($0 == 1 ? String(localized: "Tor") : String(localized: "Tore"))" : nil },
                                    football.assists.flatMap { $0 > 0 ? "\($0) \($0 == 1 ? String(localized: "Vorlage") : String(localized: "Vorlagen"))" : nil }].compactMap { $0 }
                    if !personal.isEmpty { Text(personal.joined(separator: " · ")).font(.ppFootnote).foregroundStyle(Palette.textSecondary) }
                }
                let extras = [note?.position, note?.tags.isEmpty == false ? note?.tags.map(\.title).joined(separator: ", ") : nil].compactMap { $0 }
                if !extras.isEmpty {
                    Label(extras.joined(separator: " · "), systemImage: "tag").font(.ppFootnote).foregroundStyle(Palette.textSecondary)
                }
            }
            Spacer(minLength: 0)
            loadColumn
        }
        .padding(.vertical, Spacing.xxs)
    }

    /// Hauptzahl Session-RPE; ohne Bewertung bei PlayerPulse-Einheiten die HF-Belastung – je mit Namen, nie gemischt.
    /// Unbewertete Fußballeinheit: kurzer Hinweis statt Zahl.
    @ViewBuilder
    private var loadColumn: some View {
        let sessionRPE = session.load(.sessionRPE)
        VStack(alignment: typeSize.isAccessibilitySize ? .leading : .trailing, spacing: 2) {
            if sessionRPE != nil || (session.source == .playerPulse && session.heartRate?.load != nil) {
                Text(Format.load(sessionRPE?.load ?? session.heartRate?.load))
                    .font(.ppMetric)
                    .foregroundStyle(sessionRPE == nil ? Palette.textSecondary : MetricKind.load.color)
                Text(sessionRPE == nil ? "HF-Belastung" : "Session-RPE")
                    .font(.caption2)
                    .foregroundStyle(Palette.textSecondary)
            }
            if session.kind.isFootball && session.rating == nil {
                Text("nicht bewertet").font(.caption2).foregroundStyle(Palette.textSecondary)
            }
        }
    }
}

private struct SourceBadge: View {
    let source: ActivitySession.Source

    var body: some View {
        // Gemeinsamer Chip (Phase 12.9) statt eigener Variante.
        StatusChip(title: source.title, symbol: "arrow.down.app")
    }
}
