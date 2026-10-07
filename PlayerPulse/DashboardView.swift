import Charts
import SwiftUI

/// Gemeinsame Daten der Tabs Heute und Leistung (Phase 12.2) – einmal aus Stores und Apple Health gebaut, genau wie bisher
/// die Übersicht. Alle Einheiten genau einmal (E29); Ausgeblendete zählen nirgends, alles funktioniert ohne
/// PlayerPulse-Einheit (E27).
struct AppData {
    let sessions: [ActivitySession]
    let ratings: [UUID: TrainingFeedback]
    let profile: PlayerProfile?
    let sprintBest: SprintStore.Best?
    let references: AthleteReferences
    let context: SessionContext
    let available: ClosedRange<Date>
    let performanceInputs: PerformanceInputs
    let history: HealthHistory
    /// Tagesform heute – dieselbe Rechnung wie bisher, aber einmal je Datenstand statt bei jedem Zugriff (Phase 12.9).
    let readiness: Readiness
    /// 7-Tage-Trend dazu – einmal je Datenstand statt bei jedem Zeichnen der Karte (Phase 12.11, E58).
    let readinessTrend: Readiness.Trend?

    init(store: TrainingStore, health: HealthHistoryStore) {
        let ratings = FeedbackStore.shared.feedback
        let sessions = ActivitySession.merge(trainings: store.trainings, workouts: health.history.workouts,
                                             matches: Array(MatchStore.shared.matches.values), ratings: ratings,
                                             hidden: HiddenWorkouts.shared.hidden, timelines: MatchTimelineStore.shared.timelines,
                                             notes: SessionNoteStore.shared.notes)
        let profile = ProfileStore.shared.profile
        let sprintBest = SprintStore.shared.best(sessions: sessions)
        let references = AthleteReferences(profile: profile, health: health.history, hidden: HiddenWorkouts.shared.hidden)
        self.sessions = sessions
        self.ratings = ratings
        self.profile = profile
        self.sprintBest = sprintBest
        self.references = references
        self.context = SessionContext(sessions: sessions, best: sprintBest, maxHR: references.maxHR)
        self.available = RangePicker.available(sessions: sessions, health: health.history)
        self.performanceInputs = PerformanceInputs.make(sessions: sessions, vo2max: health.history.vo2max,
                                                        restingHR: health.history.restingHR, sprints: SprintStore.shared,
                                                        tests: Array(PerformanceTestStore.shared.tests.values))
        self.history = health.history
        let recovery = health.history.recent().recovery
        let wellness = Array(WellnessStore.shared.entries.values)
        let readiness = Readiness(sessions: sessions, health: recovery, wellness: wellness, profile: profile)
        self.readiness = readiness
        // Trend: dieselbe Rechnung für die letzten 7 Tage, jeweils nur mit den Daten bis zu diesem Tag – Ergebnis unverändert.
        self.readinessTrend = Readiness.trend([readiness.score] + (1..<7).map { offset in
            Readiness(sessions: sessions, health: recovery, wellness: wellness, profile: profile,
                      now: Calendar.current.date(byAdding: .day, value: -offset, to: .now) ?? .now).score
        })
    }

    /// Letzte Einheit bis jetzt – ein eingetragenes, noch nicht angepfiffenes Spiel ist keine „letzte“ Einheit.
    var lastSession: ActivitySession? { sessions.last { $0.start <= .now } }

    var wellness: [WellnessEntry] { Array(WellnessStore.shared.entries.values) }
}

/// Heute (Phase 12.2, E51): Hero „Heute“ (Tagesform, wichtigste Hinweise, offene Aktion) – darunter die Abschnitte
/// Diese Woche · Leistung · Zuletzt · Trends in eigener Reihenfolge. Jeder Inhalt der früheren Übersicht steckt in genau
/// einem Abschnitt; Details wie bisher über Antippen.
struct DashboardView: View {
    let store: TrainingStore
    let health: HealthHistoryStore
    @State private var customizing = false
    @State private var performance: PerformanceReport?

    var body: some View {
        NavigationStack {
            DataContainer(store: store, health: health) {
                ScrollView {
                    let data = AppData(store: store, health: health)
                    VStack(alignment: .leading, spacing: Spacing.m) {
                        if health.loadFailed {
                            Card(title: String(localized: "Apple Health"), icon: "exclamationmark.triangle.fill", tint: StatusLevel.attention.color) {
                                EmptyHint(.sourceUnavailable, title: String(localized: "Daten gerade nicht vollständig"), message: UserMessage.healthLocked)
                            }
                        }
                        TodayHero(data: data, healthLoaded: health.isLoaded, performance: performance)
                        ForEach(DashboardLayoutStore.shared.layout.visibleSections, id: \.self) { section in
                            VStack(alignment: .leading, spacing: Spacing.s) {
                                SectionHeader(title: section.title)
                                switch section {
                                case .week: WeekSection(data: data)
                                case .performance: PerformanceSection(data: data, report: performance)
                                case .recent: RecentSection(data: data)
                                case .trends: TrendsSection(data: data, healthLoaded: health.isLoaded)
                                case .today: EmptyView()
                                }
                            }
                        }
                    }
                    .padding(Spacing.m)
                    // Jede Änderung der Fußball-Einheiten (neu, ausgeblendet, späte Timeline) → Sprintbasis nachrechnen.
                    .task(id: data.sessions.filter { $0.kind.isFootball && $0.workoutID != nil }) {
                        await SprintStore.shared.update(sessions: data.sessions)
                    }
                    // Dieselbe HFmax auf der Watch (Zonen live, HF-Belastung) – E35.
                    .task(id: data.references.maxHR) { WatchSync.maxHR = data.references.maxHR }
                    .task(id: data.sprintBest?.sprintBase) { WatchSync.sprintBest = data.sprintBest?.sprintBase }
                    // Submax-Läufe der Watch übernehmen (E40) – neu angekommene Test-Workouts oder beim Start erneut prüfen.
                    .task(id: store.trainings.filter { $0.session.test != nil }.map(\.id)) {
                        await PerformanceTestStore.shared.importWatchTests(store.trainings)
                    }
                    // Ein Index für Hero (Insights) und Leistung – abseits des Main Threads.
                    // Entprellt (Phase 12.9): Füllt sich der Sprint-Cache, ändern sich die Eingaben schnell hintereinander –
                    // gerechnet wird nur der letzte Stand, nicht jeder Zwischenstand (Ergebnis unverändert).
                    .task(id: data.performanceInputs) {
                        try? await Task.sleep(for: .milliseconds(300))
                        guard !Task.isCancelled else { return }
                        let report = await PerformanceIntelligence.compute(data.performanceInputs)
                        if !Task.isCancelled { performance = report }
                    }
                }
                // Gruppenhintergrund (Phase 12.1): Karten heben sich auch im hellen Modus ab.
                .background(Palette.background)
            }
            .navigationTitle("Heute")
            .toolbar {
                // Phase 12.6: ⓘ zur Hauptinformation (Tagesform); Einzelwerte haben ihr ⓘ im jeweiligen Detail.
                ToolbarItem(placement: .topBarLeading) { InfoButton(explanation: Explanations.readiness(nil)) }
                ToolbarItem(placement: .primaryAction) {
                    Button("Heute anpassen", systemImage: "slider.horizontal.3") { customizing = true }
                }
            }
            .sheet(isPresented: $customizing) {
                NavigationStack {
                    DashboardSettingsView()
                        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Fertig") { customizing = false } } }
                }
            }
        }
    }
}

// MARK: - Hero „Heute“

/// Tagesform als Hauptinformation (Status groß, Zahl klein – keine Scheingenauigkeit), der wichtigste Hinweis plus
/// höchstens zwei weitere und eine Schnellaktion nur, wenn wirklich etwas offen ist. Rechnungen wie bisher.
private struct TodayHero: View {
    let data: AppData
    let healthLoaded: Bool
    let performance: PerformanceReport?
    @State private var editingWellness = false
    @State private var rating: ActivitySession?

    var body: some View {
        let today = data.readiness
        let todayKey = WellnessEntry.dayKey(.now, calendar: Calendar(identifier: .iso8601))
        let wellnessMissing = !data.wellness.contains { $0.day == todayKey }
        // Offene Bewertung: die letzte Einheit ist Fußball und noch ohne eigene Einschätzung.
        let unrated = data.lastSession.flatMap { $0.kind.isFootball && $0.rating == nil ? $0 : nil }
        Card(title: String(localized: "Heute"), icon: DashboardSection.today.symbol, style: .hero, tint: Palette.brand,
             context: Date.now.formatted(.dateTime.weekday(.wide).day().month(.wide))) {
            NavigationLink {
                ReadinessDetailView(context: data.context, available: data.available, history: data.history,
                                    wellness: data.wellness, profile: data.profile)
            } label: {
                ReadinessSummary(data: data, today: today, healthLoaded: healthLoaded)
            }
            .buttonStyle(.plain)
            .accessibilityHint("Öffnet die Tagesform")
            if healthLoaded {
                let report = InsightEngine.report(.make(sessions: data.sessions, health: data.history,
                                                        performanceInputs: data.performanceInputs, performance: performance))
                Divider()
                NavigationLink {
                    InsightsView(report: report, context: data.context, available: data.available, health: data.history, performance: performance)
                } label: {
                    InsightSummary(report: report)
                }
                .buttonStyle(.plain)
                .accessibilityHint("Öffnet alle Hinweise")
            }
            if wellnessMissing || unrated != nil {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: Spacing.xs) { actions(wellnessMissing: wellnessMissing, unrated: unrated) }
                    VStack(alignment: .leading, spacing: Spacing.xs) { actions(wellnessMissing: wellnessMissing, unrated: unrated) }
                }
            }
        }
        .sheet(isPresented: $editingWellness) { WellnessSheet(day: todayKey, existing: nil) }
        .sheet(item: $rating) { SessionEditForm(session: $0) }
    }

    @ViewBuilder
    private func actions(wellnessMissing: Bool, unrated: ActivitySession?) -> some View {
        if wellnessMissing {
            Button { editingWellness = true } label: {
                Label("Wellness eintragen", systemImage: "face.smiling").frame(minHeight: TouchTarget.minimum)
            }
            .buttonStyle(.borderedProminent)
            .tint(Palette.brand)
            .foregroundStyle(Palette.onBrand)
        }
        if let unrated {
            Button { rating = unrated } label: {
                Label("Letzte Einheit bewerten", systemImage: "hand.raised.fill").frame(minHeight: TouchTarget.minimum)
            }
            .buttonStyle(.bordered)
            .tint(Palette.brand)
        }
    }
}

/// Status zuerst, Zahl und Trend klein darunter.
private struct ReadinessSummary: View {
    let data: AppData
    let today: Readiness
    /// Phase 12.9: Solange Apple Health lädt, „lädt“ statt „zu wenig Daten“ (EmptyReason-Regel).
    var healthLoaded = true

    var body: some View {
        let trend = data.readinessTrend
        VStack(alignment: .leading, spacing: Spacing.xs) {
            if let score = today.score, let status = today.status {
                HStack(alignment: .firstTextBaseline, spacing: Spacing.xs) {
                    Image(systemName: status.symbol).foregroundStyle(status.level.color).accessibilityHidden(true)
                    Text(status.title).font(.ppMetric)
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Palette.textSecondary)
                        .accessibilityHidden(true)
                }
                // Kurz (Phase 12.11): Zahl und Trend – Faktoren-Abdeckung steht im Detail.
                Text("\(score) / 100 · Trend: \(trend?.title ?? "–")")
                    .font(.ppFootnote.monospacedDigit())
                    .foregroundStyle(Palette.textSecondary)
                Text(today.headline).font(.ppSecondary)
            } else if !healthLoaded {
                LoadingState(text: String(localized: "Lade Apple-Health-Daten …"))
            } else {
                EmptyHint(.notEnoughPersonalData, title: String(localized: "Noch zu wenig Daten für die Tagesform"),
                          message: String(localized: "Es fehlen: \(today.missing.map(\.title).joined(separator: ", "))."))
            }
        }
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
    }
}

/// Wichtigster Hinweis mit Messwert und Vorschlag, dazu höchstens zwei weitere kompakt – sonst ehrlich „nichts Auffälliges“.
private struct InsightSummary: View {
    let report: InsightReport

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            if let main = report.main {
                HStack(spacing: Spacing.xs) {
                    Label(main.domain.title, systemImage: main.domain.symbol).font(.ppFootnote.weight(.semibold))
                        .foregroundStyle(Palette.textSecondary)
                    if main.quality == .limited {
                        StatusChip(title: main.quality.title, symbol: "exclamationmark.circle")
                    }
                }
                Text(main.title).font(.ppTitle)
                // Messwert und Vorschlag sichtbar getrennt – je mit eigenem Symbol, nicht nur über die Farbe.
                Label(main.deviation, systemImage: "ruler").font(.ppSecondary.monospacedDigit())
                if let suggestion = main.suggestion {
                    Label(suggestion, systemImage: "arrow.turn.down.right").font(.ppSecondary).foregroundStyle(Palette.textSecondary)
                }
                ForEach(report.secondary) { insight in
                    Label(insight.title, systemImage: insight.domain.symbol).font(.ppSecondary)
                }
            } else if report.buildingUp {
                EmptyHint(.buildingUp, title: String(localized: "Hinweise im Aufbau"),
                          message: String(localized: "Erste Hinweise nach etwa 1–2 Wochen mit Uhr – PlayerPulse vergleicht nur mit deinem eigenen Verlauf."))
            } else {
                EmptyHint(icon: "checkmark.circle", title: String(localized: "Nichts Auffälliges"),
                          message: String(localized: "Wo genug Daten da sind, liegen deine Werte im Bereich deines eigenen Verlaufs."))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Diese Woche

/// Wochenbelastung (EINE Messgröße, E28) mit 4 Wochen, Kalenderwoche und eigener Einschätzung zusammen – Detail Belastung.
private struct WeekSection: View {
    let data: AppData

    private static let weekLabels = ["−3", "−2", "−1", String(localized: "7 T")]

    var body: some View {
        let load = FootballLoad(sessions: data.sessions)
        let week = WeekSummary(sessions: data.sessions)
        let summary = FeedbackSummary(data.sessions.compactMap { data.ratings[$0.id] })
        let start = Calendar.current.date(byAdding: .day, value: -FeedbackSummary.days, to: .now) ?? .distantPast
        let unrated = data.sessions.filter { $0.kind.isFootball && $0.start >= start && $0.start <= .now && $0.rating == nil }.count
        Card(title: String(localized: "Wochenbelastung"), icon: "chart.bar.fill", showsChevron: true, tint: MetricKind.load.color) {
            if let analysis = load.shown {
                MetricHeader(value: Format.load(analysis.acute), title: analysis.metric.title, subtitle: String(localized: "letzte 7 Tage"))
                ChipRow {
                    LoadStatusChip(status: analysis.status)
                    if analysis.isProvisional { StatusChip(title: String(localized: "vorläufig"), symbol: "hourglass") }
                }
                Chart(Array(analysis.weeklyLoads.enumerated()), id: \.offset) { index, value in
                    BarMark(x: .value(String(localized: "Woche"), Self.weekLabels[index]), y: .value(analysis.metric.title, value))
                        .foregroundStyle(ChartTone.bar(.load, current: index == 3))
                        .cornerRadius(4)
                }
                .chartContainer(.compact, label: String(localized: "Belastung der letzten 4 Wochen"))
            } else {
                EmptyHint(.noData, title: String(localized: "Noch keine Belastung erfasst"),
                          message: String(localized: "Bewerte nach jeder Einheit, wie anstrengend sie war – daraus entsteht die Session-RPE."))
            }
            Divider()
            Text("Kalenderwoche (Mo–So) · alle Workouts").font(.ppFootnote).foregroundStyle(Palette.textSecondary)
            StatRow {
                Stat(label: String(localized: "Einheiten"), value: "\(week.sessions)")
                Stat(label: String(localized: "Zeit"), value: Format.minutes(week.duration))
                Stat(label: String(localized: "Distanz"), value: Format.km(week.distance))
            }
            Label([summary.average.map { String(localized: "Ø RPE \($0.formatted(.number.precision(.fractionLength(1)))) · \(summary.recent.count) bewertet in \(FeedbackSummary.days) Tagen") },
                   unrated > 0 ? String(localized: "\(unrated) ohne Bewertung") : nil].compactMap { $0 }.joined(separator: " · ")
                      .nonEmpty ?? String(localized: "Noch keine eigene Einschätzung in \(FeedbackSummary.days) Tagen"),
                  systemImage: "hand.raised.fill")
                .font(.ppFootnote)
                .foregroundStyle(Palette.textSecondary)
        }
        .cardLink { LoadDetailView(context: data.context, available: data.available) }
    }
}

private extension String {
    var nonEmpty: String? { isEmpty ? nil : self }
}

// MARK: - Leistung

/// Einstieg: Index mit Trend und Datenbasis, dazu Bestgeschwindigkeit und letzter Test als Kacheln – Details im Tab Leistung.
private struct PerformanceSection: View {
    let data: AppData
    let report: PerformanceReport?

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            PerformanceIndexCard(report: report, age: data.references.age, sessions: data.sessions)
            StatRow {
                SprintTile(best: data.sprintBest, context: data.context, available: data.available)
                LatestTestTile(sessions: data.sessions)
            }
            .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// Athletic Performance Index (E39) kompakt – führt ins bestehende Performance-Detail.
struct PerformanceIndexCard: View {
    let report: PerformanceReport?
    let age: Int?
    let sessions: [ActivitySession]

    var body: some View {
        if let report {
            // Derselbe Hero wie im Tab „Leistung“ (Phase 12.9) – eine Darstellung statt zwei leicht verschiedener.
            Card(title: String(localized: "Performance Index"), icon: "figure.run", showsChevron: true, tint: MetricKind.performance.color, context: String(localized: "langfristig")) {
                PerformanceHero(report: report)
            }
            .cardLink { PerformanceDetailView(report: report, age: age, sessions: sessions) }
        } else {
            Card(title: String(localized: "Performance Index"), icon: "figure.run", tint: MetricKind.performance.color) { LoadingState(text: String(localized: "Berechne Performance Index …")) }
        }
    }
}

/// Persönliche Bestgeschwindigkeit (E33) – führt ins Sprint-Detail.
struct SprintTile: View {
    let best: SprintStore.Best?
    let context: SessionContext
    let available: ClosedRange<Date>

    var body: some View {
        Card(title: String(localized: "Sprints"), icon: "bolt.fill", showsChevron: true, style: .tile, tint: MetricKind.speed.color) {
            if let best {
                MetricHeader(value: Format.kmh(best.speed), unit: "km/h", subtitle: String(localized: "Bestgeschwindigkeit"))
                if best.isProvisional {
                    StatusChip(title: String(localized: "vorläufig · \(best.sessions) mit GPS"), symbol: "hourglass")
                }
            } else {
                Text("Noch keine GPS-Geschwindigkeit").font(.ppSecondary).foregroundStyle(Palette.textSecondary)
            }
        }
        .cardLink { SprintDetailView(context: context, available: available) }
    }
}

/// Jüngster gültiger Leistungstest (E40) über alle Testarten – führt in die Leistungstests.
struct LatestTestTile: View {
    let sessions: [ActivitySession]

    var body: some View {
        let latest = TestSeries.make(Array(PerformanceTestStore.shared.tests.values))
            .compactMap(\.latest)
            .filter { $0.result != nil }
            .max { $0.date < $1.date }
        // Kurzer Titel: „Leistungstests“ trennte in der halben Breite mitten im Wort.
        Card(title: String(localized: "Tests"), icon: "stopwatch", showsChevron: true, style: .tile) {
            if let latest, let result = latest.result {
                MetricHeader(value: latest.type.format(result), subtitle: "\(latest.type.title) · \(latest.date.formatted(.relative(presentation: .named)))")
            } else {
                Text("Noch kein Test").font(.ppSecondary).foregroundStyle(Palette.textSecondary)
            }
        }
        .cardLink { PerformanceTestsView(sessions: sessions) }
    }
}

// MARK: - Zuletzt

/// Letzte Einheit aller Quellen: Art, Datum, Dauer, Distanz, HF, Belastung und Bewertung – alles Weitere im Session-Detail.
private struct RecentSection: View {
    let data: AppData

    var body: some View {
        if let session = data.lastSession {
            Card(title: session.title, icon: session.kind.sessionType.symbol, showsChevron: true, context: session.source.title) {
                Text(session.start.formatted(date: .complete, time: .shortened)).font(.ppSecondary).foregroundStyle(Palette.textSecondary)
                StatRow {
                    Stat(label: String(localized: "Dauer"), value: session.duration.map(Format.minutes) ?? "–")
                    Stat(label: String(localized: "Distanz"), value: session.distance.map(Format.km) ?? "–")
                    Stat(label: String(localized: "Ø HF"), value: Format.bpm(session.heartRate?.average))
                }
                if let entry = session.load(.sessionRPE), let rating = session.rating {
                    Text("Session-RPE \(Format.load(entry.load)) (RPE \(rating.rpe))").font(.ppSecondary.weight(.semibold).monospacedDigit())
                } else {
                    if let load = session.heartRate?.load {
                        Text("HF-Belastung \(Format.load(load))").font(.ppSecondary.monospacedDigit())
                    }
                    if session.kind.isFootball {
                        Text("Noch ohne eigene Einschätzung – im Detail bewerten.").font(.ppFootnote).foregroundStyle(Palette.textSecondary)
                    }
                }
            }
            .cardLink {
                SessionDetailView(session: session, best: data.sprintBest, maxHR: data.references.maxHR, others: data.sessions)
            }
        } else {
            Card(title: String(localized: "Letzte Einheit"), icon: "soccerball") {
                EmptyHint(.noData, title: String(localized: "Noch keine Einheit"),
                          message: String(localized: "Starte auf der Apple Watch „Fußball starten“ – oder trage ein Spiel ohne Uhr unter Training ein."))
            }
        }
    }
}

// MARK: - Trends

/// „Was ist für dich normal?“ als Kacheln (90 Tage, dieselbe Rechnung wie bisher): Schlaf, Ruhepuls, HRV führen in ihr
/// Faktor-Detail, Training pro Woche in den Normalwert. Trenddiagramme kommen später.
private struct TrendsSection: View {
    let data: AppData
    let healthLoaded: Bool
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        if healthLoaded {
            let baseline = AthleteBaseline(sessions: data.sessions, health: data.history, window: .days90)
            if baseline.coveredDays == 0 {
                Card(title: String(localized: "Dein Normalwert"), icon: "waveform.path.ecg", tint: MetricKind.recovery.color) {
                    // Meist fehlt die Freigabe oder die Uhr war nachts nicht am Arm – nie pauschal „keine Daten“.
                    EmptyHint(.notEnoughPersonalData, title: String(localized: "Noch keine Nachtwerte"),
                              message: String(localized: "Trage die Watch über Nacht, damit Schlaf, Ruhepuls und HRV entstehen – und prüfe die Freigabe unter Profil › Apple Health."))
                }
            } else {
                let factors = data.readiness.factors
                let columns = Array(repeating: GridItem(.flexible(), spacing: Spacing.s, alignment: .top), count: typeSize.isAccessibilitySize ? 1 : 2)
                VStack(alignment: .leading, spacing: Spacing.s) {
                    LazyVGrid(columns: columns, spacing: Spacing.s) {
                        factorTile(.sleep, value: baseline.sleep.map { String(localized: "\($0.mean.formatted(.number.precision(.fractionLength(1)))) h") }, factors: factors)
                        factorTile(.restingHR, value: baseline.restingHR.map { String(localized: "\(Int($0.mean.rounded())) bpm") }, factors: factors)
                        factorTile(.hrv, value: baseline.hrv.map { String(localized: "\(Int($0.mean.rounded())) ms") }, factors: factors)
                        Card(title: String(localized: "Training"), icon: "figure.run", showsChevron: true, style: .tile, tint: MetricKind.load.color) {
                            Text(baseline.minutesPerWeek.map { String(localized: "\(Int($0.rounded())) min") } ?? "–").font(.ppMetric)
                            Text("pro Woche · Ø 90 Tage").font(.ppFootnote).foregroundStyle(Palette.textSecondary)
                        }
                        .cardLink { BaselineDetailView(sessions: data.sessions, health: data.history, references: data.references) }
                    }
                    if let comparison = WeekComparison.current(sessions: data.sessions) {
                        Text(comparison.text).font(.ppFootnote).foregroundStyle(Palette.textSecondary)
                    }
                }
            }
        } else {
            Card(title: String(localized: "Dein Normalwert"), icon: "waveform.path.ecg", tint: MetricKind.recovery.color) {
                LoadingState(text: String(localized: "Lade Apple-Health-Daten …"))
            }
        }
    }

    private func factorTile(_ kind: RecoveryFactor.Kind, value: String?, factors: [RecoveryFactor]) -> some View {
        Card(title: kind.title, icon: kind.symbol, showsChevron: true, style: .tile, tint: kind.metric.color) {
            Text(value ?? "–").font(.ppMetric)
            Text("Ø 90 Tage").font(.ppFootnote).foregroundStyle(Palette.textSecondary)
        }
        .cardLink {
            RecoveryFactorDetailView(kind: kind, factor: factors.first { $0.kind == kind }, history: data.history,
                                     sessions: data.sessions, profile: data.profile)
        }
    }
}

/// Sprintwerte einer Einheit gegen die Bestgeschwindigkeit – in der Übersicht (letzte Einheit) und in der Detailansicht.
struct SprintReportView: View {
    let report: SprintReport
    /// Übersicht: Titel der gemeinten Einheit zeigen.
    var showsSession = true
    /// Session-Detail (Phase 12.4): Höchstgeschwindigkeit steht dort schon groß darüber.
    var showsHeadline = true

    var body: some View {
        let main = report.main
        // Ohne Kopfzeile und mit Höchstwert gäbe es hier nichts – dann keine leere Listenzeile.
        if showsSession || showsHeadline || main.maxSpeed == nil {
        VStack(alignment: .leading, spacing: 2) {
            if showsSession {
                Text("Letzte Einheit: \(report.session.title), \(report.session.start.formatted(date: .abbreviated, time: .omitted))")
                    .font(.subheadline.weight(.semibold))
            }
            if let max = main.maxSpeed {
                if showsHeadline {
                    Text(String(localized: "Höchstgeschwindigkeit \(Format.kmh(max)) km/h") + (report.shareOfBest.map { String(localized: " (\(Int(($0 * 100).rounded())) % deiner Bestleistung)") } ?? ""))
                        .font(.subheadline)
                }
            } else {
                // Keine falsche Null (E3): ohne GPS-Punkte in der Spielzeit keine Sprintwerte.
                Text(report.isSeparated ? String(localized: "Keine GPS-Geschwindigkeit in der Spielzeit.") : String(localized: "Keine GPS-Geschwindigkeit in dieser Einheit."))
                    .font(.subheadline)
            }
        }
        }
        if main.maxSpeed != nil {
            table(main)
        }
        if report.isSeparated {
            // Aufwärmen und Spiel getrennt (E31): oben nur Spielzeit; die Dauer macht eine vergessene 2. Halbzeit sichtbar.
            let playMinutes = report.session.timeline?.playTime(at: report.session.end ?? .now).map { Int(($0 / 60).rounded()) }
            Text(String(localized: "Nur Spielzeit") + (playMinutes.map { String(localized: " (\($0) min)") } ?? "") + String(localized: " – ohne Aufwärmen und Halbzeitpause.") + (report.warmup.map {
                String(localized: " Aufwärmen: \($0.count) \($0.count == 1 ? String(localized: "Sprint") : String(localized: "Sprints"))") + ($0.maxSpeed.map { String(localized: ", max \(Format.kmh($0)) km/h") } ?? "")
            } ?? ""))
            .font(.caption)
            .foregroundStyle(.secondary)
        } else if report.session.kind.isMatch {
            Text("Ohne Anpfiff-Zeitpunkt: ganze Aufzeichnung inkl. Aufwärmen.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private func table(_ main: SprintSummary) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            StatRow {
                Stat(label: String(localized: "Sprints"), value: "\(main.count)")
                Stat(label: String(localized: "Sprintdistanz"), value: String(localized: "\(Int(main.distance.rounded())) m"))
                Stat(label: String(localized: "Ø Sprinttempo"), value: main.averageSpeed.map { String(localized: "\(Format.kmh($0)) km/h") } ?? "–")
            }
            StatRow {
                Stat(label: String(localized: "Längster Sprint"), value: main.longest.map { String(localized: "\(Int($0.distance.rounded())) m") } ?? "–")
                Stat(label: String(localized: "Schnellster Sprint"), value: main.fastest.map { String(localized: "\(Format.kmh($0.peakSpeed)) km/h") } ?? "–")
                Stat(label: String(localized: "Sprint ab"), value: String(localized: "\(Format.kmh(main.threshold)) km/h"))
            }
        }
    }
}
