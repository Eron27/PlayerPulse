import Charts
import SwiftUI

struct DashboardView: View {
    let store: TrainingStore
    let health: HealthHistoryStore

    var body: some View {
        NavigationStack {
            TrainingsContainer(store: store) {
                ScrollView {
                    let week = WeekSummary(store.trainings)
                    VStack(spacing: 16) {
                        let matches = Array(MatchStore.shared.matches.values)
                        let recent = health.history.including(matches).recent()
                        ReadinessCard(trainings: store.trainings, ratings: FeedbackStore.shared.feedback, health: recent.recovery,
                                      wellness: Array(WellnessStore.shared.entries.values), matches: matches,
                                      history: recent.workouts)
                        StatusCard(analysis: LoadAnalysis(store.trainings))
                        if let last = store.trainings.first {
                            LastTrainingCard(training: last)
                        }
                        // Nur Bewertungen, deren Workout noch in Apple Health existiert.
                        FeedbackCard(summary: FeedbackSummary(store.trainings.compactMap { FeedbackStore.shared.feedback[$0.id] }))
                        WeekCard(week: week)
                        if health.isLoaded {
                            BaselineCard(history: health.history.including(Array(MatchStore.shared.matches.values)))
                        }
                    }
                    .padding()
                }
            }
            .navigationTitle("PlayerPulse")
        }
    }
}

private struct LastTrainingCard: View {
    let training: Training

    var body: some View {
        Card(title: "Letztes Training") {
            VStack(alignment: .leading, spacing: 2) {
                Label(training.type.title, systemImage: training.type.symbol).font(.title2.bold())
                Text(training.date.formatted(date: .complete, time: .shortened))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            Grid(alignment: .leading, verticalSpacing: 12) {
                GridRow {
                    Stat(label: "Dauer", value: Format.minutes(training.duration))
                    Stat(label: "Distanz", value: Format.km(training.distance))
                    Stat(label: "Kalorien", value: "\(Int(training.energy)) kcal")
                }
                GridRow {
                    Stat(label: "Ø HF", value: Format.bpm(training.averageHR))
                    Stat(label: "Max HF", value: Format.bpm(training.maxHR))
                    Stat(label: "Belastung", value: Format.load(training.load), highlight: true)
                }
            }
        }
    }
}

private struct FeedbackCard: View {
    let summary: FeedbackSummary

    var body: some View {
        Card(title: "Eigene Einschätzung") {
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
                Text("Noch keine Bewertungen. Nach dem Training fragt die Uhr: „Wie anstrengend war diese Einheit?“")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

private struct WeekCard: View {
    let week: WeekSummary

    var body: some View {
        Card(title: "Diese Woche") {
            Grid(alignment: .leading) {
                GridRow {
                    Stat(label: "Einheiten", value: "\(week.sessions)")
                    Stat(label: "Zeit", value: Format.minutes(week.duration))
                    Stat(label: "Distanz", value: Format.km(week.distance))
                }
            }
            Chart(week.days, id: \.date) { day in
                BarMark(x: .value("Tag", day.date, unit: .day), y: .value("Belastung", day.load))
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
}

private struct ReadinessCard: View {
    let trainings: [Training]
    let ratings: [UUID: TrainingFeedback]
    let health: RecoveryData
    let wellness: [WellnessEntry]
    let matches: [MatchRecord]
    let history: [HistoricalWorkout]
    @State private var showWellness = false

    var body: some View {
        let today = Readiness(trainings: trainings, ratings: ratings, health: health, wellness: wellness, matches: matches, history: history)
        // Trend: dieselbe Rechnung für die letzten 7 Tage, jeweils nur mit den Daten bis zu diesem Tag.
        let trend = Readiness.trend((0..<7).map { offset in
            Readiness(trainings: trainings, ratings: ratings, health: health, wellness: wellness, matches: matches, history: history,
                      now: Calendar.current.date(byAdding: .day, value: -offset, to: .now)!).score
        })
        let todayKey = WellnessEntry.dayKey(.now, calendar: Calendar(identifier: .iso8601))
        let todayEntry = wellness.first { $0.day == todayKey }
        Card(title: "Bereitschaft") {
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
                Text("Noch zu wenig Daten für eine Einschätzung.").font(.subheadline)
                Text("Es fehlen: \(today.missing.map(\.title).joined(separator: ", ")). Schlaf, Ruhepuls und HRV misst die Apple Watch; bewertete Einheiten ergänzen die Belastung.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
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
    let history: HealthHistory
    @State private var window = BaselineWindow.days90

    var body: some View {
        let baseline = AthleteBaseline(history: history, window: window)
        Card(title: "Dein Normalwert") {
            Picker("Zeitraum", selection: $window) {
                ForEach(BaselineWindow.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            if baseline.coveredDays == 0 {
                Text("Noch keine Daten in Apple Health für diesen Zeitraum.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            } else {
                if let comparison = WeekComparison.current(history: history) {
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
                Text("Basis: \(baseline.coveredDays) Tage Apple-Health-Daten · fehlende Tage zählen nicht")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
        }
    }

    private nonisolated static func decimal(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(1)))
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

private struct StatusCard: View {
    let analysis: LoadAnalysis

    private static let weekLabels = ["vor 3 Wo.", "vor 2 Wo.", "vor 1 Wo.", "7 Tage"]

    var body: some View {
        Card(title: "Belastungsstatus") {
            HStack(spacing: 12) {
                Image(systemName: symbol)
                    .font(.title)
                    .foregroundStyle(color)
                VStack(alignment: .leading) {
                    Text(analysis.status?.title ?? "Noch kein Status").font(.title2.bold())
                    if analysis.isProvisional {
                        Text("vorläufig").font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            Grid(alignment: .leading) {
                GridRow {
                    Stat(label: "Letzte 7 Tage", value: Format.load(analysis.acute), highlight: true)
                    Stat(label: "7 Tage davor", value: Format.load(analysis.previous))
                    Stat(label: "Veränderung", value: analysis.change.map { Int(($0 * 100).rounded()).formatted(.number.sign(strategy: .always())) + " %" } ?? "–")
                }
            }
            if analysis.acuteByType.count > 1 {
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
                    BarMark(x: .value("Woche", Self.weekLabels[index]), y: .value("Belastung", load))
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

private struct Card<Content: View>: View {
    let title: String
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title.uppercased())
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding()
        .background(Color(.secondarySystemBackground), in: .rect(cornerRadius: 20))
    }
}

private struct Stat: View {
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
