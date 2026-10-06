import Charts
import SwiftUI

// Gemeinsame Bausteine (Phase 9.9, finales Design System Phase 12.1/E50) – Karten, Kennzahlen, Status-Chips, Leer-/
// Fehlerzustände, Diagramm-Grundlage und das ⓘ-System. Alle Werte kommen aus den Token (`Shared/DesignTokens.swift`).

/// Ältere Namen – zeigen auf die Token, damit bestehende Aufrufer unverändert bleiben.
enum Layout {
    static let cardRadius = Radius.card
    static let cardPadding = Spacing.m
    static let cardSpacing = Spacing.s
    static let sectionSpacing = Spacing.s
    /// Abstand zwischen den Karten der Übersicht.
    static let cardGap = Spacing.m
}

/// Kartenvarianten (Phase 12.1): Hero für die zentrale Tagesinformation, Standard für Inhaltskarten, Kachel für kompakte
/// Nebeninformationen (zwei nebeneinander).
enum CardStyle {
    case hero, standard, tile

    var radius: CGFloat {
        switch self {
        case .hero: Radius.hero
        case .standard: Radius.card
        case .tile: Radius.tile
        }
    }

    var padding: CGFloat {
        switch self {
        case .hero: Spacing.l
        case .standard: Spacing.m
        case .tile: Spacing.s
        }
    }

    var spacing: CGFloat { self == .tile ? Spacing.xs : Spacing.s }

    var fill: Color { self == .hero ? Palette.surfaceElevated : Palette.surface }
}

/// Karte. `showsChevron` nur, wenn die Karte wirklich in eine Detailansicht führt. `tint` = Messgrößenfarbe des Symbols
/// (nil = neutral) – nie dekorativ. `context` = optionaler Zeitraum/Kontext neben dem Titel.
struct Card<Content: View>: View {
    let title: String
    let icon: String
    var showsChevron = false
    var style = CardStyle.standard
    var tint: Color?
    var context: String?
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: style.spacing) {
            CardHeader(title: title, icon: icon, tint: tint, context: context, showsChevron: showsChevron)
            content
        }
        // Kacheln füllen die Höhe ihrer Reihe – nebeneinander gleich hoch (die Reihe begrenzt per fixedSize).
        .frame(maxWidth: .infinity, maxHeight: style == .tile ? .infinity : nil, alignment: .topLeading)
        .padding(style.padding)
        .background(style.fill, in: .rect(cornerRadius: style.radius, style: .continuous))
        // Hero hebt sich im hellen Modus (weiße Fläche auf hellem Grund) über einen feinen Rand ab.
        .overlay {
            if style == .hero {
                RoundedRectangle(cornerRadius: style.radius, style: .continuous).strokeBorder(Palette.divider, lineWidth: 0.5)
            }
        }
    }
}

/// Kartenkopf (Phase 12.1): Symbol in Messgrößenfarbe, normaler Titel (keine grauen Großbuchstaben), optional Kontext.
struct CardHeader: View {
    let title: String
    let icon: String
    var tint: Color?
    var context: String?
    var showsChevron = false

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Spacing.xs) {
            Image(systemName: icon)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(tint ?? Palette.textSecondary)
                .accessibilityHidden(true)
            // Titel und Kontext dürfen umbrechen – bei großer Schrift nichts abschneiden.
            (Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(Palette.textPrimary)
                + Text(context.map { "  \($0)" } ?? "").font(.footnote).foregroundStyle(Palette.textSecondary))
            Spacer(minLength: Spacing.xxs)
            if showsChevron {
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Palette.textSecondary)
                    .accessibilityHidden(true)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}

/// Früherer Kartentitel-Stil – Symbol jetzt neutral; neue Karten nutzen `CardHeader`.
struct CardTitleStyle: LabelStyle {
    var tint: Color?

    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 6) {
            configuration.icon.foregroundStyle(tint ?? Palette.textSecondary)
            configuration.title
        }
    }
}

extension View {
    /// Ganze Karte antippbar → Detailansicht; VoiceOver liest sie als einen Knopf.
    func cardLink<Destination: View>(@ViewBuilder to destination: @escaping () -> Destination) -> some View {
        NavigationLink(destination: destination) { self }
            .buttonStyle(.plain)
            .accessibilityHint("Öffnet die Details")
    }
}

struct SectionHeader: View {
    let title: String

    var body: some View {
        Text(title)
            .font(.title3.bold())
            .padding(.top, Layout.sectionSpacing)
            .accessibilityAddTraits(.isHeader)
    }
}

/// Großer Kennwert, skaliert mit der Systemschrift (Dynamic Type).
struct BigNumber: View {
    let value: String

    var body: some View {
        Text(value)
            .font(.ppHero)
            .lineLimit(1)
            .minimumScaleFactor(0.6)
    }
}

/// Hauptkennzahl einer Karte oder Detailansicht (Phase 11.1): großer Wert, optional Einheit/Skala, darunter bzw. daneben
/// Bezeichnung und Zeitraum – überall gleich aufgebaut. Bei großer Schrift untereinander statt abgeschnitten.
struct MetricHeader: View {
    let value: String
    /// z. B. „/ 100“ oder „km/h“ – kleiner, direkt am Wert.
    var unit: String?
    var title: String?
    var subtitle: String?

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline, spacing: 10) { number; labels }
            VStack(alignment: .leading, spacing: 4) { number; labels }
        }
        .accessibilityElement(children: .combine)
    }

    private var number: some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            BigNumber(value: value)
            // largeTitle wächst ab den Bedienungshilfe-Größen nicht weiter, title3 schon – ohne Grenze wäre „/ 100“ größer
            // als „50“. Die Einheit bleibt deshalb bei der größten normalen Stufe (gut lesbar, immer kleiner als die Zahl).
            if let unit { Text(unit).font(.title3).foregroundStyle(Palette.textSecondary).dynamicTypeSize(...DynamicTypeSize.xxxLarge) }
        }
    }

    @ViewBuilder private var labels: some View {
        if title != nil || subtitle != nil {
            VStack(alignment: .leading, spacing: 2) {
                // Umbrechen statt kürzen – bei sehr großer Schrift wurde sonst „Athletic Performanc…“ abgeschnitten.
                if let title { Text(title).font(.ppTitle).fixedSize(horizontal: false, vertical: true) }
                if let subtitle { Text(subtitle).font(.ppFootnote).foregroundStyle(Palette.textSecondary).fixedSize(horizontal: false, vertical: true) }
            }
        }
    }
}

struct Stat: View {
    let label: String
    let value: String
    var highlight = false
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            // Große Schrift: umbrechen statt verkleinern – keine unlesbaren Mini-Zahlen (Phase 11.2).
            Text(value)
                .font(.ppTileMetric)
                .foregroundStyle(highlight ? Palette.brand : Palette.textPrimary)
                .lineLimit(typeSize.isAccessibilitySize ? 2 : 1)
                .minimumScaleFactor(typeSize.isAccessibilitySize ? 1 : 0.7)
            Text(label)
                .font(.ppFootnote)
                .foregroundStyle(Palette.textSecondary)
                .lineLimit(2)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        // VoiceOver: erst die Bezeichnung, dann der Wert.
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityValue(value)
    }
}

/// Mehrere Kennzahlen (`Stat`) nebeneinander – bei Bedienungshilfe-Schriftgrößen untereinander, damit nichts abgeschnitten
/// oder unlesbar klein wird. Ersetzt Grid/GridRow für Kennzahlzeilen (Phase 11.2).
struct StatRow<Content: View>: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    @ViewBuilder let content: Content

    var body: some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10))
            : AnyLayout(HStackLayout(alignment: .top, spacing: 12))
        layout { content }
    }
}

/// Status immer mit Symbol UND Text – nie nur über die Farbe (Phase 12.1: EIN Chip für alle Bewertungen).
/// `status` bestimmt die Farbe; das Symbol kommt von der fachlichen Stelle oder als Standard vom Status.
struct StatusChip: View {
    let title: String
    let symbol: String
    let status: StatusLevel

    init(status: StatusLevel, title: String, symbol: String? = nil) {
        self.status = status
        self.title = title
        self.symbol = symbol ?? status.symbol
    }

    /// Neutraler Chip (z. B. „vorläufig“, Reihe, Datenbasis) – Kurzform für `status: .neutral`.
    init(title: String, symbol: String) {
        self.init(status: .neutral, title: title, symbol: symbol)
    }

    var body: some View {
        // HStack statt Label: In Listen rückt Label das Symbol in eine eigene Spalte und reißt den Chip auseinander.
        HStack(spacing: Spacing.xxs) {
            Image(systemName: symbol).accessibilityHidden(true)
            Text(title)
        }
            .font(.caption.weight(.semibold))
            .foregroundStyle(status.color)
            .padding(.horizontal, Spacing.xs)
            .padding(.vertical, Spacing.xxs)
            // Bei großer Schrift zweizeilig statt abgeschnitten; bei einer Zeile wirkt die Ecke wie eine Kapsel.
            .lineLimit(2)
            .fixedSize(horizontal: false, vertical: true)
            .background(status.color.opacity(0.15), in: .rect(cornerRadius: Radius.chip + 2))
            // Genau einmal vorgelesen: nur der Text, das Symbol ist Dekoration.
            .accessibilityElement(children: .combine)
    }
}

/// Status-Chips nebeneinander, bei großer Schrift untereinander – nie aus der Karte geschoben.
struct ChipRow<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 6) { content }
            VStack(alignment: .leading, spacing: 6) { content }
        }
    }
}

/// Auswählbarer Filter-Chip (Phase 12.4): Text, ausgewählt in Markenfarbe (= aktives Bedienelement, E50), mindestens
/// 44 pt hoch; VoiceOver meldet „ausgewählt“. Für sichtbare Filter statt versteckter Menüs.
struct FilterChip: View {
    let title: String
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .padding(.horizontal, Spacing.s)
                .padding(.vertical, Spacing.xs)
                .foregroundStyle(isSelected ? Palette.onBrand : Palette.textPrimary)
                .background(isSelected ? Palette.brand : Palette.surface, in: .capsule)
                .overlay { Capsule().strokeBorder(isSelected ? .clear : Palette.divider, lineWidth: 1) }
                .frame(minHeight: TouchTarget.minimum)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// Warum etwas fehlt (Phase 12.5, E54) – damit „keine Daten“ nie behauptet wird, wenn eigentlich die Freigabe fehlt oder
/// Health gerade nicht lesbar ist. Jeder Grund hat ein eigenes Symbol und eine kurze Kennzeichnung.
enum EmptyReason: CaseIterable {
    /// Noch nie Daten dieser Art.
    case noData
    /// Grundsätzlich vorhanden, aber nicht für heute/diese Einheit.
    case missingToday
    /// Daten da, aber zu wenig für einen persönlichen Vergleich.
    case notEnoughPersonalData
    /// Apple-Health-Freigabe fehlt (oder ist nicht feststellbar).
    case permission
    /// Quelle gerade nicht erreichbar (iPhone gesperrt, Health nicht lesbar, Watch nicht verbunden).
    case sourceUnavailable
    /// Funktion braucht noch Zeit/Daten zum Aufbau (z. B. erste Wochen).
    case buildingUp

    var symbol: String {
        switch self {
        case .noData: "tray"
        case .missingToday: "calendar.badge.exclamationmark"
        case .notEnoughPersonalData: "chart.line.uptrend.xyaxis"
        case .permission: "lock.shield"
        case .sourceUnavailable: "exclamationmark.icloud"
        case .buildingUp: "hourglass"
        }
    }

    var label: String {
        switch self {
        case .noData: "Noch keine Daten"
        case .missingToday: "Heute fehlt der Wert"
        case .notEnoughPersonalData: "Noch zu wenig persönliche Daten"
        case .permission: "Freigabe fehlt"
        case .sourceUnavailable: "Datenquelle nicht verfügbar"
        case .buildingUp: "Im Aufbau"
        }
    }
}

/// Einheitlicher leerer Zustand: was fehlt, warum, und was als Nächstes zu tun ist (optional als Aktion).
struct EmptyHint: View {
    let icon: String
    let title: String
    let message: String
    var reason: EmptyReason?
    var action: (title: String, run: () -> Void)?

    init(icon: String, title: String, message: String) {
        self.icon = icon
        self.title = title
        self.message = message
    }

    /// Mit Grund (Phase 12.5): Symbol und Kennzeichnung kommen vom Grund.
    init(_ reason: EmptyReason, title: String, message: String, action: (title: String, run: () -> Void)? = nil) {
        self.icon = reason.symbol
        self.title = title
        self.message = message
        self.reason = reason
        self.action = action
    }

    var body: some View {
        HStack(alignment: .top, spacing: Spacing.s) {
            Image(systemName: icon)
                .font(.title2)
                .foregroundStyle(Palette.textSecondary)
                .frame(width: IconSize.large)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                if let reason {
                    Text(reason.label.uppercased()).font(.caption2.weight(.semibold)).foregroundStyle(Palette.textSecondary)
                }
                Text(title).font(.subheadline.weight(.semibold))
                Text(message).font(.caption).foregroundStyle(Palette.textSecondary)
                if let action {
                    Button(action.title, action: action.run)
                        .buttonStyle(.bordered)
                        .tint(Palette.brand)
                        .frame(minHeight: TouchTarget.minimum)
                        .padding(.top, Spacing.xxs)
                }
            }
        }
        .accessibilityElement(children: action == nil ? .combine : .contain)
    }
}

/// Einheitlicher Ladezustand: immer mit Text, was gerade lädt (VoiceOver liest ihn mit).
struct LoadingState: View {
    var text = "Lade Daten …"

    var body: some View {
        ProgressView(text)
            .font(.subheadline)
            .frame(maxWidth: .infinity, minHeight: 60)
    }
}

/// Diagramm-Container: einheitliche Höhe je Stufe, immer ein Accessibility-Label (Charts sind sonst stumm) und der gemeinsame
/// Diagrammstil (Phase 12.1): dezente Gitterlinien, kleine Achsenbeschriftung. Eigene Achsen einer Ansicht (z. B. Wochentage)
/// gehen vor – sie sitzen näher am Diagramm.
enum ChartSize: CGFloat {
    case compact = 90, medium = 120, regular = 140, large = 160
}

extension View {
    func chartContainer(_ size: ChartSize = .regular, label: String) -> some View {
        frame(height: size.rawValue)
            .chartYAxis {
                AxisMarks { _ in
                    AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5)).foregroundStyle(Palette.chartGrid)
                    AxisValueLabel().font(.caption2).foregroundStyle(Palette.textSecondary)
                }
            }
            .chartXAxis {
                AxisMarks { _ in
                    AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5)).foregroundStyle(Palette.chartGrid)
                    AxisValueLabel().font(.caption2).foregroundStyle(Palette.textSecondary)
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel(label)
    }
}

/// Persönlicher Normalbereich als Band (Phase 12.1) – z. B. P10–P90 aus `AthleteBaseline`. Nur Darstellung: der Bereich
/// kommt fertig berechnet; ohne Bereich kein Band (nichts geschätzt).
struct NormalBand: ChartContent {
    let range: ClosedRange<Double>
    var label = "Dein üblicher Bereich"

    var body: some ChartContent {
        RectangleMark(yStart: .value(label, range.lowerBound), yEnd: .value(label, range.upperBound))
            .foregroundStyle(Palette.textSecondary.opacity(0.14))
            .accessibilityLabel(label)
            .accessibilityValue("\(range.lowerBound.formatted(.number.precision(.fractionLength(0...1)))) bis \(range.upperBound.formatted(.number.precision(.fractionLength(0...1))))")
    }
}

/// Mini-Verlauf für Kacheln (Phase 12.3): die letzten Tage als kompakte Linie ohne Achsen, optional mit Normalband –
/// beantwortet „Wie war das in den letzten Tagen?“, kein zweites großes Diagramm. Feste kleine Höhe (unabhängig von der
/// Schriftgröße); VoiceOver liest eine Zusammenfassung statt einzelner Punkte. Nur vorhandene Tageswerte, nichts gefüllt.
struct MiniTrend: View {
    let values: [DayValue]
    var band: ClosedRange<Double>?
    let metric: MetricKind
    /// z. B. „Schlaf“ – für VoiceOver.
    let label: String
    var format: (Double) -> String = { $0.formatted(.number.precision(.fractionLength(0...1))) }

    static let height: CGFloat = 36
    static let days = 7

    /// Die letzten `days` Kalendertage bis jetzt (heute eingeschlossen), älteste zuerst.
    static func lastDays(_ values: [DayValue], days: Int = days, now: Date = .now, calendar: Calendar = .current) -> [DayValue] {
        let start = calendar.date(byAdding: .day, value: -(days - 1), to: calendar.startOfDay(for: now)) ?? now
        return values.filter { $0.date >= start && $0.date <= now }.sorted { $0.date < $1.date }
    }

    var body: some View {
        Chart {
            if let band { NormalBand(range: band) }
            ForEach(values, id: \.date) { day in
                LineMark(x: .value("Tag", day.date, unit: .day), y: .value(label, day.value))
                    .foregroundStyle(metric.color)
                    .interpolationMethod(.monotone)
            }
            if let last = values.last {
                PointMark(x: .value("Tag", last.date, unit: .day), y: .value(label, last.value))
                    .foregroundStyle(metric.color)
                    .symbolSize(30)
            }
        }
        .chartXAxis(.hidden)
        .chartYAxis(.hidden)
        .chartYScale(domain: domain)
        .frame(height: Self.height)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(label), Verlauf der letzten \(Self.days) Tage")
        .accessibilityValue(summary)
    }

    private var domain: ClosedRange<Double> {
        let numbers = values.map(\.value) + [band?.lowerBound, band?.upperBound].compactMap { $0 }
        guard let low = numbers.min(), let high = numbers.max() else { return 0...1 }
        let pad = max((high - low) * 0.2, 0.5)
        return (low - pad)...(high + pad)
    }

    private var summary: String {
        guard let last = values.last, let low = values.map(\.value).min(), let high = values.map(\.value).max() else {
            return "keine Werte"
        }
        return "\(values.count) Tage mit Wert, zuletzt \(format(last.value)), zwischen \(format(low)) und \(format(high))"
            + (band.map { ", üblicher Bereich \(format($0.lowerBound)) bis \(format($0.upperBound))" } ?? "")
    }
}

/// Diagrammfarben: der aktuelle Wert in der Messgrößenfarbe, Vergangenes zurückhaltend.
enum ChartTone {
    static func bar(_ metric: MetricKind, current: Bool) -> Color {
        current ? metric.color : Palette.chartHistory
    }
}

/// Nutzerfreundliche Texte statt technischer Fehlermeldungen (E3: nichts verschweigen, aber verständlich).
enum UserMessage {
    static let healthLocked = "Apple Health ist gerade nicht lesbar – meist, weil das iPhone gesperrt ist. Entsperren und erneut öffnen."
    static let healthAccess = "PlayerPulse bekommt keine Daten aus Apple Health. Prüfe in der Health-App unter Profil › Apps › PlayerPulse, welche Daten freigegeben sind."
    static let noGPS = "Keine GPS-Route für diese Einheit – ohne Standortzugriff auf der Watch oder bei Workouts ohne Route gibt es keine Geschwindigkeit."
    static let tooLittleHistory = "Noch zu wenig Verlauf – der Wert entsteht, sobald mehr Einheiten bzw. Tage mit Daten vorliegen."

    /// Health-Fehler in Alltagssprache; die technische Meldung nur als Zusatz für Rückfragen.
    static func health(_ error: String) -> String {
        "\(healthAccess)\n\nTechnischer Hinweis: \(error)"
    }
}

// MARK: ⓘ-System

/// ⓘ neben einem Wert → Erklärung als Sheet (nie als Textwand im Dashboard).
struct InfoButton: View {
    let explanation: ScoreExplanation
    /// Phase 12.5: der aktuelle Wert dazu – erscheint im Sheet unter „Was bedeutet dein Wert?“.
    var context: MetricContext?
    @State private var showing = false

    var body: some View {
        Button {
            showing = true
        } label: {
            Image(systemName: "info.circle")
                .frame(minWidth: TouchTarget.minimum, minHeight: TouchTarget.minimum)
                .contentShape(.rect)
        }
        .buttonStyle(.borderless)
        .accessibilityLabel("Erklärung: \(explanation.title)")
        .sheet(isPresented: $showing) {
            NavigationStack {
                ExplanationView(explanation: explanation, context: context)
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) { Button("Fertig") { showing = false } }
                    }
            }
            .presentationDetents([.medium, .large])
        }
    }
}

/// Eine Erklärung vollständig (Phase 12.5, E54) – immer dieselben Fragen in derselben Reihenfolge: Was ist das? · Was bedeutet
/// dein Wert? · Vergleich mit deinem Verlauf · Wie gemessen/berechnet? · Wofür nutzt PlayerPulse es? · Wie zuverlässig? ·
/// Was lässt sich nicht ableiten? Fehlt ein Teil, fällt sein Abschnitt weg – nichts wird ergänzt.
struct ExplanationView: View {
    let explanation: ScoreExplanation
    var context: MetricContext?

    var body: some View {
        List {
            Section("Was ist das?") {
                Text(explanation.meaning)
                // Datenqualität (Phase 12.6): Herkunft immer sichtbar – keine Prozentzahl für „Genauigkeit“.
                if let origin = explanation.origin {
                    StatusChip(title: origin.title, symbol: origin.symbol)
                        .accessibilityLabel("Herkunft: \(origin.title)")
                }
            }
            Section(context.map { $0.isEmpty } == false ? "Was bedeutet dein Wert?" : "Wie ordnet PlayerPulse ein?") {
                if let value = context?.value { LabeledContent("Dein Wert", value: value) }
                if let status = context?.status { LabeledContent("Einordnung", value: status) }
                if let caution = context?.caution {
                    StatusChip(status: .moderate, title: caution, symbol: "exclamationmark.triangle")
                        .accessibilityLabel("Hinweis: \(caution)")
                }
                Text(ExplanationContent.assessment(explanation)).font(.subheadline)
            }
            Section("Vergleich mit deinem persönlichen Verlauf") {
                ForEach(ExplanationContent.comparison(explanation, context), id: \.self) { Text($0) }
                Text(explanation.fluctuation).font(.subheadline)
            }
            Section("Wie wird er gemessen bzw. berechnet?") {
                Text(explanation.calculation).font(.subheadline)
                ForEach(explanation.used + explanation.dataSources, id: \.self) { Label($0, systemImage: "tray.full").font(.subheadline) }
            }
            if !explanation.missing.isEmpty {
                Section("Fehlt gerade") {
                    ForEach(explanation.missing, id: \.self) { Text($0).font(.subheadline) }
                }
            }
            if let usage = explanation.usage {
                Section("Wofür nutzt PlayerPulse das?") { Text(usage).font(.subheadline) }
            }
            if !explanation.influences.isEmpty {
                Section("Was beeinflusst den Wert?") {
                    ForEach(explanation.influences, id: \.self) { Text($0).font(.subheadline) }
                }
            }
            if let reliability = explanation.reliability {
                Section("Wie zuverlässig ist das?") { Text(reliability).font(.subheadline) }
            }
            Section {
                ForEach(explanation.limitations, id: \.self) { Text($0).font(.subheadline) }
            } header: {
                Text("Was lässt sich daraus nicht ableiten?")
            } footer: {
                Text(ScoreExplanation.disclaimer)
            }
            if !explanation.references.isEmpty {
                Section("Wissenschaftliche Grundlage") {
                    ForEach(explanation.references, id: \.citation) { reference in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(reference.supports).font(.subheadline)
                            Text(reference.citation).font(.caption).foregroundStyle(Palette.textSecondary)
                        }
                    }
                }
            }
        }
        .navigationTitle(explanation.title)
        .navigationBarTitleDisplayMode(.inline)
    }
}
