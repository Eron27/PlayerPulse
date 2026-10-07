import Charts
import SwiftUI

/// Alles, was eine Einheiten-Zeile braucht, um ins Detail zu führen (E43) – einmal im Dashboard gebaut.
struct SessionContext {
    let sessions: [ActivitySession]
    /// Persönliche Bestgeschwindigkeit und Sprintbasis.
    let best: SprintStore.Best?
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

// MARK: Tagesform

/// Kennung eines geladenen Health-Stands für Zwischenspeicher (Phase 12.9): ändert sich, sobald neue Werte ankommen.
nonisolated struct HealthStamp: Equatable {
    let counts: [Int]
    let latest: [Date?]

    init(_ history: HealthHistory) {
        counts = [history.sleepHours.count, history.restingHR.count, history.hrv.count, history.workouts.count]
        latest = [history.sleepHours.last?.date, history.restingHR.last?.date, history.hrv.last?.date, history.workouts.last?.start]
    }
}

/// Tagesform (Phase 12.3, E52): Hero mit Status, Zahl, Zeitraum und Einordnung – darunter die sechs Faktoren als
/// Kacheln in zwei Gruppen (über Nacht · Training & eigene Angaben), je mit Wert, Status, Vergleich und – wo es eine
/// Tagesreihe gibt – 7-Tage-Mini-Verlauf. Danach die letzten 14 Tage und Wellness. Rechnung wie bisher.
struct ReadinessDetailView: View {
    let context: SessionContext
    let available: ClosedRange<Date>
    let history: HealthHistory
    let wellness: [WellnessEntry]
    let profile: PlayerProfile?
    @State private var showWellness = false
    /// Zwischenspeicher des 14-Tage-Verlaufs (Phase 12.9) – leer bis zur ersten Rechnung, dann nur bei neuen Eingaben neu.
    @State private var recentDays: [(date: Date, score: Int?)] = []
    @Environment(\.dynamicTypeSize) private var typeSize

    /// Feste Reihenfolge und Gruppen (Phase 11.1): Jeder Faktor steht immer an derselben Stelle – fehlende inklusive.
    private static let groups: [(title: String, kinds: [RecoveryFactor.Kind])] = [
        (String(localized: "Über Nacht gemessen"), [.sleep, .restingHR, .hrv]),
        (String(localized: "Training & eigene Angaben"), [.load, .wellness, .feel]),
    ]

    var body: some View {
        let sessions = context.sessions
        let health = history.recent().recovery
        let today = Readiness(sessions: sessions, health: health, wellness: wellness, profile: profile)
        let days = recentDays
        // Ein Normalwert für alle Kacheln statt einer Rechnung je Kachel (Phase 12.9).
        let baseline = RecoveryFactor.Kind.allCases.contains(where: RecoveryFactorDetailView.hasBand)
            ? AthleteBaseline(sessions: sessions, health: history, window: .days90) : nil
        let todayKey = WellnessEntry.dayKey(.now, calendar: Calendar(identifier: .iso8601))
        let todayEntry = wellness.first { $0.day == todayKey }
        let columns = Array(repeating: GridItem(.flexible(), spacing: Spacing.s, alignment: .top), count: typeSize.isAccessibilitySize ? 1 : 2)
        ScrollView {
            VStack(alignment: .leading, spacing: Spacing.m) {
                Card(title: String(localized: "Tagesform"), icon: "heart.text.square.fill", style: .hero, tint: MetricKind.recovery.color, context: String(localized: "heute")) {
                    if let score = today.score, let status = today.status {
                        HStack(alignment: .firstTextBaseline, spacing: Spacing.xs) {
                            Image(systemName: status.symbol).foregroundStyle(status.level.color).accessibilityHidden(true)
                            Text(status.title).font(.ppMetric)
                        }
                        .accessibilityElement(children: .combine)
                        Text("\(score) / 100 · Trend 7 Tage: \(Readiness.trend(days.prefix(7).map(\.score))?.title ?? "–") · \(today.factors.count) von \(RecoveryFactor.Kind.allCases.count) Faktoren mit Daten")
                            .font(.ppFootnote.monospacedDigit())
                            .foregroundStyle(Palette.textSecondary)
                        Text(today.headline).font(.ppSecondary)
                    } else {
                        EmptyHint(.notEnoughPersonalData, title: String(localized: "Noch zu wenig Daten für eine Einschätzung"),
                                  message: String(localized: "Es fehlen: \(today.missing.map(\.title).joined(separator: ", ")). Schlaf, Ruhepuls und HRV misst die Apple Watch über Nacht; bewertete Einheiten ergänzen die Belastung."))
                    }
                }
                ForEach(Self.groups, id: \.title) { group in
                    VStack(alignment: .leading, spacing: Spacing.s) {
                        SectionHeader(title: group.title)
                        LazyVGrid(columns: columns, spacing: Spacing.s) {
                            ForEach(group.kinds, id: \.self) { kind in
                                factorTile(kind, factor: today.factors.first { $0.kind == kind }, baseline: baseline)
                            }
                        }
                    }
                }
                if days.contains(where: { $0.score != nil }) {
                    Card(title: String(localized: "Letzte 14 Tage"), icon: "chart.xyaxis.line", tint: MetricKind.recovery.color) {
                        Chart(days.filter { $0.score != nil }, id: \.date) { day in
                            LineMark(x: .value(String(localized: "Tag"), day.date, unit: .day), y: .value(String(localized: "Tagesform"), day.score ?? 0))
                                .foregroundStyle(MetricKind.recovery.color)
                            PointMark(x: .value(String(localized: "Tag"), day.date, unit: .day), y: .value(String(localized: "Tagesform"), day.score ?? 0))
                                .foregroundStyle(MetricKind.recovery.color)
                        }
                        .chartYScale(domain: 0...100)
                        .chartContainer(.regular, label: String(localized: "Tagesform der letzten 14 Tage"))
                        if let trend = Readiness.trend(days.map(\.score)) {
                            Text("Trend 14 Tage: \(trend.title)").font(.ppFootnote).foregroundStyle(Palette.textSecondary)
                        }
                    }
                }
                Card(title: String(localized: "Wellness"), icon: "face.smiling", tint: MetricKind.wellness.color) {
                    Button { showWellness = true } label: {
                        Label(todayEntry == nil ? String(localized: "Wellness heute eintragen") : String(localized: "Wellness heute ändern"), systemImage: "face.smiling")
                            .frame(minHeight: TouchTarget.minimum)
                    }
                    .buttonStyle(.bordered)
                    .tint(Palette.brand)
                    Text("Fünf kurze Fragen (Müdigkeit, Schlafqualität, Muskelkater, Stress, Stimmung) – freiwillig, fließen mit 15 % ein.")
                        .font(.ppFootnote)
                        .foregroundStyle(Palette.textSecondary)
                }
            }
            .padding(Spacing.m)
        }
        .background(Palette.background)
        .navigationTitle("Tagesform")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            // Phase 12.6: nur bereits angezeigte Werte als Kontext – nichts neu berechnet.
            InfoButton(explanation: Explanations.readiness(today), context: MetricContext(
                value: today.score.map { String(localized: "\($0) / 100 · heute") },
                status: today.status?.title,
                usual: Readiness.trend(days.prefix(7).map(\.score)).map { String(localized: "Trend der letzten 7 Tage \($0.title)") },
                caution: today.missing.isEmpty ? nil : String(localized: "\(today.factors.count) von \(RecoveryFactor.Kind.allCases.count) Faktoren mit Daten")))
        }
        .sheet(isPresented: $showWellness) { WellnessSheet(day: todayKey, existing: todayEntry) }
        // 14-Tage-Verlauf (14 Tagesform-Rechnungen) nur neu, wenn sich die Eingaben ändern – nicht bei jedem Zeichnen.
        .task(id: DaysKey(sessions: context.sessions, wellness: wellness, profile: profile, health: HealthStamp(history))) {
            recentDays = Self.days(sessions: context.sessions, health: history.recent().recovery, wellness: wellness, profile: profile)
        }
    }

    /// Tagesform der letzten 14 Tage, jeweils nur mit den Daten bis zu diesem Tag – unverändert dieselbe Rechnung.
    static func days(sessions: [ActivitySession], health: RecoveryData, wellness: [WellnessEntry],
                     profile: PlayerProfile?) -> [(date: Date, score: Int?)] {
        (0..<14).map { offset -> (date: Date, score: Int?) in
            let date = Calendar.current.date(byAdding: .day, value: -offset, to: .now) ?? .now
            return (date, Readiness(sessions: sessions, health: health, wellness: wellness, profile: profile, now: date).score)
        }
    }

    private struct DaysKey: Equatable {
        let sessions: [ActivitySession]
        let wellness: [WellnessEntry]
        let profile: PlayerProfile?
        let health: HealthStamp
    }

    /// Kachel → bestehendes Detail: Belastung, Faktor-Detail (Schlaf/Ruhepuls/HRV/Wellness), RPE.
    @ViewBuilder
    private func factorTile(_ kind: RecoveryFactor.Kind, factor: RecoveryFactor?, baseline: AthleteBaseline?) -> some View {
        let series = RecoveryFactorDetailView.series(kind, history: history, wellness: wellness)
        let tile = ReadinessFactorTile(kind: kind, factor: factor, lastDays: MiniTrend.lastDays(series),
                                       band: baseline.flatMap { RecoveryFactorDetailView.band(kind, baseline: $0) })
        switch kind {
        case .load:
            tile.cardLink { LoadDetailView(context: context, available: available) }
        case .sleep, .restingHR, .hrv, .wellness:
            tile.cardLink {
                RecoveryFactorDetailView(kind: kind, factor: factor, history: history, sessions: context.sessions, profile: profile,
                                         wellness: wellness)
            }
        case .feel:
            tile.cardLink { FeedbackDetailView(context: context) }
        }
    }
}

/// Ein Tagesform-Faktor als Kachel (Phase 12.3): Wert (wo es eine Einheit gibt), Status, Vergleich aus der bestehenden
/// Bewertung und – nur bei echter Tagesreihe (Schlaf, Ruhepuls, HRV, Wellness) – 7-Tage-Mini-Verlauf. Belastung und
/// Empfinden haben keine Tagesreihe: dort bewusst kein Diagramm. Fehlt der Faktor heute, steht er trotzdem da.
struct ReadinessFactorTile: View {
    let kind: RecoveryFactor.Kind
    let factor: RecoveryFactor?
    /// Tageswerte der letzten 7 Tage (leer = keine Tagesreihe).
    let lastDays: [DayValue]
    var band: ClosedRange<Double>?

    var body: some View {
        Card(title: kind.title, icon: kind.symbol, showsChevron: true, style: .tile, tint: factor == nil ? nil : kind.metric.color) {
            if let factor {
                if let value = factor.value, let unit = RecoveryFactorDetailView.unit(kind) {
                    Text("\(RecoveryFactorDetailView.number(kind, value)) \(unit)").font(.ppMetric)
                }
                RatingChip(rating: factor.rating, title: factor.summary)
                Text(factor.detail).font(.ppFootnote).foregroundStyle(Palette.textSecondary)
            } else {
                StatusChip(title: String(localized: "fehlt heute"), symbol: "minus.circle")
                Text("Zählt nicht als schlecht.").font(.ppFootnote).foregroundStyle(Palette.textSecondary)
            }
            if lastDays.count >= 2 {
                MiniTrend(values: lastDays, band: band, metric: kind.metric, label: kind.title) { value in
                    RecoveryFactorDetailView.number(kind, value) + (RecoveryFactorDetailView.unit(kind).map { " \($0)" } ?? "")
                }
            }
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
                        Text(factor.detail).font(.ppSecondary)
                        // Üblicher Bereich und Vergleichswert – dieselben Werte wie im Diagramm, nichts neu berechnet.
                        let band = Self.band(kind, sessions: sessions, history: history)
                        if band != nil || factor.usual != nil {
                            StatRow {
                                Stat(label: String(localized: "Üblicher Bereich (90 T)"), value: band.map { "\(Self.number(kind, $0.lowerBound))–\(Self.number(kind, $0.upperBound))" + (Self.unit(kind).map { " \($0)" } ?? "") } ?? "–")
                                Stat(label: String(localized: "Vergleichswert (Ø)"), value: factor.usual.map { Self.number(kind, $0) + (Self.unit(kind).map { " \($0)" } ?? "") } ?? "–")
                            }
                        }
                    }
                    .padding(.vertical, 4)
                } else {
                    EmptyHint(.missingToday, title: String(localized: "Heute kein Wert"), message: Self.missing(kind))
                }
            }
            Section {
                if recent.count >= Self.minimumPoints {
                    let band = Self.band(kind, sessions: sessions, history: history)
                    Chart {
                        // Normalbereich (P10–P90, 90 Tage) als Band – fertig aus `AthleteBaseline`, nichts neu berechnet.
                        if let band { NormalBand(range: band) }
                        ForEach(recent, id: \.date) { day in
                            LineMark(x: .value(String(localized: "Tag"), day.date, unit: .day), y: .value(kind.title, day.value))
                                .foregroundStyle(kind.metric.color)
                            PointMark(x: .value(String(localized: "Tag"), day.date, unit: .day), y: .value(kind.title, day.value))
                                .foregroundStyle(kind.metric.color)
                                .symbolSize(20)
                        }
                        if let usual = factor?.usual {
                            RuleMark(y: .value(String(localized: "Vergleichswert"), usual))
                                .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
                                .foregroundStyle(Palette.textSecondary) // fest – sonst übernimmt Charts die Serienfarbe
                        }
                    }
                    // Wellness auf der ganzen 1–5-Skala, sonst eng um die Werte (nie bis 0 – Schwankungen blieben flach).
                    .chartYScale(domain: kind == .wellness ? 1...5 : Self.domain(recent))
                    .chartContainer(.large, label: String(localized: "\(kind.title) der letzten \(Self.days) Tage"))
                    LabeledContent("Tage mit Wert", value: "\(recent.count) von \(Self.days)")
                } else {
                    EmptyHint(.notEnoughPersonalData, title: String(localized: "Nicht genug Daten für einen Verlauf"),
                              message: String(localized: "Erst ab \(Self.minimumPoints) Tagen mit Wert in den letzten \(Self.days) Tagen – fehlende Tage werden nicht geschätzt. ")
                                  + (kind == .wellness ? String(localized: "Wellness entsteht nur aus deinen eigenen Einträgen.") : String(localized: "Trage die Watch über Nacht.")))
                }
            } header: {
                Text("Letzte \(Self.days) Tage")
            } footer: {
                if factor?.usual != nil || Self.band(kind, sessions: sessions, history: history) != nil {
                    Text([Self.band(kind, sessions: sessions, history: history) == nil ? nil : String(localized: "Fläche: dein üblicher Bereich (90 Tage, 10.–90. Perzentil)."),
                          factor?.usual == nil ? nil : String(localized: "Gestrichelt: dein Vergleichswert (Ø), mit dem die Tagesform den heutigen Wert vergleicht.")]
                        .compactMap { $0 }.joined(separator: " "))
                }
            }
            if kind == .wellness {
                let todayKey = WellnessEntry.dayKey(.now, calendar: Calendar(identifier: .iso8601))
                Section {
                    Button(wellness.contains { $0.day == todayKey } ? String(localized: "Wellness heute ändern") : String(localized: "Wellness heute eintragen"), systemImage: "face.smiling") {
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
        // Erklärung DIESES Faktors mit deinem Wert, Vergleichswert und üblichem Bereich (Phase 12.5).
        .toolbar { InfoButton(explanation: Self.topic(kind)?.explanation ?? Explanations.readiness(nil), context: context) }
    }

    static func topic(_ kind: RecoveryFactor.Kind) -> MetricTopic? {
        switch kind {
        case .sleep: .sleep
        case .restingHR: .restingHR
        case .hrv: .hrv
        case .wellness: .wellness
        case .load: .load
        case .feel: .rpe
        }
    }

    /// Aktueller Wert, Einordnung, Vergleichswert und üblicher Bereich – dieselben Zahlen wie oben, nur für das ⓘ.
    private var context: MetricContext {
        let unit = Self.unit(kind).map { " \($0)" } ?? ""
        let band = Self.band(kind, sessions: sessions, history: history)
        return MetricContext(
            value: factor?.value.map { Self.number(kind, $0) + unit + " · " + Self.period(kind, age: factor?.age ?? 0) },
            status: factor?.summary,
            usual: factor?.usual.map { "Ø " + Self.number(kind, $0) + unit },
            range: band.map { String(localized: "\(Self.number(kind, $0.lowerBound))–\(Self.number(kind, $0.upperBound))\(unit) (90 Tage, 10.–90. Perzentil)") })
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
        // Phase 12.9: Faktoren ohne Bereich brauchen keine (teure) Normalwert-Rechnung.
        guard hasBand(kind) else { return nil }
        return band(kind, baseline: AthleteBaseline(sessions: sessions, health: history, window: .days90))
    }

    static func hasBand(_ kind: RecoveryFactor.Kind) -> Bool {
        [.sleep, .restingHR, .hrv].contains(kind)
    }

    /// Dieselbe Auswahl aus einer schon berechneten Baseline (eine Rechnung für mehrere Kacheln).
    static func band(_ kind: RecoveryFactor.Kind, baseline: AthleteBaseline) -> ClosedRange<Double>? {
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
        case .wellness: String(localized: "von 5")
        case .load, .feel: nil
        }
    }

    /// Welcher Zeitraum der angezeigte Wert ist – wie in der Bewertung (HRV: Mittel der letzten 3 Tage).
    static func period(_ kind: RecoveryFactor.Kind, age: Int) -> String {
        switch kind {
        case .sleep: age == 0 ? String(localized: "letzte Nacht") : String(localized: "Nacht auf gestern")
        case .hrv: String(localized: "Ø der letzten 3 Tage")
        default: age == 0 ? "heute" : "gestern"
        }
    }

    /// Warum die Bewertung heute keinen Wert hat – dieselben Bedingungen wie in `Readiness`.
    static func missing(_ kind: RecoveryFactor.Kind) -> String {
        switch kind {
        case .sleep: String(localized: "Kein Schlaf von letzter Nacht oder der Nacht davor in Apple Health – fehlende Nächte werden nicht geschätzt.")
        case .restingHR: String(localized: "Kein Ruhepuls von heute oder gestern – oder noch kein Vergleichswert (7 Tage oder Profilwert).")
        case .hrv: String(localized: "Für HRV braucht die Tagesform mindestens 2 Werte der letzten 3 Tage und 7 Vergleichstage.")
        case .wellness: String(localized: "Heute und gestern noch nicht eingetragen – fünf kurze Fragen, freiwillig.")
        case .load, .feel: String(localized: "Heute kein Wert.")
        }
    }
}

/// Welche Messgrößenfarbe ein Tagesform-Faktor trägt (nur Darstellung).
extension RecoveryFactor.Kind {
    /// Eigenes Symbol je Faktor – Schlaf, Ruhepuls und HRV auf einen Blick getrennt.
    var symbol: String {
        switch self {
        case .load: "chart.bar.fill"
        case .sleep: "bed.double.fill"
        case .restingHR: "heart.fill"
        case .hrv: "waveform.path.ecg"
        case .wellness: "face.smiling"
        case .feel: "hand.raised.fill"
        }
    }

    var metric: MetricKind {
        switch self {
        case .load: .load
        case .sleep, .hrv: .recovery
        case .restingHR: .heartRate
        case .wellness, .feel: .wellness
        }
    }
}

/// Tagesform → Statusstufe und Symbol – eine Stelle für Chip und Hero (nur Darstellung).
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
        case .recovery: StatusChip(status: .info, title: String(localized: "Erholung"), symbol: "leaf.fill")
        case .normal: StatusChip(status: .good, title: String(localized: "Normal"), symbol: "checkmark.circle.fill")
        case .high: StatusChip(status: .attention, title: String(localized: "Hohe Belastung"), symbol: "exclamationmark.triangle.fill")
        case nil: StatusChip(title: String(localized: "Noch kein Status"), symbol: "hourglass")
        }
    }
}

struct LoadDetailView: View {
    let context: SessionContext
    let available: ClosedRange<Date>
    @State private var range = HistoryRange.window(.days90)

    private static let weekLabels = [String(localized: "vor 3 Wo."), String(localized: "vor 2 Wo."), String(localized: "vor 1 Wo."), String(localized: "7 Tage")]

    var body: some View {
        let load = FootballLoad(sessions: context.sessions)
        let week = WeekSummary(sessions: context.sessions)
        List {
            if let analysis = load.shown {
                Section {
                    MetricHeader(value: Format.load(analysis.acute), title: analysis.metric.title, subtitle: String(localized: "letzte 7 Tage (rollierend)"))
                    ChipRow {
                        LoadStatusChip(status: analysis.status)
                        if analysis.isProvisional { StatusChip(title: String(localized: "vorläufig"), symbol: "hourglass") }
                    }
                    StatRow {
                        Stat(label: String(localized: "Ø Woche"), value: analysis.chronic > 0 ? Format.load(analysis.chronic) : "–")
                        Stat(label: String(localized: "7 Tage davor"), value: Format.load(analysis.previous))
                        Stat(label: String(localized: "Veränderung"), value: analysis.change.map { Int(($0 * 100).rounded()).formatted(.number.sign(strategy: .always())) + " %" } ?? "–")
                    }
                    Text(analysis.explanation).font(.subheadline).foregroundStyle(.secondary)
                    Chart(Array(analysis.weeklyLoads.enumerated()), id: \.offset) { index, value in
                        BarMark(x: .value(String(localized: "Woche"), Self.weekLabels[index]), y: .value(analysis.metric.title, value))
                            .foregroundStyle(ChartTone.bar(.load, current: index == 3))
                            .cornerRadius(4)
                    }
                    .chartContainer(.regular, label: String(localized: "Belastung der letzten 4 Wochen"))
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
                        EmptyHint(icon: "chart.bar", title: String(localized: "Keine Werte in diesem Zeitraum"), message: String(localized: "Längeren Zeitraum wählen."))
                    } else {
                        Chart(weeks, id: \.start) { week in
                            BarMark(x: .value(String(localized: "Woche"), week.start, unit: .weekOfYear), y: .value(analysis.metric.title, week.load))
                                .foregroundStyle(MetricKind.load.color)
                        }
                        .chartContainer(.large, label: String(localized: "\(analysis.metric.title) je Woche, \(range.title)"))
                    }
                } header: {
                    Text("Verlauf je Woche")
                } footer: {
                    Text("Immer dieselbe Messgröße wie oben (\(analysis.metric.title)) – nie gemischt.")
                }
            } else {
                Section {
                    EmptyHint(.noData, title: String(localized: "Noch keine Belastung erfasst"),
                              message: String(localized: "Fußball-Hauptbelastung ist die Session-RPE: Bewerte nach jeder Einheit, wie anstrengend sie war (RPE × Minuten)."))
                }
            }
            Section("Kalenderwoche (Mo–So) · alle Workouts") {
                StatRow {
                    Stat(label: String(localized: "Einheiten"), value: "\(week.sessions)")
                    Stat(label: String(localized: "Zeit"), value: Format.minutes(week.duration))
                    Stat(label: String(localized: "Distanz"), value: Format.km(week.distance))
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
        .toolbar {
            InfoButton(explanation: Explanations.load(load), context: load.shown.map { analysis in
                MetricContext(value: String(localized: "\(Format.load(analysis.acute)) \(analysis.metric.title) · letzte 7 Tage"),
                              status: analysis.status?.title,
                              usual: analysis.chronic > 0 ? String(localized: "Ø Woche \(Format.load(analysis.chronic))") : nil,
                              caution: analysis.isProvisional ? String(localized: "vorläufig – noch kurzer Verlauf") : nil)
            })
        }
    }

    private static func trailing(_ session: ActivitySession) -> String? {
        if let rpe = session.load(.sessionRPE) { return String(localized: "Session-RPE \(Format.load(rpe.load))") }
        if let hr = session.heartRate?.load { return String(localized: "HF-Belastung \(Format.load(hr))") }
        return session.minutes.map { String(localized: "\(Int($0)) min") }
    }
}

struct WeekChart: View {
    let week: WeekSummary

    var body: some View {
        Chart(week.days, id: \.date) { day in
            BarMark(x: .value(String(localized: "Tag"), day.date, unit: .day), y: .value(String(localized: "Minuten"), day.minutes))
                .foregroundStyle(MetricKind.load.color)
                .cornerRadius(4)
        }
        .chartXAxis {
            AxisMarks(values: .stride(by: .day)) { _ in
                AxisValueLabel(format: .dateTime.weekday(.narrow), centered: true)
            }
        }
        .chartContainer(.medium, label: String(localized: "Trainingsminuten je Tag dieser Kalenderwoche"))
    }
}

// MARK: Sprints

/// Sprints (E33, Phase 12.3): Bestgeschwindigkeit mit Datum, Zeitraum und Datenqualität · letzte Einheit · Verlauf mit
/// GPS-Qualität je Einheit · Einheiten. Sprint- und GPS-Logik unverändert – gezählt wird nur die vorhandene Einordnung.
struct SprintDetailView: View {
    let context: SessionContext
    let available: ClosedRange<Date>
    @State private var range = HistoryRange.window(.all)

    private typealias Measured = (session: ActivitySession, speed: Double, accuracy: Double?)

    var body: some View {
        let best = SprintStore.shared.best(sessions: context.sessions)
        let all = Self.measured(context.sessions)
        let measured = all.filter { range.contains($0.session.start) }
        let good = measured.filter(Self.isGood).count
        List {
            Section {
                if let best {
                    VStack(alignment: .leading, spacing: Spacing.s) {
                        MetricHeader(value: Format.kmh(best.speed), unit: "km/h", title: String(localized: "Bestgeschwindigkeit"),
                                     subtitle: String(localized: "erreicht am \(best.date.formatted(date: .abbreviated, time: .omitted)) · über alle Einheiten mit GPS"))
                        ChipRow {
                            if best.isProvisional {
                                StatusChip(status: .moderate, title: String(localized: "vorläufig · Basis \(best.sessions) \(best.sessions == 1 ? String(localized: "Einheit") : String(localized: "Einheiten"))"), symbol: "hourglass")
                            }
                            let goodAll = all.filter(Self.isGood).count
                            StatusChip(status: goodAll == all.count ? .good : .moderate,
                                       title: String(localized: "GPS: \(goodAll) gut · \(all.count - goodAll) eingeschränkt"), symbol: "location.fill")
                        }
                    }
                    .padding(.vertical, Spacing.xxs)
                } else {
                    EmptyHint(.noData, title: String(localized: "Noch keine GPS-Geschwindigkeit"), message: UserMessage.noGPS)
                }
            } footer: {
                Text("Nur deine eigenen Werte aus der Watch-GPS-Route – keine Profivergleiche.")
            }
            if let report = SprintStore.shared.latest {
                Section("Letzte Einheit mit GPS") { SprintReportView(report: report) }
            }
            // Ohne jede GPS-Messung kein zweiter Leerzustand – oben steht schon, warum es keine Werte gibt.
            if !all.isEmpty {
            Section {
                RangePicker(range: $range, available: available)
                if measured.isEmpty {
                    EmptyHint(icon: "chart.xyaxis.line", title: String(localized: "Keine Werte in diesem Zeitraum"),
                              message: String(localized: "Keine Fußball-Einheit mit GPS-Geschwindigkeit – längeren Zeitraum wählen."))
                } else {
                    Chart(measured, id: \.session.id) { item in
                        PointMark(x: .value(String(localized: "Datum"), item.session.start), y: .value("km/h", item.speed * 3.6))
                            .foregroundStyle(Self.isGood(item) ? MetricKind.speed.color : Palette.chartHistory)
                            .symbol(Self.isGood(item) ? .circle : .triangle)
                    }
                    .chartContainer(.large, label: String(localized: "Höchstgeschwindigkeit je Einheit, \(range.title)"))
                    StatRow {
                        Stat(label: String(localized: "Gute GPS-Qualität"), value: "\(good)")
                        Stat(label: String(localized: "Eingeschränkt"), value: "\(measured.count - good)")
                    }
                }
            } header: {
                // ⓘ zur GPS-Qualität dort, wo sie wirkt – nicht als zweites gleiches Symbol oben (Phase 12.3).
                HStack {
                    Text("Verlauf · Höchstgeschwindigkeit je Einheit")
                    Spacer()
                    InfoButton(explanation: Explanations.gpsQuality, context: measured.isEmpty ? nil
                               : MetricContext(value: String(localized: "\(good) gut · \(measured.count - good) eingeschränkt (Zeitraum)")))
                }
            } footer: {
                Text("Kreis: gute GPS-Qualität (Genauigkeit bis 15 m) · Dreieck: eingeschränkt – mit Vorsicht lesen. Zeitraum: \(range.title).")
            }
            }
            if !measured.isEmpty {
                Section("Einheiten") {
                    ForEach(measured.reversed(), id: \.session.id) { item in
                        SessionLinkRow(session: item.session, context: context, trailing: String(localized: "\(Format.kmh(item.speed)) km/h"))
                    }
                }
            }
        }
        .navigationTitle("Sprints")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            InfoButton(explanation: Explanations.sprint, context: SprintStore.shared.best(sessions: context.sessions).map { best in
                let all = Self.measured(context.sessions)
                let limited = all.count - all.filter(Self.isGood).count
                return MetricContext(value: "Bestgeschwindigkeit \(Format.kmh(best.speed)) km/h · Sprint ab \(Format.kmh(SprintThresholds.sprint(best: best.sprintBase ?? 0))) km/h",
                                     caution: best.isProvisional ? String(localized: "vorläufig · Basis \(best.sessions) \(best.sessions == 1 ? String(localized: "Einheit") : String(localized: "Einheiten"))")
                                        : limited > 0 ? String(localized: "\(limited) von \(all.count) Einheiten mit eingeschränktem GPS") : nil)
            })
        }
    }

    /// Fußball-Einheiten mit gespeicherter Höchstgeschwindigkeit – wie bisher aus dem Sprint-Cache.
    private static func measured(_ sessions: [ActivitySession]) -> [Measured] {
        sessions.filter { $0.kind.isFootball }.compactMap { session in
            guard let id = session.workoutID, let entry = SprintStore.shared.current(id), let speed = entry.maxSpeed else { return nil }
            return (session, speed, entry.medianAccuracy)
        }
    }

    /// Dieselbe Grenze wie überall (≤ 15 m Median-Genauigkeit).
    private static func isGood(_ item: Measured) -> Bool {
        (item.accuracy ?? .infinity) <= RouteQuality.limitedAccuracy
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
                             title: String(localized: "Training pro Woche"), subtitle: String(localized: "\(range.title) · Basis \(baseline.coveredDays) Tage mit Daten"))
                    .padding(.vertical, 4)
                RangePicker(range: $range, available: available)
            } footer: {
                Text("Eigener Zeitraum: nur zwischen deinen ersten Daten und heute wählbar.")
            }
            if baseline.coveredDays == 0 {
                Section {
                    EmptyHint(icon: "calendar.badge.exclamationmark", title: String(localized: "Keine Daten in diesem Zeitraum"),
                              message: String(localized: "Wähle einen längeren Zeitraum – oder trage die Watch über Nacht, damit Schlaf, Ruhepuls und HRV entstehen."))
                }
            } else {
                Section("Training") {
                    LabeledContent("Einheiten", value: "\(baseline.sessions)")
                    LabeledContent("Einheiten/Woche", value: baseline.sessionsPerWeek.map(Self.decimal) ?? "–")
                    LabeledContent("Minuten/Woche", value: baseline.minutesPerWeek.map { "\(Int($0.rounded()))" } ?? "–")
                    LabeledContent("Ø Dauer", value: baseline.averageSessionMinutes.map { String(localized: "\(Int($0.rounded())) min") } ?? "–")
                    ForEach(HistoricalWorkout.Sport.allCases, id: \.self) { sport in
                        if let count = baseline.sessionsBySport[sport] { LabeledContent(sport.title, value: "\(count)") }
                    }
                    if baseline.months.count > 1 {
                        Chart(baseline.months, id: \.month) { month in
                            BarMark(x: .value(String(localized: "Monat"), month.month, unit: .month), y: .value(String(localized: "Minuten"), month.minutes))
                                .foregroundStyle(MetricKind.load.color)
                        }
                        .chartContainer(.medium, label: String(localized: "Trainingsminuten je Monat"))
                    }
                }
                Section {
                    LabeledContent("Schlaf", value: baseline.sleep.map { String(localized: "Ø \(Self.decimal($0.mean)) h (\(Self.decimal($0.low))–\(Self.decimal($0.high)))") } ?? "–")
                    LabeledContent("Ruhepuls", value: baseline.restingHR.map { String(localized: "Ø \(Int($0.mean.rounded())) bpm (\(Int($0.low.rounded()))–\(Int($0.high.rounded())))") } ?? "–")
                    LabeledContent("HRV", value: baseline.hrv.map { String(localized: "Ø \(Int($0.mean.rounded())) ms") } ?? "–")
                    LabeledContent("Aktivität", value: baseline.exerciseMinutes.map { String(localized: "Ø \(Int($0.mean.rounded())) min/Tag") } ?? "–")
                    if let vo2 = baseline.vo2maxLatest {
                        LabeledContent("VO₂max", value: Self.decimal(vo2.value) + (baseline.vo2maxChange.map { " (\($0 >= 0 ? "+" : "−")\(Self.decimal(abs($0))))" } ?? ""))
                    }
                } header: {
                    Text("Erholung & Fitness")
                } footer: {
                    Text("In Klammern dein üblicher Bereich (10.–90. Perzentil) – erst ab 7 Tagen mit Werten. Basis: \(baseline.coveredDays) Tage, fehlende Tage zählen nicht.")
                }
                Section("Referenzwerte") {
                    LabeledContent("HFmax", value: references.maxHR.map { String(localized: "\(Int($0.value.rounded())) bpm (\($0.source.title))") } ?? "–")
                }
            }
        }
        .navigationTitle("Dein Normalwert")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { InfoButton(explanation: Self.explanation) }
    }

    private static func decimal(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(1)))
    }

    /// ⓘ „Normalwerte“ (Phase 12.6) – beschreibt nur die bestehende Anzeige.
    static let explanation = ScoreExplanation(
        title: String(localized: "Dein Normalwert"),
        meaning: String(localized: "Was für dich üblich ist: Durchschnitt und üblicher Bereich deiner eigenen Werte im gewählten Zeitraum."),
        calculation: String(localized: "Je Wert der Durchschnitt (Ø) über die Tage mit Daten im gewählten Zeitraum; in Klammern der übliche Bereich vom 10. bis 90. Perzentil – erst ab 7 Tagen mit Werten. Fehlende Tage zählen nicht."),
        used: [], missing: [],
        influences: [String(localized: "Gewählter Zeitraum"), String(localized: "Wie regelmäßig du die Uhr trägst")],
        dataSources: [String(localized: "Apple Health: Schlaf, Ruhepuls, HRV, Aktivität, VO₂max"), String(localized: "Deine Einheiten")],
        fluctuation: String(localized: "Ein Normalwert wandert mit: Er beschreibt den gewählten Zeitraum, keinen festen Sollwert."),
        references: [],
        limitations: [String(localized: "Kein Vergleich mit anderen Menschen und kein Gesundheits-Sollwert – nur dein eigener Bereich."),
                      String(localized: "Mit wenigen Tagen Daten ist der Bereich wenig aussagekräftig.")],
        usage: String(localized: "Der übliche Bereich (90 Tage) erscheint als Fläche in den Verläufen der Tagesform-Faktoren. Die Tagesform selbst vergleicht mit eigenen Schnitten der letzten Wochen."),
        reliability: String(localized: "So gut wie die Daten im Zeitraum – Lücken werden nicht aufgefüllt."),
        origin: .personalCalculation
    )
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
                    MetricHeader(value: average.formatted(.number.precision(.fractionLength(1))), unit: "/ 10", title: String(localized: "Ø RPE"),
                                 subtitle: String(localized: "\(summary.recent.count) \(summary.recent.count == 1 ? String(localized: "Bewertung") : String(localized: "Bewertungen")) in \(FeedbackSummary.days) Tagen"))
                        .padding(.vertical, 4)
                }
            }
            Section {
                if rated.isEmpty {
                    EmptyHint(.noData, title: String(localized: "Noch keine Bewertungen in 28 Tagen"),
                              message: String(localized: "Nach dem Training fragt die Uhr nach deiner Einschätzung. Hier kannst du jede Einheit nachträglich bewerten."))
                } else {
                    Chart(rated, id: \.id) { session in
                        PointMark(x: .value(String(localized: "Datum"), session.start), y: .value("RPE", session.rating?.rpe ?? 0))
                            .foregroundStyle(MetricKind.wellness.color) // RPE
                    }
                    .chartYScale(domain: 1...10)
                    .chartContainer(.regular, label: String(localized: "RPE der Einheiten der letzten 28 Tage"))
                }
            } footer: {
                Text("\(rated.count) von \(football.count) Fußballeinheiten bewertet (28 Tage).")
            }
            let unrated = football.filter { $0.rating == nil }
            if !unrated.isEmpty {
                Section {
                    ForEach(unrated.reversed()) { SessionLinkRow(session: $0, context: context, trailing: String(localized: "bewerten")) }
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
        .toolbar {
            InfoButton(explanation: Explanations.rpe, context: summary.average.map { average in
                MetricContext(value: String(localized: "Ø RPE \(average.formatted(.number.precision(.fractionLength(1)))) / 10 · \(FeedbackSummary.days) Tage"),
                              caution: rated.count < football.count ? String(localized: "\(rated.count) von \(football.count) Fußballeinheiten bewertet") : nil)
            })
        }
    }
}
