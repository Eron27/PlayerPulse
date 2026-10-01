import Charts
import SwiftUI

/// Übersicht (E43): Karten nach eigener Reihenfolge, ausgeblendete fehlen. Karten mit weiterführenden Daten öffnen ein
/// Detail; Aktionen (Wellness, Bewerten) liegen nie im Tippbereich einer Karte.
struct DashboardView: View {
    let store: TrainingStore
    let health: HealthHistoryStore
    @State private var customizing = false

    var body: some View {
        NavigationStack {
            DataContainer(store: store, health: health) {
                ScrollView {
                    // Alle Einheiten genau einmal (E29); Ausgeblendete zählen nirgends, alles funktioniert ohne PlayerPulse-Einheit (E27).
                    let ratings = FeedbackStore.shared.feedback
                    let sessions = ActivitySession.merge(trainings: store.trainings, workouts: health.history.workouts,
                                                         matches: Array(MatchStore.shared.matches.values), ratings: ratings,
                                                         hidden: HiddenWorkouts.shared.hidden, timelines: MatchTimelineStore.shared.timelines,
                                                         notes: SessionNoteStore.shared.notes)
                    let profile = ProfileStore.shared.profile
                    let sprintBest = SprintStore.shared.best(sessions: sessions)
                    let references = AthleteReferences(profile: profile, health: health.history, hidden: HiddenWorkouts.shared.hidden)
                    let context = SessionContext(sessions: sessions, best: sprintBest?.speed, maxHR: references.maxHR)
                    let available = RangePicker.available(sessions: sessions, health: health.history)
                    let performanceInputs = PerformanceInputs.make(sessions: sessions, vo2max: health.history.vo2max,
                                                                   restingHR: health.history.restingHR, sprints: SprintStore.shared,
                                                                   tests: Array(PerformanceTestStore.shared.tests.values))
                    VStack(alignment: .leading, spacing: Layout.sectionSpacing) {
                        if health.loadFailed {
                            Card(title: "Apple Health", icon: "exclamationmark.triangle.fill") {
                                EmptyHint(icon: "lock", title: "Daten gerade nicht vollständig", message: UserMessage.healthLocked)
                            }
                        }
                        ForEach(DashboardLayoutStore.shared.layout.visible, id: \.self) { card in
                            switch card {
                            case .insights:
                                if health.isLoaded {
                                    InsightsCard(sessions: sessions, health: health.history, performanceInputs: performanceInputs,
                                                 context: context, available: available)
                                }
                            case .readiness:
                                ReadinessCard(sessions: sessions, health: health.history.recent().recovery,
                                              wellness: Array(WellnessStore.shared.entries.values), profile: profile)
                            case .wellness:
                                WellnessCard(entries: Array(WellnessStore.shared.entries.values))
                            case .load:
                                LoadCard(load: FootballLoad(sessions: sessions))
                                    .cardLink { LoadDetailView(context: context, available: available) }
                            case .week:
                                WeekCard(week: WeekSummary(sessions: sessions))
                                    .cardLink { LoadDetailView(context: context, available: available) }
                            case .lastSession:
                                // Ein eingetragenes, noch nicht angepfiffenes Spiel ist keine „letzte“ Einheit.
                                if let last = sessions.last(where: { $0.start <= .now }) {
                                    LastSessionCard(session: last)
                                        .cardLink { SessionDetailView(session: last, best: sprintBest?.speed, maxHR: references.maxHR, others: sessions) }
                                } else {
                                    Card(title: "Letzte Einheit", icon: "soccerball") {
                                        EmptyHint(icon: "applewatch", title: "Noch keine Einheit",
                                                  message: "Starte auf der Apple Watch „Fußball starten“ – oder trage ein Spiel ohne Uhr in der Historie ein.")
                                    }
                                }
                            case .feedback:
                                // Nur Bewertungen, deren Workout noch in Apple Health existiert (PlayerPulse + Fußball anderer Apps).
                                FeedbackCard(summary: FeedbackSummary(sessions.compactMap { ratings[$0.id] }))
                                    .cardLink { FeedbackDetailView(context: context) }
                            case .performance:
                                PerformanceCard(inputs: performanceInputs, age: references.age, sessions: sessions)
                            case .tests:
                                PerformanceTestsCard(tests: Array(PerformanceTestStore.shared.tests.values))
                                    .cardLink { PerformanceTestsView(sessions: sessions) }
                            case .sprints:
                                SprintCard(best: sprintBest, report: SprintStore.shared.latest)
                                    .cardLink { SprintDetailView(context: context, available: available) }
                            case .baseline:
                                if health.isLoaded {
                                    BaselineCard(sessions: sessions, health: health.history)
                                        .cardLink { BaselineDetailView(sessions: sessions, health: health.history, references: references) }
                                }
                            }
                        }
                        Button("Übersicht anpassen", systemImage: "slider.horizontal.3") { customizing = true }
                            .font(.subheadline)
                            .frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .padding()
                    // Jede Änderung der Fußball-Einheiten (neu, ausgeblendet, späte Timeline) → Sprintbasis nachrechnen.
                    .task(id: sessions.filter { $0.kind.isFootball && $0.workoutID != nil }) {
                        await SprintStore.shared.update(sessions: sessions)
                    }
                    // Dieselbe HFmax auf der Watch (Zonen live, HF-Belastung) – E35.
                    .task(id: references.maxHR) { WatchSync.maxHR = references.maxHR }
                    .task(id: sprintBest?.speed) { WatchSync.sprintBest = sprintBest?.speed }
                    // Submax-Läufe der Watch übernehmen (E40) – neu angekommene Test-Workouts oder beim Start erneut prüfen.
                    .task(id: store.trainings.filter { $0.session.test != nil }.map(\.id)) {
                        await PerformanceTestStore.shared.importWatchTests(store.trainings)
                    }
                }
            }
            .navigationTitle("Übersicht")
            .toolbar {
                Button("Übersicht anpassen", systemImage: "slider.horizontal.3") { customizing = true }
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

/// Letzte Einheit aller Quellen: Art, Datum und die wichtigsten Zahlen – alles Weitere im Detail.
private struct LastSessionCard: View {
    let session: ActivitySession

    var body: some View {
        Card(title: "Letzte Einheit · \(session.source.title)", icon: session.kind.sessionType.symbol, showsChevron: true) {
            VStack(alignment: .leading, spacing: 2) {
                Text(session.title).font(.title2.bold())
                Text(session.start.formatted(date: .complete, time: .shortened))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            Grid(alignment: .leading, verticalSpacing: 12) {
                GridRow {
                    Stat(label: "Dauer", value: session.duration.map(Format.minutes) ?? "–")
                    Stat(label: "Distanz", value: session.distance.map(Format.km) ?? "–")
                    Stat(label: "Ø HF", value: Format.bpm(session.heartRate?.average))
                }
            }
            if let entry = session.load(.sessionRPE), let rating = session.rating {
                Text("Session-RPE \(Format.load(entry.load)) (RPE \(rating.rpe))")
                    .font(.subheadline.weight(.semibold).monospacedDigit())
            } else if session.kind.isFootball {
                Text("Noch ohne eigene Einschätzung – im Detail bewerten.").font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

private struct FeedbackCard: View {
    let summary: FeedbackSummary

    var body: some View {
        Card(title: "Eigene Einschätzung", icon: "hand.raised.fill", showsChevron: true) {
            if let average = summary.average {
                HStack(alignment: .firstTextBaseline) {
                    BigNumber(value: average.formatted(.number.precision(.fractionLength(1))))
                    Text("Ø RPE · \(summary.recent.count) \(summary.recent.count == 1 ? "Bewertung" : "Bewertungen") in 28 Tagen")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            } else {
                EmptyHint(icon: "hand.raised", title: "Noch keine Bewertungen",
                          message: "Nach dem Training fragt die Uhr: „Wie anstrengend war diese Einheit?“ Hier kannst du Einheiten nachträglich bewerten.")
            }
        }
    }
}

private struct WeekCard: View {
    let week: WeekSummary

    var body: some View {
        Card(title: "Kalenderwoche (Mo–So) · alle Workouts", icon: "calendar", showsChevron: true) {
            if week.sessions == 0 {
                EmptyHint(icon: "calendar.badge.clock", title: "Diese Kalenderwoche noch keine Einheit",
                          message: "Workouts aus Apple Health und Spiele ohne Uhr erscheinen hier automatisch.")
            } else {
                Grid(alignment: .leading) {
                    GridRow {
                        Stat(label: "Einheiten", value: "\(week.sessions)")
                        Stat(label: "Zeit", value: Format.minutes(week.duration))
                        Stat(label: "Distanz", value: Format.km(week.distance))
                    }
                }
                WeekChart(week: week)
            }
        }
    }
}

/// Bereitschaft heute: Wert, Status, Hinweis, Trend – Faktoren, Verlauf und Wellness im Detail.
private struct ReadinessCard: View {
    let sessions: [ActivitySession]
    let health: RecoveryData
    let wellness: [WellnessEntry]
    let profile: PlayerProfile?

    var body: some View {
        let today = Readiness(sessions: sessions, health: health, wellness: wellness, profile: profile)
        // Trend: dieselbe Rechnung für die letzten 7 Tage, jeweils nur mit den Daten bis zu diesem Tag.
        let trend = Readiness.trend((0..<7).map { offset in
            Readiness(sessions: sessions, health: health, wellness: wellness, profile: profile,
                      now: Calendar.current.date(byAdding: .day, value: -offset, to: .now)!).score
        })
        Card(title: "Bereitschaft", icon: "heart.text.square.fill", showsChevron: true) {
            if let score = today.score, let status = today.status {
                HStack(alignment: .firstTextBaseline) {
                    BigNumber(value: "\(score)")
                    Text("/ 100").foregroundStyle(.secondary)
                }
                .accessibilityElement(children: .combine)
                ReadinessStatusChip(status: status)
                Text(today.headline).font(.subheadline)
                Text("Trend: \(trend?.title ?? "–") · \(today.factors.count) von \(RecoveryFactor.Kind.allCases.count) Faktoren")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                EmptyHint(icon: "hourglass", title: "Noch zu wenig Daten für eine Einschätzung",
                          message: "Es fehlen: \(today.missing.map(\.title).joined(separator: ", ")).")
            }
        }
        .cardLink { ReadinessDetailView(sessions: sessions, health: health, wellness: wellness, profile: profile) }
    }
}

/// Wellness heute – eigene Karte mit Aktion (eintragen/ändern), deshalb kein Drill-down.
private struct WellnessCard: View {
    let entries: [WellnessEntry]
    @State private var editing = false

    var body: some View {
        let todayKey = WellnessEntry.dayKey(.now, calendar: Calendar(identifier: .iso8601))
        let today = entries.first { $0.day == todayKey }
        Card(title: "Wellness", icon: "face.smiling") {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(today?.average.map { "Heute Ø \($0.formatted(.number.precision(.fractionLength(1)))) von 5" } ?? "Heute noch nicht eingetragen")
                        .font(.headline)
                    Text(WellnessTrend.trend(entries).map { "7 Tage: \($0.title)" } ?? "Fünf kurze Fragen – freiwillig")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button(today == nil ? "Eintragen" : "Ändern") { editing = true }
                    .buttonStyle(.bordered)
                    .frame(minHeight: 44)
            }
        }
        .sheet(isPresented: $editing) { WellnessSheet(day: todayKey, existing: today) }
    }
}

/// „Was ist für dich normal?“ – kurz: Vergleich der Woche plus Schlaf, Ruhepuls, HRV (90 Tage); Zeitraum im Detail.
private struct BaselineCard: View {
    let sessions: [ActivitySession]
    let health: HealthHistory

    var body: some View {
        let baseline = AthleteBaseline(sessions: sessions, health: health, window: .days90)
        Card(title: "Dein Normalwert · 90 Tage", icon: "waveform.path.ecg", showsChevron: true) {
            if baseline.coveredDays == 0 {
                EmptyHint(icon: "calendar.badge.exclamationmark", title: "Noch keine Daten",
                          message: "Trage die Watch über Nacht, damit Schlaf, Ruhepuls und HRV entstehen.")
            } else {
                if let comparison = WeekComparison.current(sessions: sessions) {
                    Text(comparison.text).font(.subheadline.weight(.semibold))
                }
                Grid(alignment: .leading, verticalSpacing: 12) {
                    GridRow {
                        Stat(label: "Schlaf", value: baseline.sleep.map { "\($0.mean.formatted(.number.precision(.fractionLength(1)))) h" } ?? "–")
                        Stat(label: "Ruhepuls", value: baseline.restingHR.map { "\(Int($0.mean.rounded())) bpm" } ?? "–")
                        Stat(label: "HRV", value: baseline.hrv.map { "\(Int($0.mean.rounded())) ms" } ?? "–")
                    }
                }
            }
        }
    }
}

/// Wochenbelastung in EINER Messgröße (Session-RPE → HF → Minuten, E28) – Zahl, Status, 4 Wochen; Rest im Detail.
private struct LoadCard: View {
    let load: FootballLoad

    private static let weekLabels = ["−3", "−2", "−1", "7 T"]

    var body: some View {
        Card(title: "Wochenbelastung", icon: "chart.bar.fill", showsChevron: true) {
            if let analysis = load.shown {
                HStack(alignment: .firstTextBaseline) {
                    BigNumber(value: Format.load(analysis.acute))
                    VStack(alignment: .leading) {
                        Text(analysis.metric.title).font(.headline)
                        Text("letzte 7 Tage").font(.caption).foregroundStyle(.secondary)
                    }
                }
                HStack {
                    LoadStatusChip(status: analysis.status)
                    if analysis.isProvisional { StatusChip(title: "vorläufig", symbol: "hourglass") }
                }
                Chart(Array(analysis.weeklyLoads.enumerated()), id: \.offset) { index, value in
                    BarMark(x: .value("Woche", Self.weekLabels[index]), y: .value(analysis.metric.title, value))
                        .foregroundStyle(index == 3 ? Color.green.gradient : Color.gray.opacity(0.5).gradient)
                        .cornerRadius(4)
                }
                .frame(height: 90)
                .accessibilityLabel("Belastung der letzten 4 Wochen")
            } else {
                EmptyHint(icon: "chart.bar", title: "Noch keine Belastung erfasst",
                          message: "Bewerte nach jeder Einheit, wie anstrengend sie war – daraus entsteht die Session-RPE.")
            }
        }
    }
}

/// Persönliche Sprintbasis (E33): nur eigene Werte, keine Profivergleiche. Ohne GPS-Geschwindigkeit ein ehrlicher Hinweis.
/// Athletic Performance Index (E39): längerfristiges Profil gegen die eigene Historie – getrennt von der Bereitschaft (heute).
private struct PerformanceCard: View {
    let inputs: PerformanceInputs
    let age: Int?
    let sessions: [ActivitySession]
    @State private var report: PerformanceReport?

    var body: some View {
        Group {
            if let report, report.current.score != nil {
                content(report)
                    .cardLink { PerformanceDetailView(report: report, age: age, sessions: sessions) }
            } else if let report {
                // Auch ohne Index: Das Detail zeigt, welche Faktoren fehlen und warum.
                Card(title: "Performance", icon: "figure.run", showsChevron: true) {
                    EmptyHint(icon: "chart.line.uptrend.xyaxis", title: "Noch kein Performance Index",
                              message: (PerformanceFactorKind.allCases.compactMap { report.current.missing[$0] }.first ?? "")
                                + " Gebraucht werden mindestens zwei Faktoren mit etwa 3–4 Monaten Verlauf, davon Cardio-Fitness (VO₂max) oder Sprints mit GPS.")
                }
                .cardLink { PerformanceDetailView(report: report, age: age, sessions: sessions) }
            } else {
                Card(title: "Performance", icon: "figure.run") { LoadingState(text: "Berechne Performance Index …") }
            }
        }
        .task(id: inputs) { report = await PerformanceIntelligence.compute(inputs) }
    }

    private func content(_ report: PerformanceReport) -> some View {
        Card(title: "Performance", icon: "figure.run", showsChevron: true) {
            HStack(alignment: .firstTextBaseline) {
                BigNumber(value: report.current.displayScore.map(String.init) ?? "–")
                VStack(alignment: .leading, spacing: 2) {
                    Text("Athletic Performance Index").font(.headline)
                    Text(report.current.score.map(PerformanceIntelligence.band) ?? "").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                if let change = report.change(weeks: 13) {
                    let trend = PerformanceTrend(delta: change)
                    VStack(alignment: .trailing, spacing: 2) {
                        Image(systemName: trend.symbol).font(.headline)
                        Text("90 Tage").font(.caption2).foregroundStyle(.secondary)
                    }
                    .accessibilityLabel("Trend 90 Tage: \(trend.title)")
                }
            }
            Text("Persönlich – gegenüber deinen letzten 12 Monaten").font(.caption).foregroundStyle(.secondary)
            ConfidenceLabel(confidence: report.current.confidence, coverage: report.current.coverage)
            Text("50 = dein Übliches · nur mit dir selbst verglichen · kein Alter, keine Gesundheitsaussage")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
    }
}

/// Leistungstests (E40): je Test der letzte vergleichbare Wert mit Veränderung – Details und Erfassung im Hub.
private struct PerformanceTestsCard: View {
    let tests: [PerformanceTest]

    var body: some View {
        let series = TestSeries.make(tests)
        Card(title: "Leistungstests", icon: "stopwatch", showsChevron: true) {
            if series.isEmpty {
                EmptyHint(icon: "stopwatch", title: "Noch kein Leistungstest",
                          message: "30-m-Sprint, Submax-Lauf (Start auf der Watch) oder Yo-Yo-Test – standardisiert gemessen, nur mit dir selbst verglichen.")
            } else {
                ForEach(PerformanceTestType.allCases) { type in
                    if let current = series.first(where: { $0.type == type }), let latest = current.latest, let result = latest.result {
                        HStack(alignment: .firstTextBaseline) {
                            Label(type.title, systemImage: type.symbol).font(.subheadline)
                            Spacer()
                            Text(type.format(result)).font(.headline.monospacedDigit())
                            if let change = current.previous {
                                Text(change.assessment.title(for: type)).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
        }
    }
}


/// Sprints: Bestgeschwindigkeit und letzte Einheit kurz – Verlauf und Einheiten im Detail.
private struct SprintCard: View {
    let best: SprintStore.Best?
    let report: SprintReport?

    var body: some View {
        Card(title: "Sprints", icon: "bolt.fill", showsChevron: true) {
            if let best {
                HStack(alignment: .firstTextBaseline) {
                    BigNumber(value: Format.kmh(best.speed))
                    Text("km/h · deine Bestgeschwindigkeit").font(.subheadline).foregroundStyle(.secondary)
                }
                if best.isProvisional {
                    StatusChip(title: "vorläufig · \(best.sessions) \(best.sessions == 1 ? "Einheit" : "Einheiten") mit GPS", symbol: "hourglass")
                }
                if let report, let max = report.main.maxSpeed {
                    Text("Letzte Einheit: \(Format.kmh(max)) km/h · \(report.main.count) \(report.main.count == 1 ? "Sprint" : "Sprints")")
                        .font(.subheadline)
                }
            } else {
                EmptyHint(icon: "location.slash", title: "Noch keine GPS-Geschwindigkeit",
                          message: "Sprintwerte entstehen aus Watch-Aufzeichnungen mit GPS. Einheiten ohne GPS bleiben ohne Sprintwerte – geschätzt wird nichts.")
            }
        }
    }
}

/// Sprintwerte einer Einheit gegen die Bestgeschwindigkeit – in der Übersicht (letzte Einheit) und in der Detailansicht.
struct SprintReportView: View {
    let report: SprintReport
    /// Übersicht: Titel der gemeinten Einheit zeigen.
    var showsSession = true

    var body: some View {
        let main = report.main
        VStack(alignment: .leading, spacing: 2) {
            if showsSession {
                Text("Letzte Einheit: \(report.session.title), \(report.session.start.formatted(date: .abbreviated, time: .omitted))")
                    .font(.subheadline.weight(.semibold))
            }
            if let max = main.maxSpeed {
                Text("Höchstgeschwindigkeit \(Format.kmh(max)) km/h" + (report.shareOfBest.map { " (\(Int(($0 * 100).rounded())) % deiner Bestleistung)" } ?? ""))
                    .font(.subheadline)
            } else {
                // Keine falsche Null (E3): ohne GPS-Punkte in der Spielzeit keine Sprintwerte.
                Text(report.isSeparated ? "Keine GPS-Geschwindigkeit in der Spielzeit." : "Keine GPS-Geschwindigkeit in dieser Einheit.")
                    .font(.subheadline)
            }
        }
        if main.maxSpeed != nil {
            table(main)
        }
        if report.isSeparated {
            // Aufwärmen und Spiel getrennt (E31): oben nur Spielzeit; die Dauer macht eine vergessene 2. Halbzeit sichtbar.
            let playMinutes = report.session.timeline?.playTime(at: report.session.end ?? .now).map { Int(($0 / 60).rounded()) }
            Text("Nur Spielzeit" + (playMinutes.map { " (\($0) min)" } ?? "") + " – ohne Aufwärmen und Halbzeitpause." + (report.warmup.map {
                " Aufwärmen: \($0.count) \($0.count == 1 ? "Sprint" : "Sprints")" + ($0.maxSpeed.map { ", max \(Format.kmh($0)) km/h" } ?? "")
            } ?? ""))
            .font(.caption)
            .foregroundStyle(.secondary)
        } else if report.session.kind.isMatch {
            Text("Ohne Anpfiff-Zeitpunkt: ganze Aufzeichnung inkl. Aufwärmen.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        Text("Sprint = mind. 1 s ab \(Format.kmh(main.threshold)) km/h (80 % deiner Bestgeschwindigkeit, mind. 18 km/h) · Watch-GPS, Ausreißer gefiltert · nur deine eigenen Werte")
            .font(.caption2)
            .foregroundStyle(.secondary)
    }

    private func table(_ main: SprintSummary) -> some View {
        Grid(alignment: .leading, verticalSpacing: 12) {
            GridRow {
                Stat(label: "Sprints", value: "\(main.count)")
                Stat(label: "Sprintdistanz", value: "\(Int(main.distance.rounded())) m")
                Stat(label: "Ø Sprinttempo", value: main.averageSpeed.map { "\(Format.kmh($0)) km/h" } ?? "–")
            }
            GridRow {
                Stat(label: "Längster Sprint", value: main.longest.map { "\(Int($0.distance.rounded())) m" } ?? "–")
                Stat(label: "Schnellster Sprint", value: main.fastest.map { "\(Format.kmh($0.peakSpeed)) km/h" } ?? "–")
                Stat(label: "Sprint ab", value: "\(Format.kmh(main.threshold)) km/h")
            }
        }
    }
}
