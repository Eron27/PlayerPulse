import Charts
import SwiftUI

struct DashboardView: View {
    let store: TrainingStore
    let health: HealthHistoryStore

    var body: some View {
        NavigationStack {
            DataContainer(store: store, health: health) {
                ScrollView {
                    // Alle Einheiten genau einmal (E29); Ausgeblendete zählen nirgends, alles funktioniert ohne PlayerPulse-Einheit (E27).
                    let ratings = FeedbackStore.shared.feedback
                    let sessions = ActivitySession.merge(trainings: store.trainings, workouts: health.history.workouts,
                                                         matches: Array(MatchStore.shared.matches.values), ratings: ratings,
                                                         hidden: HiddenWorkouts.shared.hidden, timelines: MatchTimelineStore.shared.timelines)
                    let profile = ProfileStore.shared.profile
                    let sprintBest = SprintStore.shared.best(sessions: sessions)
                    let references = AthleteReferences(profile: profile, health: health.history, hidden: HiddenWorkouts.shared.hidden)
                    VStack(alignment: .leading, spacing: 12) {
                        ProfileHeader(profile: profile)
                        SectionHeader(title: "Heute")
                        ReadinessCard(sessions: sessions, health: health.history.recent().recovery,
                                      wellness: Array(WellnessStore.shared.entries.values), profile: profile)
                        SectionHeader(title: "Belastung")
                        LoadCard(load: FootballLoad(sessions: sessions))
                        WeekCard(week: WeekSummary(sessions: sessions))
                        SectionHeader(title: "Einheiten")
                        // Ein eingetragenes, noch nicht angepfiffenes Spiel ist keine „letzte“ Einheit.
                        if let last = sessions.last(where: { $0.start <= .now }) {
                            NavigationLink {
                                SessionDetailView(session: last, best: sprintBest?.speed, maxHR: references.maxHR, others: sessions)
                            } label: {
                                LastSessionCard(session: last)
                            }
                            .buttonStyle(.plain)
                        } else {
                            Card(title: "Letzte Einheit", icon: "soccerball") {
                                EmptyHint(icon: "applewatch", title: "Noch keine Einheit",
                                          message: "Starte auf der Apple Watch „Fußball starten“ – oder trage ein Spiel ohne Uhr in der Historie ein.")
                            }
                        }
                        // Nur Bewertungen, deren Workout noch in Apple Health existiert (PlayerPulse + Fußball anderer Apps).
                        FeedbackCard(summary: FeedbackSummary(sessions.compactMap { ratings[$0.id] }))
                        SectionHeader(title: "Leistung")
                        let tests = Array(PerformanceTestStore.shared.tests.values)
                        PerformanceCard(inputs: .make(sessions: sessions, vo2max: health.history.vo2max, restingHR: health.history.restingHR,
                                                      sprints: SprintStore.shared, tests: tests),
                                        age: references.age, sessions: sessions)
                        NavigationLink {
                            PerformanceTestsView(sessions: sessions)
                        } label: {
                            PerformanceTestsCard(tests: tests)
                        }
                        .buttonStyle(.plain)
                        SprintCard(best: sprintBest, report: SprintStore.shared.latest)
                        if health.isLoaded {
                            SectionHeader(title: "Verlauf")
                            BaselineCard(sessions: sessions, health: health.history, references: references)
                        }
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
            .navigationTitle("PlayerPulse")
        }
    }
}

/// Letzte Einheit aller Quellen; HF, Session-RPE und Fußballkontext, soweit vorhanden – Fehlendes als „–“.
private struct LastSessionCard: View {
    let session: ActivitySession

    var body: some View {
        Card(title: "Letzte Einheit · \(session.source.title)", icon: session.kind.sessionType.symbol) {
            VStack(alignment: .leading, spacing: 2) {
                Label(session.title, systemImage: session.kind.sessionType.symbol).font(.title2.bold())
                Text(session.start.formatted(date: .complete, time: .shortened))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            if let entry = session.load(.sessionRPE), let rating = session.rating, let minutes = session.minutes {
                Text("Session-RPE \(Format.load(entry.load)) (RPE \(rating.rpe) × \(Int(minutes)) min)")
                    .font(.headline.monospacedDigit())
                    .foregroundStyle(.green)
            }
            Grid(alignment: .leading, verticalSpacing: 12) {
                GridRow {
                    Stat(label: "Dauer", value: session.duration.map(Format.minutes) ?? "–")
                    Stat(label: "Distanz", value: session.distance.map(Format.km) ?? "–")
                    Stat(label: "Kalorien", value: session.energy.map { "\(Int($0)) kcal" } ?? "–")
                }
                if let heartRate = session.heartRate {
                    GridRow {
                        Stat(label: "Ø HF", value: Format.bpm(heartRate.average))
                        Stat(label: "Max HF", value: Format.bpm(heartRate.max))
                        Stat(label: "HF-Belastung", value: Format.load(heartRate.load))
                    }
                }
            }
        }
    }
}

private struct FeedbackCard: View {
    let summary: FeedbackSummary

    var body: some View {
        Card(title: "Eigene Einschätzung", icon: "hand.raised.fill") {
            if let average = summary.average {
                HStack(alignment: .firstTextBaseline) {
                    Text(average.formatted(.number.precision(.fractionLength(1))))
                        .font(.system(size: 34, weight: .bold, design: .rounded).monospacedDigit())
                    Text("Ø RPE · \(summary.recent.count) \(summary.recent.count == 1 ? "Bewertung" : "Bewertungen") in 28 Tagen")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                Chart(summary.recent) { entry in
                    LineMark(x: .value("Datum", entry.date), y: .value("RPE", entry.rpe))
                        .foregroundStyle(.orange)
                    PointMark(x: .value("Datum", entry.date), y: .value("RPE", entry.rpe))
                        .foregroundStyle(.orange)
                }
                .chartYScale(domain: 1...10)
                .frame(height: 120)
            } else {
                EmptyHint(icon: "hand.raised", title: "Noch keine Bewertungen",
                          message: "Nach dem Training fragt die Uhr: „Wie anstrengend war diese Einheit?“ Fußball aus anderen Apps bewertest du in der Historie.")
            }
        }
    }
}

private struct WeekCard: View {
    let week: WeekSummary

    var body: some View {
        Card(title: "Kalenderwoche (Mo–So) · alle Workouts", icon: "calendar") {
            if week.sessions == 0 {
                EmptyHint(icon: "calendar.badge.clock", title: "Diese Kalenderwoche noch keine Einheit",
                          message: "Workouts aus Apple Health und Spiele ohne Uhr erscheinen hier automatisch.")
            } else {
                chart
            }
        }
    }

    @ViewBuilder
    private var chart: some View {
            Grid(alignment: .leading) {
                GridRow {
                    Stat(label: "Einheiten", value: "\(week.sessions)")
                    Stat(label: "Zeit", value: Format.minutes(week.duration))
                    Stat(label: "Distanz", value: Format.km(week.distance))
                }
            }
            Chart(week.days, id: \.date) { day in
                BarMark(x: .value("Tag", day.date, unit: .day), y: .value("Minuten", day.minutes))
                    .foregroundStyle(.green.gradient)
                    .cornerRadius(4)
            }
            .chartXAxis {
                AxisMarks(values: .stride(by: .day)) { _ in
                    AxisValueLabel(format: .dateTime.weekday(.narrow), centered: true)
                }
            }
            .frame(height: 140)
    }
}

private struct ReadinessCard: View {
    let sessions: [ActivitySession]
    let health: RecoveryData
    let wellness: [WellnessEntry]
    let profile: PlayerProfile?
    @State private var showWellness = false

    var body: some View {
        let today = Readiness(sessions: sessions, health: health, wellness: wellness, profile: profile)
        // Trend: dieselbe Rechnung für die letzten 7 Tage, jeweils nur mit den Daten bis zu diesem Tag.
        let trend = Readiness.trend((0..<7).map { offset in
            Readiness(sessions: sessions, health: health, wellness: wellness, profile: profile,
                      now: Calendar.current.date(byAdding: .day, value: -offset, to: .now)!).score
        })
        let todayKey = WellnessEntry.dayKey(.now, calendar: Calendar(identifier: .iso8601))
        let todayEntry = wellness.first { $0.day == todayKey }
        Card(title: "Bereitschaft", icon: "heart.text.square.fill") {
            if let score = today.score, let status = today.status {
                HStack(alignment: .firstTextBaseline) {
                    Text("\(score)")
                        .font(.system(size: 44, weight: .bold, design: .rounded).monospacedDigit())
                    Text("/100").foregroundStyle(.secondary)
                    Spacer()
                    Label(status.title, systemImage: "circle.fill")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Self.color(status))
                }
                Text(today.headline).font(.subheadline)
                ForEach(today.factors, id: \.kind) { factor in
                    HStack(alignment: .firstTextBaseline) {
                        Text(factor.title)
                        Spacer()
                        VStack(alignment: .trailing, spacing: 1) {
                            Text(factor.summary).foregroundStyle(Self.color(factor.rating))
                            Text(factor.detail).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .font(.subheadline)
                }
                Text("Trend: \(trend?.title ?? "–") · Basis: \(today.factors.count) von \(RecoveryFactor.Kind.allCases.count) Faktoren"
                     + (today.missing.isEmpty ? "" : " (ohne \(today.missing.map(\.title).joined(separator: ", ")))"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                EmptyHint(icon: "hourglass", title: "Noch zu wenig Daten für eine Einschätzung",
                          message: "Es fehlen: \(today.missing.map(\.title).joined(separator: ", ")). Schlaf, Ruhepuls und HRV misst die Apple Watch über Nacht; bewertete Einheiten ergänzen die Belastung.")
            }
            if let vo2max = health.vo2max {
                Text("Cardio-Fitness (VO₂max): \(vo2max.value.formatted(.number.precision(.fractionLength(1)))) ml/kg·min")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Button {
                showWellness = true
            } label: {
                Label(todayEntry?.average.map { "Wellness heute: Ø \($0.formatted(.number.precision(.fractionLength(1)))) · ändern" }
                      ?? "Wie fühlst du dich heute?", systemImage: "face.smiling")
                    .font(.subheadline.weight(.semibold))
            }
            Text("Einschätzung zur Trainingssteuerung – keine medizinische Aussage.")
                .font(.caption2)
                .foregroundStyle(.tertiary)
        }
        .sheet(isPresented: $showWellness) {
            WellnessSheet(day: todayKey, existing: todayEntry)
        }
    }

    private static func color(_ status: Readiness.Status) -> Color {
        switch status {
        case .good: .green
        case .moderate: .yellow
        case .low: .orange
        }
    }

    private static func color(_ rating: RecoveryFactor.Rating) -> Color {
        switch rating {
        case .good: .green
        case .normal: .yellow
        case .attention: .orange
        }
    }
}

/// „Was ist für dich normal?“ – Basislinie aus der Apple-Health-Historie, filterbar nach Zeitraum.
private struct BaselineCard: View {
    let sessions: [ActivitySession]
    let health: HealthHistory
    let references: AthleteReferences
    @State private var window = BaselineWindow.days90

    var body: some View {
        let baseline = AthleteBaseline(sessions: sessions, health: health, window: window)
        Card(title: "Dein Normalwert", icon: "waveform.path.ecg") {
            Picker("Zeitraum", selection: $window) {
                ForEach(BaselineWindow.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            if baseline.coveredDays == 0 {
                EmptyHint(icon: "calendar.badge.exclamationmark", title: "Keine Daten in diesem Zeitraum",
                          message: "Wähle einen längeren Zeitraum – oder trage die Watch über Nacht, damit Schlaf, Ruhepuls und HRV entstehen.")
            } else {
                if let comparison = WeekComparison.current(sessions: sessions) {
                    Text(comparison.text).font(.subheadline.weight(.semibold))
                }
                Grid(alignment: .leading, verticalSpacing: 12) {
                    GridRow {
                        Stat(label: "Einheiten/Woche", value: baseline.sessionsPerWeek.map(Self.decimal) ?? "–")
                        Stat(label: "Minuten/Woche", value: baseline.minutesPerWeek.map { "\(Int($0.rounded()))" } ?? "–")
                        Stat(label: "Einheiten", value: "\(baseline.sessions)")
                    }
                    GridRow {
                        Stat(label: "Schlaf", value: baseline.sleep.map { "\(Self.decimal($0.mean)) h" } ?? "–")
                        Stat(label: "Ruhepuls", value: baseline.restingHR.map { "\(Int($0.mean.rounded())) bpm" } ?? "–")
                        Stat(label: "HRV", value: baseline.hrv.map { "\(Int($0.mean.rounded())) ms" } ?? "–")
                    }
                }
                Text(Self.details(baseline))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if baseline.months.count > 1 {
                    Chart(baseline.months.suffix(12), id: \.month) { month in
                        BarMark(x: .value("Monat", month.month, unit: .month), y: .value("Minuten", month.minutes))
                            .foregroundStyle(.green.gradient)
                            .cornerRadius(3)
                    }
                    .frame(height: 100)
                }
                if let line = Self.references(references) {
                    Text(line).font(.caption).foregroundStyle(.secondary)
                }
                Text("Basis: \(baseline.coveredDays) Tage Apple-Health-Daten · fehlende Tage zählen nicht")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
        }
    }

    private nonisolated static func decimal(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(1)))
    }

    /// HFmax mit Quelle; Ruhepuls/VO₂max nur, wenn sie aus dem Profil kommen (Health-Werte stehen schon oben) – E32/E35.
    private static func references(_ references: AthleteReferences) -> String? {
        let parts = [
            references.maxHR.map { "HFmax \(Int($0.value.rounded())) bpm (\($0.source.title))" },
            references.restingHR.flatMap { $0.source == .profile ? "Ruhepuls \(Int($0.value)) bpm (Profil)" : nil },
            references.vo2max.flatMap { $0.source == .profile ? "VO₂max \(decimal($0.value)) (Profil)" : nil },
        ].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    /// Üblicher Bereich, Sportarten und Fitness in einer Zeile – nur was vorhanden ist.
    private static func details(_ baseline: AthleteBaseline) -> String {
        var parts: [String] = []
        if let sleep = baseline.sleep { parts.append("Schlaf üblich \(decimal(sleep.low))–\(decimal(sleep.high)) h") }
        if let hr = baseline.restingHR { parts.append("Ruhepuls \(Int(hr.low.rounded()))–\(Int(hr.high.rounded()))") }
        let sports = HistoricalWorkout.Sport.allCases.compactMap { sport in baseline.sessionsBySport[sport].map { "\(sport.title) \($0)" } }
        if !sports.isEmpty { parts.append(sports.joined(separator: ", ")) }
        if let vo2 = baseline.vo2maxLatest {
            let change = baseline.vo2maxChange.map { " (\($0 >= 0 ? "+" : "−")\(decimal(abs($0))))" } ?? ""
            parts.append("VO₂max \(decimal(vo2.value))\(change)")
        }
        if let active = baseline.exerciseMinutes { parts.append("Aktivität Ø \(Int(active.mean.rounded())) min an aktiven Tagen") }
        return parts.joined(separator: " · ")
    }
}

/// Wochenbelastung in EINER Messgröße (Session-RPE → HF → Minuten, E28); andere Messgrößen nur als eigene Zahl darunter.
private struct LoadCard: View {
    let load: FootballLoad

    var body: some View {
        if let analysis = load.shown {
            LoadStatus(analysis: analysis, basis: load.basis, supplementary: load.supplementaryText)
        } else {
            Card(title: "Wochenbelastung", icon: "chart.bar.fill") {
                EmptyHint(icon: "chart.bar", title: "Noch keine Belastung erfasst",
                          message: "Fußball-Hauptbelastung ist die Session-RPE: Bewerte nach jeder Einheit, wie anstrengend sie war (RPE × Minuten).")
            }
        }
    }
}

private struct LoadStatus: View {
    let analysis: LoadAnalysis
    let basis: String?
    let supplementary: String?

    private static let weekLabels = ["vor 3 Wo.", "vor 2 Wo.", "vor 1 Wo.", "7 Tage"]

    var body: some View {
        Card(title: "Wochenbelastung", icon: "chart.bar.fill") {
            HStack(alignment: .firstTextBaseline) {
                Text(Format.load(analysis.acute))
                    .font(.system(size: 44, weight: .bold, design: .rounded).monospacedDigit())
                VStack(alignment: .leading) {
                    Text(analysis.metric.title).font(.headline)
                    Text("letzte 7 Tage (rollierend)").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                VStack(alignment: .trailing) {
                    Label(analysis.status?.title ?? "Noch kein Status", systemImage: symbol)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(color)
                    if analysis.isProvisional {
                        Text("vorläufig").font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            Grid(alignment: .leading) {
                GridRow {
                    Stat(label: "Ø Woche", value: analysis.chronic > 0 ? Format.load(analysis.chronic) : "–")
                    Stat(label: "7 Tage davor", value: Format.load(analysis.previous))
                    Stat(label: "Veränderung", value: analysis.change.map { Int(($0 * 100).rounded()).formatted(.number.sign(strategy: .always())) + " %" } ?? "–")
                }
            }
            // Bei Trainingsminuten wären Läufe anderer Apps „Individuelles Training“ – irreführend, daher nur für RPE/HF.
            if analysis.acuteByType.count > 1 && analysis.metric != .minutes {
                Text("Davon " + SessionType.allCases.compactMap { type in
                    analysis.acuteByType[type].map { "\(type.title) \(Format.load($0))" }
                }.joined(separator: " · "))
                .font(.footnote)
                .foregroundStyle(.secondary)
            }
            Text(analysis.explanation)
                .font(.subheadline)
                .foregroundStyle(.secondary)
            Chart {
                ForEach(Array(analysis.weeklyLoads.enumerated()), id: \.offset) { index, load in
                    BarMark(x: .value("Woche", Self.weekLabels[index]), y: .value(analysis.metric.title, load))
                        .foregroundStyle(index == 3 ? color.gradient : Color.gray.opacity(0.5).gradient)
                        .cornerRadius(4)
                }
                if analysis.chronic > 0 {
                    RuleMark(y: .value("Wochenschnitt", analysis.chronic))
                        .lineStyle(StrokeStyle(lineWidth: 1, dash: [4]))
                        .foregroundStyle(.secondary)
                        .annotation(position: .top, alignment: .leading) {
                            Text("Ø Woche").font(.caption2).foregroundStyle(.secondary)
                        }
                }
            }
            .frame(height: 120)
            if let basis {
                Text(basis).font(.caption).foregroundStyle(.secondary)
            }
            if let supplementary {
                Text(supplementary).font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private var symbol: String {
        switch analysis.status {
        case .recovery: "leaf.fill"
        case .normal: "checkmark.circle.fill"
        case .high: "exclamationmark.triangle.fill"
        case nil: "hourglass"
        }
    }

    private var color: Color {
        switch analysis.status {
        case .recovery: .blue
        case .normal: .green
        case .high: .orange
        case nil: .gray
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
                NavigationLink {
                    PerformanceDetailView(report: report, age: age, sessions: sessions)
                } label: {
                    content(report)
                }
                .buttonStyle(.plain)
            } else if let report {
                Card(title: "Performance", icon: "figure.run") {
                    EmptyHint(icon: "chart.line.uptrend.xyaxis", title: "Noch kein Performance Index",
                              message: (PerformanceFactorKind.allCases.compactMap { report.current.missing[$0] }.first ?? "")
                                + " Gebraucht werden mindestens zwei Faktoren mit etwa 3–4 Monaten Verlauf, davon Cardio-Fitness (VO₂max) oder Sprints mit GPS.")
                }
            } else {
                Card(title: "Performance", icon: "figure.run") { ProgressView() }
            }
        }
        .task(id: inputs) { report = await PerformanceIntelligence.compute(inputs) }
    }

    private func content(_ report: PerformanceReport) -> some View {
        Card(title: "Performance", icon: "figure.run") {
            HStack(alignment: .firstTextBaseline) {
                Text(report.current.displayScore.map(String.init) ?? "–")
                    .font(.system(size: 44, weight: .bold, design: .rounded).monospacedDigit())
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
                .foregroundStyle(.tertiary)
        }
    }
}

/// Leistungstests (E40): je Test der letzte vergleichbare Wert mit Veränderung – Details und Erfassung im Hub.
private struct PerformanceTestsCard: View {
    let tests: [PerformanceTest]

    var body: some View {
        let series = TestSeries.make(tests)
        Card(title: "Leistungstests", icon: "stopwatch") {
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

private struct SprintCard: View {
    let best: SprintStore.Best?
    let report: SprintReport?

    var body: some View {
        Card(title: "Sprints", icon: "bolt.fill") {
            if let best {
                HStack(alignment: .firstTextBaseline) {
                    Text(Format.kmh(best.speed))
                        .font(.system(size: 34, weight: .bold, design: .rounded).monospacedDigit())
                    Text("km/h · deine Bestgeschwindigkeit").font(.subheadline).foregroundStyle(.secondary)
                }
                Text("erreicht am \(best.date.formatted(date: .abbreviated, time: .omitted))"
                     + (best.isProvisional ? " · vorläufig, Basis: \(best.sessions) \(best.sessions == 1 ? "Einheit" : "Einheiten") mit GPS" : ""))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if let report {
                    SprintReportView(report: report)
                }
            } else {
                EmptyHint(icon: "location.slash", title: "Noch keine GPS-Geschwindigkeit",
                          message: "Sprintwerte entstehen aus Watch-Aufzeichnungen mit GPS. Einheiten ohne GPS bleiben ohne Sprintwerte – geschätzt wird nichts.")
                    .foregroundStyle(.secondary)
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
            .foregroundStyle(.tertiary)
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

private struct Card<Content: View>: View {
    let title: String
    let icon: String
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label(title.uppercased(), systemImage: icon)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .labelStyle(CardTitleStyle())
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(18)
        .background(Color(.secondarySystemBackground), in: .rect(cornerRadius: 22))
    }
}

/// Symbol in Grün, Titel zurückhaltend – so bleibt der Inhalt die Hauptsache.
private struct CardTitleStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 6) {
            configuration.icon.foregroundStyle(.green)
            configuration.title
        }
    }
}

private struct SectionHeader: View {
    let title: String

    var body: some View {
        Text(title)
            .font(.title3.bold())
            .padding(.top, 12)
    }
}

/// Einheitlicher leerer Zustand: was fehlt und was als Nächstes zu tun ist.
private struct EmptyHint: View {
    let icon: String
    let title: String
    let message: String

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon)
                .font(.title2)
                .foregroundStyle(.secondary)
                .frame(width: 32)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.subheadline.weight(.semibold))
                Text(message).font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

/// Wer spielt – kurz aus dem Profil (E32); ohne Profil der Hinweis, wo es angelegt wird.
private struct ProfileHeader: View {
    let profile: PlayerProfile?

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "person.crop.circle.fill")
                .font(.system(size: 40))
                .foregroundStyle(.green)
            VStack(alignment: .leading, spacing: 2) {
                if let profile, !profile.sanitized().isEmpty {
                    Text(profile.name ?? "Dein Profil").font(.headline)
                    Text(Self.details(profile)).font(.subheadline).foregroundStyle(.secondary)
                } else {
                    Text("Noch kein Profil").font(.headline)
                    Text("Im Tab „Profil“ Position und Referenzwerte eintragen – freiwillig.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private static func details(_ profile: PlayerProfile) -> String {
        let parts = [
            profile.preferredPosition.map { PlayerProfile.positionTitles[$0] ?? $0 },
            profile.strongFoot.map { "Fuß: \($0.title)" },
            profile.team,
        ].compactMap { $0 }
        return parts.isEmpty ? "Profil ohne Fußballangaben" : parts.joined(separator: " · ")
    }
}

struct Stat: View {
    let label: String
    let value: String
    var highlight = false

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value)
                .font(.headline.monospacedDigit())
                .foregroundStyle(highlight ? .green : .primary)
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
