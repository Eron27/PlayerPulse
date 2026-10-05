import Charts
import SwiftUI

/// Alles, was eine Einheiten-Zeile braucht, um ins Detail zu führen (E43) – einmal im Dashboard gebaut.
struct SessionContext {
    let sessions: [ActivitySession]
    /// Persönliche Bestgeschwindigkeit (m/s).
    let best: Double?
    let maxHR: Reference<Double>?
}

/// Eine Einheit als Zeile → Session-Detail.
struct SessionLinkRow: View {
    let session: ActivitySession
    let context: SessionContext
    /// Rechte Spalte, z. B. „Session-RPE 420“ oder „27,4 km/h“.
    var trailing: String?

    var body: some View {
        NavigationLink {
            SessionDetailView(session: session, best: context.best, maxHR: context.maxHR, others: context.sessions)
        } label: {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Label(session.title, systemImage: session.kind.sessionType.symbol).font(.subheadline.weight(.semibold))
                    Text(session.start.formatted(date: .abbreviated, time: .shortened)).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                if let trailing { Text(trailing).font(.subheadline.monospacedDigit()) }
            }
        }
    }
}

// MARK: Bereitschaft

struct ReadinessDetailView: View {
    let context: SessionContext
    let available: ClosedRange<Date>
    let history: HealthHistory
    let wellness: [WellnessEntry]
    let profile: PlayerProfile?
    @State private var showWellness = false

    /// Feste Reihenfolge und Gruppen (Phase 11.1): Jeder Faktor steht immer an derselben Stelle – fehlende inklusive.
    private static let groups: [(title: String, kinds: [RecoveryFactor.Kind])] = [
        ("Über Nacht gemessen · Apple Watch", [.sleep, .restingHR, .hrv]),
        ("Training & eigene Angaben", [.load, .wellness, .feel]),
    ]

    var body: some View {
        let sessions = context.sessions
        let health = history.recent().recovery
        let today = Readiness(sessions: sessions, health: health, wellness: wellness, profile: profile)
        let days = (0..<14).map { offset -> (date: Date, score: Int?) in
            let date = Calendar.current.date(byAdding: .day, value: -offset, to: .now) ?? .now
            return (date, Readiness(sessions: sessions, health: health, wellness: wellness, profile: profile, now: date).score)
        }
        let todayKey = WellnessEntry.dayKey(.now, calendar: Calendar(identifier: .iso8601))
        let todayEntry = wellness.first { $0.day == todayKey }
        List {
            Section {
                if let score = today.score, let status = today.status {
                    // Ein Block statt drei Listenzeilen: Kennzahl, Status, Hinweis gehören zusammen.
                    VStack(alignment: .leading, spacing: 10) {
                        MetricHeader(value: "\(score)", unit: "/ 100", title: "Heute",
                                     subtitle: "\(today.factors.count) von \(RecoveryFactor.Kind.allCases.count) Faktoren mit Daten")
                        ReadinessStatusChip(status: status)
                        Text(today.headline).font(.subheadline)
                    }
                    .padding(.vertical, 4)
                } else {
                    EmptyHint(icon: "hourglass", title: "Noch zu wenig Daten für eine Einschätzung",
                              message: "Es fehlen: \(today.missing.map(\.title).joined(separator: ", ")). Schlaf, Ruhepuls und HRV misst die Apple Watch über Nacht; bewertete Einheiten ergänzen die Belastung.")
                }
            } footer: {
                Text(ScoreExplanation.disclaimer)
            }
            ForEach(Self.groups, id: \.title) { group in
                Section {
                    ForEach(group.kinds, id: \.self) { kind in
                        factorRow(kind, factor: today.factors.first { $0.kind == kind })
                    }
                } header: {
                    Text(group.title)
                } footer: {
                    if group.kinds.contains(.feel) {
                        Text("Wert · Vergleich mit deinem Normalwert. Fehlende Faktoren zählen nie als schlecht – die übrigen werden anteilig gewichtet.")
                    }
                }
            }
            if days.contains(where: { $0.score != nil }) {
                Section("Letzte 14 Tage") {
                    Chart(days.filter { $0.score != nil }, id: \.date) { day in
                        LineMark(x: .value("Tag", day.date, unit: .day), y: .value("Bereitschaft", day.score ?? 0))
                            .foregroundStyle(MetricKind.recovery.color)
                        PointMark(x: .value("Tag", day.date, unit: .day), y: .value("Bereitschaft", day.score ?? 0))
                            .foregroundStyle(MetricKind.recovery.color)
                    }
                    .chartYScale(domain: 0...100)
                    .chartContainer(.regular, label: "Bereitschaft der letzten 14 Tage")
                    if let trend = Readiness.trend(days.map(\.score)) {
                        LabeledContent("Trend", value: trend.title)
                    }
                }
            }
            Section {
                Button(todayEntry == nil ? "Wellness heute eintragen" : "Wellness heute ändern", systemImage: "face.smiling") { showWellness = true }
            } footer: {
                Text("Fünf kurze Fragen (Müdigkeit, Schlafqualität, Muskelkater, Stress, Stimmung) – freiwillig, fließen mit 15 % ein.")
            }
        }
        .navigationTitle("Bereitschaft")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { InfoButton(explanation: Explanations.readiness(today)) }
        .sheet(isPresented: $showWellness) { WellnessSheet(day: todayKey, existing: todayEntry) }
    }

    /// Faktor-Zeile; wo es schon ein Detail mit Verlauf gibt, führt sie dorthin (Wellness: Eintragen weiter unten).
    @ViewBuilder
    private func factorRow(_ kind: RecoveryFactor.Kind, factor: RecoveryFactor?) -> some View {
        let row = ReadinessFactorRow(kind: kind, factor: factor)
        switch kind {
        case .load:
            NavigationLink { LoadDetailView(context: context, available: available) } label: { row }
        case .sleep, .restingHR, .hrv:
            NavigationLink {
                RecoveryFactorDetailView(kind: kind, factor: factor, history: history, sessions: context.sessions, profile: profile)
            } label: { row }
        case .feel:
            NavigationLink { FeedbackDetailView(context: context) } label: { row }
        case .wellness:
            NavigationLink {
                RecoveryFactorDetailView(kind: kind, factor: factor, history: history, sessions: context.sessions, profile: profile,
                                         wellness: wellness)
            } label: { row }
        }
    }
}

/// Schlaf, Ruhepuls, HRV (Phase 11.2) oder Wellness (Phase 11.3) im Detail: Wert, Status und Vergleich aus der bestehenden
/// Bewertung, dazu die Tageswerte der letzten 30 Tage (Apple Health bzw. eigene Wellness-Einträge, Tagesmittel der
/// beantworteten Fragen wie in der Übersicht) – nichts neu berechnet, fehlende Tage bleiben Lücken.
struct RecoveryFactorDetailView: View {
    let kind: RecoveryFactor.Kind
    let factor: RecoveryFactor?
    let history: HealthHistory
    let sessions: [ActivitySession]
    let profile: PlayerProfile?
    var wellness: [WellnessEntry] = []
    @State private var editingWellness = false

    static let days = 30
    /// Darunter ist eine Linie kein Verlauf.
    static let minimumPoints = 3

    var body: some View {
        let start = Calendar.current.date(byAdding: .day, value: -Self.days, to: .now) ?? .distantPast
        let recent = Self.series(kind, history: history, wellness: wellness).filter { $0.date >= start }
        List {
            Section {
                if let factor, let value = factor.value {
                    VStack(alignment: .leading, spacing: 10) {
                        MetricHeader(value: Self.number(kind, value), unit: Self.unit(kind), title: kind.title,
                                     subtitle: Self.period(kind, age: factor.age))
                        RatingChip(rating: factor.rating, title: factor.summary)
                        Text(factor.detail).font(.subheadline)
                    }
                    .padding(.vertical, 4)
                } else {
                    EmptyHint(icon: "hourglass", title: "Heute kein Wert", message: Self.missing(kind))
                }
            } footer: {
                Text(ScoreExplanation.disclaimer)
            }
            Section {
                if recent.count >= Self.minimumPoints {
                    let band = Self.band(kind, sessions: sessions, history: history)
                    Chart {
                        // Normalbereich (P10–P90, 90 Tage) als Band – fertig aus `AthleteBaseline`, nichts neu berechnet.
                        if let band { NormalBand(range: band) }
                        ForEach(recent, id: \.date) { day in
                            LineMark(x: .value("Tag", day.date, unit: .day), y: .value(kind.title, day.value))
                                .foregroundStyle(kind.metric.color)
                            PointMark(x: .value("Tag", day.date, unit: .day), y: .value(kind.title, day.value))
                                .foregroundStyle(kind.metric.color)
                                .symbolSize(20)
                        }
                        if let usual = factor?.usual {
                            RuleMark(y: .value("Vergleichswert", usual))
                                .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
                                .foregroundStyle(Palette.textSecondary) // fest – sonst übernimmt Charts die Serienfarbe
                        }
                    }
                    // Wellness auf der ganzen 1–5-Skala, sonst eng um die Werte (nie bis 0 – Schwankungen blieben flach).
                    .chartYScale(domain: kind == .wellness ? 1...5 : Self.domain(recent))
                    .chartContainer(.large, label: "\(kind.title) der letzten \(Self.days) Tage")
                    LabeledContent("Tage mit Wert", value: "\(recent.count) von \(Self.days)")
                } else {
                    EmptyHint(icon: "chart.xyaxis.line", title: "Nicht genug Daten für einen Verlauf",
                              message: "Erst ab \(Self.minimumPoints) Tagen mit Wert in den letzten \(Self.days) Tagen – fehlende Tage werden nicht geschätzt. "
                                  + (kind == .wellness ? "Wellness entsteht nur aus deinen eigenen Einträgen." : "Trage die Watch über Nacht."))
                }
            } header: {
                Text("Letzte \(Self.days) Tage")
            } footer: {
                if factor?.usual != nil || Self.band(kind, sessions: sessions, history: history) != nil {
                    Text([Self.band(kind, sessions: sessions, history: history) == nil ? nil : "Fläche: dein üblicher Bereich (90 Tage, 10.–90. Perzentil).",
                          factor?.usual == nil ? nil : "Gestrichelt: dein Vergleichswert (Ø), mit dem die Bereitschaft den heutigen Wert vergleicht."]
                        .compactMap { $0 }.joined(separator: " "))
                }
            }
            if kind == .wellness {
                let todayKey = WellnessEntry.dayKey(.now, calendar: Calendar(identifier: .iso8601))
                Section {
                    Button(wellness.contains { $0.day == todayKey } ? "Wellness heute ändern" : "Wellness heute eintragen", systemImage: "face.smiling") {
                        editingWellness = true
                    }
                } footer: {
                    Text("Fünf kurze Fragen (Müdigkeit, Schlafqualität, Muskelkater, Stress, Stimmung) – freiwillig, fließen mit 15 % ein.")
                }
                .sheet(isPresented: $editingWellness) {
                    WellnessSheet(day: todayKey, existing: wellness.first { $0.day == todayKey })
                }
            } else {
                Section {
                    NavigationLink {
                        BaselineDetailView(sessions: sessions, health: history,
                                           references: AthleteReferences(profile: profile, health: history, hidden: HiddenWorkouts.shared.hidden))
                    } label: {
                        Label("Normalwert & üblicher Bereich", systemImage: "waveform.path.ecg")
                    }
                } footer: {
                    Text("Längere Zeiträume und dein üblicher Bereich (10.–90. Perzentil).")
                }
            }
        }
        .navigationTitle(kind.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { InfoButton(explanation: Explanations.readiness(nil)) }
    }

    static func series(_ kind: RecoveryFactor.Kind, history: HealthHistory, wellness: [WellnessEntry] = []) -> [DayValue] {
        switch kind {
        case .sleep: history.sleepHours
        case .restingHR: history.restingHR
        case .hrv: history.hrv
        case .wellness:
            // Tagesmittel der beantworteten Fragen (`WellnessEntry.average`) – Tage ohne Eintrag fehlen, nichts aufgefüllt.
            wellness.compactMap { entry in
                entry.average.flatMap { average in
                    entry.date(calendar: Calendar(identifier: .iso8601)).map { DayValue(date: $0, value: average) }
                }
            }
            .sorted { $0.date < $1.date }
        case .load, .feel: []
        }
    }

    /// Üblicher Bereich (P10–P90, 90 Tage) aus `AthleteBaseline` – nur Darstellung, dieselben Werte wie im Normalwert-Detail.
    static func band(_ kind: RecoveryFactor.Kind, sessions: [ActivitySession], history: HealthHistory) -> ClosedRange<Double>? {
        let baseline = AthleteBaseline(sessions: sessions, health: history, window: .days90)
        let range: AthleteBaseline.Range? = switch kind {
        case .sleep: baseline.sleep
        case .restingHR: baseline.restingHR
        case .hrv: baseline.hrv
        case .load, .wellness, .feel: nil
        }
        guard let range, range.low < range.high else { return nil }
        return range.low...range.high
    }

    /// Eng um die Werte, aber nie bis 0 – sonst wird jede Schwankung flach.
    static func domain(_ values: [DayValue]) -> ClosedRange<Double> {
        let numbers = values.map(\.value)
        guard let low = numbers.min(), let high = numbers.max() else { return 0...1 }
        let pad = max((high - low) * 0.15, 0.5)
        return (low - pad)...(high + pad)
    }

    static func number(_ kind: RecoveryFactor.Kind, _ value: Double) -> String {
        kind == .sleep || kind == .wellness ? value.formatted(.number.precision(.fractionLength(1))) : "\(Int(value.rounded()))"
    }

    static func unit(_ kind: RecoveryFactor.Kind) -> String? {
        switch kind {
        case .sleep: "h"
        case .restingHR: "bpm"
        case .hrv: "ms"
        case .wellness: "von 5"
        case .load, .feel: nil
        }
    }

    /// Welcher Zeitraum der angezeigte Wert ist – wie in der Bewertung (HRV: Mittel der letzten 3 Tage).
    static func period(_ kind: RecoveryFactor.Kind, age: Int) -> String {
        switch kind {
        case .sleep: age == 0 ? "letzte Nacht" : "Nacht auf gestern"
        case .hrv: "Ø der letzten 3 Tage"
        default: age == 0 ? "heute" : "gestern"
        }
    }

    /// Warum die Bewertung heute keinen Wert hat – dieselben Bedingungen wie in `Readiness`.
    static func missing(_ kind: RecoveryFactor.Kind) -> String {
        switch kind {
        case .sleep: "Kein Schlaf von letzter Nacht oder der Nacht davor in Apple Health – fehlende Nächte werden nicht geschätzt."
        case .restingHR: "Kein Ruhepuls von heute oder gestern – oder noch kein Vergleichswert (7 Tage oder Profilwert)."
        case .hrv: "Für HRV braucht die Bereitschaft mindestens 2 Werte der letzten 3 Tage und 7 Vergleichstage."
        case .wellness: "Heute und gestern noch nicht eingetragen – fünf kurze Fragen, freiwillig."
        case .load, .feel: "Heute kein Wert."
        }
    }
}

/// Ein Bereitschaftsfaktor: Symbol, Name, Status – darunter Wert und Vergleich mit dem eigenen Normalwert (Text aus der
/// bestehenden Bewertung, nichts neu berechnet). Fehlt er heute, steht er trotzdem an seinem Platz.
struct ReadinessFactorRow: View {
    let kind: RecoveryFactor.Kind
    let factor: RecoveryFactor?

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: Self.symbol(kind))
                .foregroundStyle(factor == nil ? Palette.textSecondary : kind.metric.color)
                .frame(width: 24)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline) {
                    Text(kind.title).font(.subheadline.weight(.semibold))
                    Spacer(minLength: 8)
                    if let factor {
                        RatingChip(rating: factor.rating, title: factor.summary)
                    } else {
                        StatusChip(title: "fehlt heute", symbol: "minus.circle")
                    }
                }
                Text(factor?.detail ?? "Heute kein Wert – zählt nicht als schlecht.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
    }

    static func symbol(_ kind: RecoveryFactor.Kind) -> String {
        switch kind {
        case .load: "chart.bar.fill"
        case .sleep: "bed.double.fill"
        case .restingHR: "heart.fill"
        case .hrv: "waveform.path.ecg"
        case .wellness: "face.smiling"
        case .feel: "hand.raised.fill"
        }
    }
}

/// Welche Messgrößenfarbe ein Bereitschaftsfaktor trägt (nur Darstellung).
extension RecoveryFactor.Kind {
    var metric: MetricKind {
        switch self {
        case .load: .load
        case .sleep, .hrv: .recovery
        case .restingHR: .heartRate
        case .wellness, .feel: .wellness
        }
    }
}

/// Bereitschaft → Statusstufe und Symbol – eine Stelle für Chip und Hero (nur Darstellung).
extension Readiness.Status {
    var level: StatusLevel {
        switch self {
        case .good: .good
        case .moderate: .moderate
        case .low: .attention
        }
    }

    var symbol: String {
        switch self {
        case .good: "checkmark.circle.fill"
        case .moderate: "minus.circle.fill"
        case .low: "exclamationmark.triangle.fill"
        }
    }
}

struct ReadinessStatusChip: View {
    let status: Readiness.Status

    var body: some View {
        StatusChip(status: status.level, title: status.title, symbol: status.symbol)
    }
}

private struct RatingChip: View {
    let rating: RecoveryFactor.Rating
    let title: String

    var body: some View {
        switch rating {
        case .good: StatusChip(status: .good, title: title, symbol: "checkmark")
        case .normal: StatusChip(status: .moderate, title: title, symbol: "minus")
        case .attention: StatusChip(status: .attention, title: title, symbol: "exclamationmark")
        }
    }
}

// MARK: Belastung

struct LoadStatusChip: View {
    let status: LoadAnalysis.Status?

    var body: some View {
        switch status {
        case .recovery: StatusChip(status: .info, title: "Erholung", symbol: "leaf.fill")
        case .normal: StatusChip(status: .good, title: "Normal", symbol: "checkmark.circle.fill")
        case .high: StatusChip(status: .attention, title: "Hohe Belastung", symbol: "exclamationmark.triangle.fill")
        case nil: StatusChip(title: "Noch kein Status", symbol: "hourglass")
        }
    }
}

struct LoadDetailView: View {
    let context: SessionContext
    let available: ClosedRange<Date>
    @State private var range = HistoryRange.window(.days90)

    private static let weekLabels = ["vor 3 Wo.", "vor 2 Wo.", "vor 1 Wo.", "7 Tage"]

    var body: some View {
        let load = FootballLoad(sessions: context.sessions)
        let week = WeekSummary(sessions: context.sessions)
        List {
            if let analysis = load.shown {
                Section {
                    MetricHeader(value: Format.load(analysis.acute), title: analysis.metric.title, subtitle: "letzte 7 Tage (rollierend)")
                    ChipRow {
                        LoadStatusChip(status: analysis.status)
                        if analysis.isProvisional { StatusChip(title: "vorläufig", symbol: "hourglass") }
                    }
                    StatRow {
                        Stat(label: "Ø Woche", value: analysis.chronic > 0 ? Format.load(analysis.chronic) : "–")
                        Stat(label: "7 Tage davor", value: Format.load(analysis.previous))
                        Stat(label: "Veränderung", value: analysis.change.map { Int(($0 * 100).rounded()).formatted(.number.sign(strategy: .always())) + " %" } ?? "–")
                    }
                    Text(analysis.explanation).font(.subheadline).foregroundStyle(.secondary)
                    Chart(Array(analysis.weeklyLoads.enumerated()), id: \.offset) { index, value in
                        BarMark(x: .value("Woche", Self.weekLabels[index]), y: .value(analysis.metric.title, value))
                            .foregroundStyle(ChartTone.bar(.load, current: index == 3))
                            .cornerRadius(4)
                    }
                    .chartContainer(.regular, label: "Belastung der letzten 4 Wochen")
                } footer: {
                    Text([load.basis, load.supplementaryText].compactMap { $0 }.joined(separator: "\n"))
                }
                if analysis.acuteByType.count > 1 && analysis.metric != .minutes {
                    Section("Davon (7 Tage)") {
                        ForEach(SessionType.allCases.filter { analysis.acuteByType[$0] != nil }, id: \.self) { type in
                            LabeledContent(type.title, value: Format.load(analysis.acuteByType[type]))
                        }
                    }
                }
                Section {
                    RangePicker(range: $range, available: available)
                    let weeks = LoadHistory.weekly(context.sessions.filter { $0.kind.isFootball || analysis.metric != .sessionRPE }
                                                       .compactMap { $0.load(analysis.metric) },
                                                   in: range.interval())
                    if weeks.isEmpty {
                        Text("Keine Einheiten in diesem Zeitraum.").foregroundStyle(.secondary)
                    } else {
                        Chart(weeks, id: \.start) { week in
                            BarMark(x: .value("Woche", week.start, unit: .weekOfYear), y: .value(analysis.metric.title, week.load))
                                .foregroundStyle(MetricKind.load.color)
                        }
                        .chartContainer(.large, label: "\(analysis.metric.title) je Woche, \(range.title)")
                    }
                } header: {
                    Text("Verlauf je Woche")
                } footer: {
                    Text("Immer dieselbe Messgröße wie oben (\(analysis.metric.title)) – nie gemischt.")
                }
            } else {
                Section {
                    EmptyHint(icon: "chart.bar", title: "Noch keine Belastung erfasst",
                              message: "Fußball-Hauptbelastung ist die Session-RPE: Bewerte nach jeder Einheit, wie anstrengend sie war (RPE × Minuten).")
                }
            }
            Section("Kalenderwoche (Mo–So) · alle Workouts") {
                StatRow {
                    Stat(label: "Einheiten", value: "\(week.sessions)")
                    Stat(label: "Zeit", value: Format.minutes(week.duration))
                    Stat(label: "Distanz", value: Format.km(week.distance))
                }
                WeekChart(week: week)
            }
            let recent = context.sessions.filter { $0.start >= Calendar.current.date(byAdding: .day, value: -LoadAnalysis.days, to: .now) ?? .distantPast }
            if !recent.isEmpty {
                Section("Einheiten der letzten \(LoadAnalysis.days) Tage") {
                    ForEach(recent.reversed()) { session in
                        SessionLinkRow(session: session, context: context, trailing: Self.trailing(session))
                    }
                }
            }
        }
        .navigationTitle("Belastung")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { InfoButton(explanation: Explanations.load(load)) }
    }

    private static func trailing(_ session: ActivitySession) -> String? {
        if let rpe = session.load(.sessionRPE) { return "S-RPE \(Format.load(rpe.load))" }
        if let hr = session.heartRate?.load { return "HF \(Format.load(hr))" }
        return session.minutes.map { "\(Int($0)) min" }
    }
}

struct WeekChart: View {
    let week: WeekSummary

    var body: some View {
        Chart(week.days, id: \.date) { day in
            BarMark(x: .value("Tag", day.date, unit: .day), y: .value("Minuten", day.minutes))
                .foregroundStyle(MetricKind.load.color)
                .cornerRadius(4)
        }
        .chartXAxis {
            AxisMarks(values: .stride(by: .day)) { _ in
                AxisValueLabel(format: .dateTime.weekday(.narrow), centered: true)
            }
        }
        .chartContainer(.medium, label: "Trainingsminuten je Tag dieser Kalenderwoche")
    }
}

// MARK: Sprints

struct SprintDetailView: View {
    let context: SessionContext
    let available: ClosedRange<Date>
    @State private var range = HistoryRange.window(.all)

    var body: some View {
        let best = SprintStore.shared.best(sessions: context.sessions)
        let measured = context.sessions.filter { $0.kind.isFootball && range.contains($0.start) }.compactMap { session -> (session: ActivitySession, speed: Double, accuracy: Double?)? in
            guard let id = session.workoutID, let entry = SprintStore.shared.current(id), let speed = entry.maxSpeed else { return nil }
            return (session, speed, entry.medianAccuracy)
        }
        List {
            Section {
                if let best {
                    VStack(alignment: .leading, spacing: 10) {
                        MetricHeader(value: Format.kmh(best.speed), unit: "km/h", title: "Bestgeschwindigkeit",
                                     subtitle: "erreicht am \(best.date.formatted(date: .abbreviated, time: .omitted)) · alle Einheiten mit GPS")
                        if best.isProvisional {
                            StatusChip(title: "vorläufig · Basis \(best.sessions) \(best.sessions == 1 ? "Einheit" : "Einheiten") mit GPS", symbol: "hourglass")
                        }
                    }
                    .padding(.vertical, 4)
                } else {
                    EmptyHint(icon: "location.slash", title: "Noch keine GPS-Geschwindigkeit", message: UserMessage.noGPS)
                }
            } footer: {
                Text("Nur deine eigenen Werte aus der Watch-GPS-Route – keine Profivergleiche.")
            }
            if let report = SprintStore.shared.latest {
                Section("Letzte Einheit mit GPS") { SprintReportView(report: report) }
            }
            Section {
                RangePicker(range: $range, available: available)
                if measured.isEmpty {
                    Text("Keine Fußball-Einheit mit GPS-Geschwindigkeit in diesem Zeitraum.").foregroundStyle(.secondary)
                } else {
                    Chart(measured, id: \.session.id) { item in
                        PointMark(x: .value("Datum", item.session.start), y: .value("km/h", item.speed * 3.6))
                            .foregroundStyle((item.accuracy ?? .infinity) <= RouteQuality.limitedAccuracy ? MetricKind.speed.color : Palette.chartHistory)
                            .symbol((item.accuracy ?? .infinity) <= RouteQuality.limitedAccuracy ? .circle : .triangle)
                    }
                    .chartContainer(.large, label: "Höchstgeschwindigkeit je Einheit, \(range.title)")
                }
            } header: {
                Text("Höchstgeschwindigkeit je Einheit")
            } footer: {
                Text("Kreis: gute GPS-Qualität (Genauigkeit bis 15 m) · Dreieck: eingeschränkt – mit Vorsicht lesen.")
            }
            if !measured.isEmpty {
                Section("Einheiten") {
                    ForEach(measured.reversed(), id: \.session.id) { item in
                        SessionLinkRow(session: item.session, context: context, trailing: "\(Format.kmh(item.speed)) km/h")
                    }
                }
            }
        }
        .navigationTitle("Sprints")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            InfoButton(explanation: Explanations.sprint)
            InfoButton(explanation: Explanations.gpsQuality)
        }
    }
}

// MARK: Normalwert

struct BaselineDetailView: View {
    let sessions: [ActivitySession]
    let health: HealthHistory
    let references: AthleteReferences
    @State private var range = HistoryRange.window(.days90)

    var body: some View {
        let available = RangePicker.available(sessions: sessions, health: health)
        let baseline: AthleteBaseline = switch range {
        case .window(let window): AthleteBaseline(sessions: sessions, health: health, window: window)
        case .custom(let start, let end): AthleteBaseline(sessions: sessions, health: health, from: start, through: end)
        }
        List {
            Section {
                // Was ist für dich normal? Hauptwert: Trainingszeit pro Woche im gewählten Zeitraum.
                MetricHeader(value: baseline.minutesPerWeek.map { "\(Int($0.rounded()))" } ?? "–", unit: "min/Woche",
                             title: "Training pro Woche", subtitle: "\(range.title) · Basis \(baseline.coveredDays) Tage mit Daten")
                    .padding(.vertical, 4)
                RangePicker(range: $range, available: available)
            } footer: {
                Text("Eigener Zeitraum: nur zwischen deinen ersten Daten und heute wählbar.")
            }
            if baseline.coveredDays == 0 {
                Section {
                    EmptyHint(icon: "calendar.badge.exclamationmark", title: "Keine Daten in diesem Zeitraum",
                              message: "Wähle einen längeren Zeitraum – oder trage die Watch über Nacht, damit Schlaf, Ruhepuls und HRV entstehen.")
                }
            } else {
                Section("Training") {
                    LabeledContent("Einheiten", value: "\(baseline.sessions)")
                    LabeledContent("Einheiten/Woche", value: baseline.sessionsPerWeek.map(Self.decimal) ?? "–")
                    LabeledContent("Minuten/Woche", value: baseline.minutesPerWeek.map { "\(Int($0.rounded()))" } ?? "–")
                    LabeledContent("Ø Dauer", value: baseline.averageSessionMinutes.map { "\(Int($0.rounded())) min" } ?? "–")
                    ForEach(HistoricalWorkout.Sport.allCases, id: \.self) { sport in
                        if let count = baseline.sessionsBySport[sport] { LabeledContent(sport.title, value: "\(count)") }
                    }
                    if baseline.months.count > 1 {
                        Chart(baseline.months, id: \.month) { month in
                            BarMark(x: .value("Monat", month.month, unit: .month), y: .value("Minuten", month.minutes))
                                .foregroundStyle(MetricKind.load.color)
                        }
                        .chartContainer(.medium, label: "Trainingsminuten je Monat")
                    }
                }
                Section {
                    LabeledContent("Schlaf", value: baseline.sleep.map { "Ø \(Self.decimal($0.mean)) h (\(Self.decimal($0.low))–\(Self.decimal($0.high)))" } ?? "–")
                    LabeledContent("Ruhepuls", value: baseline.restingHR.map { "Ø \(Int($0.mean.rounded())) bpm (\(Int($0.low.rounded()))–\(Int($0.high.rounded())))" } ?? "–")
                    LabeledContent("HRV", value: baseline.hrv.map { "Ø \(Int($0.mean.rounded())) ms" } ?? "–")
                    LabeledContent("Aktivität", value: baseline.exerciseMinutes.map { "Ø \(Int($0.mean.rounded())) min/Tag" } ?? "–")
                    if let vo2 = baseline.vo2maxLatest {
                        LabeledContent("VO₂max", value: Self.decimal(vo2.value) + (baseline.vo2maxChange.map { " (\($0 >= 0 ? "+" : "−")\(Self.decimal(abs($0))))" } ?? ""))
                    }
                } header: {
                    Text("Erholung & Fitness")
                } footer: {
                    Text("In Klammern dein üblicher Bereich (10.–90. Perzentil) – erst ab 7 Tagen mit Werten. Basis: \(baseline.coveredDays) Tage, fehlende Tage zählen nicht.")
                }
                Section("Referenzwerte") {
                    LabeledContent("HFmax", value: references.maxHR.map { "\(Int($0.value.rounded())) bpm (\($0.source.title))" } ?? "–")
                }
            }
        }
        .navigationTitle("Dein Normalwert")
        .navigationBarTitleDisplayMode(.inline)
    }

    private static func decimal(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(1)))
    }
}

// MARK: RPE

struct FeedbackDetailView: View {
    let context: SessionContext

    var body: some View {
        let start = Calendar.current.date(byAdding: .day, value: -FeedbackSummary.days, to: .now) ?? .distantPast
        let football = context.sessions.filter { $0.kind.isFootball && $0.start >= start && $0.start <= .now }
        let rated = football.filter { $0.rating != nil }
        // Dieselbe Rechnung wie die Karte „Eigene Einschätzung“ (FeedbackSummary, 28 Tage).
        let summary = FeedbackSummary(context.sessions.compactMap { FeedbackStore.shared.feedback[$0.id] })
        List {
            if let average = summary.average {
                Section {
                    MetricHeader(value: average.formatted(.number.precision(.fractionLength(1))), unit: "/ 10", title: "Ø RPE",
                                 subtitle: "\(summary.recent.count) \(summary.recent.count == 1 ? "Bewertung" : "Bewertungen") in \(FeedbackSummary.days) Tagen")
                        .padding(.vertical, 4)
                }
            }
            Section {
                if rated.isEmpty {
                    EmptyHint(icon: "hand.raised", title: "Noch keine Bewertungen in 28 Tagen",
                              message: "Nach dem Training fragt die Uhr nach deiner Einschätzung. Hier kannst du jede Einheit nachträglich bewerten.")
                } else {
                    Chart(rated, id: \.id) { session in
                        PointMark(x: .value("Datum", session.start), y: .value("RPE", session.rating?.rpe ?? 0))
                            .foregroundStyle(MetricKind.wellness.color) // RPE
                    }
                    .chartYScale(domain: 1...10)
                    .chartContainer(.regular, label: "RPE der Einheiten der letzten 28 Tage")
                }
            } footer: {
                Text("\(rated.count) von \(football.count) Fußballeinheiten bewertet (28 Tage).")
            }
            let unrated = football.filter { $0.rating == nil }
            if !unrated.isEmpty {
                Section {
                    ForEach(unrated.reversed()) { SessionLinkRow(session: $0, context: context, trailing: "bewerten") }
                } header: {
                    Text("Noch ohne Bewertung")
                } footer: {
                    Text("Im Detail einer Einheit über „Ergänzen“ bewerten. Ohne Bewertung fehlt die Session-RPE – sie wird nie geschätzt.")
                }
            }
            if !rated.isEmpty {
                Section("Bewertet") {
                    ForEach(rated.reversed()) { session in
                        SessionLinkRow(session: session, context: context, trailing: session.rating.map { "RPE \($0.rpe)" })
                    }
                }
            }
        }
        .navigationTitle("Eigene Einschätzung")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { InfoButton(explanation: Explanations.rpe) }
    }
}
