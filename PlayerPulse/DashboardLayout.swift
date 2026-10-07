import Observation
import SwiftUI

/// Karten der Übersicht (Phase 9.9, E43). Rohwerte gespeichert – nie umbenennen, nur anhängen.
nonisolated enum DashboardCard: String, CaseIterable, Codable, Sendable {
    /// „Heute für dich“ (E44) zuerst – neue Karten erscheinen bei alten Dateien an ihrer Standardposition.
    case insights
    case readiness, wellness, load, week, lastSession, feedback, performance, tests, sprints, baseline

    var title: String {
        switch self {
        case .insights: String(localized: "Heute für dich")
        case .readiness: String(localized: "Tagesform")
        case .wellness: String(localized: "Wellness")
        case .load: String(localized: "Wochenbelastung")
        case .week: String(localized: "Kalenderwoche")
        case .lastSession: String(localized: "Letzte Einheit")
        case .feedback: String(localized: "Eigene Einschätzung (RPE)")
        case .performance: String(localized: "Performance Index")
        case .tests: String(localized: "Leistungstests")
        case .sprints: String(localized: "Sprints")
        case .baseline: String(localized: "Dein Normalwert")
        }
    }

    var symbol: String {
        switch self {
        case .insights: "lightbulb.fill"
        case .readiness: "heart.text.square.fill"
        case .wellness: "face.smiling"
        case .load: "chart.bar.fill"
        case .week: "calendar"
        case .lastSession: "soccerball"
        case .feedback: "hand.raised.fill"
        case .performance: "figure.run"
        case .tests: "stopwatch"
        case .sprints: "bolt.fill"
        case .baseline: "waveform.path.ecg"
        }
    }
}

/// Abschnitte der Heute-Seite (Phase 12.2, E51). Gespeichert wird weiter die Kartenliste (`dashboard.json`, E43) – die
/// Abschnitte werden daraus abgeleitet: Jede Karte gehört zu genau einem Abschnitt, „Heute“ ist Pflicht und steht oben.
nonisolated enum DashboardSection: String, CaseIterable, Sendable {
    case today, week, performance, recent, trends

    /// Frei sortier- und ausblendbar – alles außer „Heute“.
    static let optional: [DashboardSection] = [.week, .performance, .recent, .trends]

    var title: String {
        switch self {
        case .today: String(localized: "Heute")
        case .week: String(localized: "Diese Woche")
        case .performance: String(localized: "Leistung")
        case .recent: String(localized: "Zuletzt")
        case .trends: String(localized: "Trends")
        }
    }

    var symbol: String {
        switch self {
        case .today: "sun.max.fill"
        case .week: "chart.bar.fill"
        case .performance: "figure.run"
        case .recent: "clock.arrow.circlepath"
        case .trends: "waveform.path.ecg"
        }
    }

    /// Alte Karten → Abschnitt. Jede bekannte Karte ist zugeordnet; eine künftige Karte ohne Zuordnung bliebe in der
    /// Datei erhalten und würde nur nicht angezeigt (sicherer Rückfall statt Datenverlust).
    init(card: DashboardCard) {
        switch card {
        case .insights, .readiness, .wellness: self = .today
        case .load, .week, .feedback: self = .week
        case .performance, .tests, .sprints: self = .performance
        case .lastSession: self = .recent
        case .baseline: self = .trends
        }
    }

    var cards: [DashboardCard] { DashboardCard.allCases.filter { DashboardSection(card: $0) == self } }
}

nonisolated extension DashboardLayout {
    /// Optionale Abschnitte in gespeicherter Reihenfolge (erste Karte eines Abschnitts zählt). Die unveränderte
    /// Standard-Kartenliste (auch aus alten Dateien) ergibt die neue Standardfolge Woche · Leistung · Zuletzt · Trends.
    var sectionOrder: [DashboardSection] {
        guard order != DashboardCard.allCases else { return DashboardSection.optional }
        return DashboardSection.optional.sorted { lhs, rhs in
            (order.firstIndex { DashboardSection(card: $0) == lhs } ?? .max) < (order.firstIndex { DashboardSection(card: $0) == rhs } ?? .max)
        }
    }

    /// Sichtbar, solange mindestens eine seiner Karten sichtbar ist. „Heute“ ist immer sichtbar.
    func isVisible(_ section: DashboardSection) -> Bool {
        section == .today || section.cards.contains { !hidden.contains($0) }
    }

    /// Was die Heute-Seite unter dem Hero zeigt.
    var visibleSections: [DashboardSection] { sectionOrder.filter(isVisible) }

    /// Abschnitt ein-/ausblenden = alle seine Karten. „Heute“ lässt sich nicht ausblenden.
    func setting(_ section: DashboardSection, visible: Bool) -> DashboardLayout {
        guard section != .today else { return self }
        var copy = self
        for card in section.cards {
            if visible { copy.hidden.remove(card) } else { copy.hidden.insert(card) }
        }
        return copy
    }

    /// Abschnitte neu ordnen: Kartenliste blockweise neu schreiben (Heute zuerst, Kartenreihenfolge innerhalb bleibt).
    func movingSections(fromOffsets source: IndexSet, toOffset destination: Int) -> DashboardLayout {
        var sections = sectionOrder
        sections.move(fromOffsets: source, toOffset: destination)
        let cards = ([DashboardSection.today] + sections).flatMap { section in order.filter { DashboardSection(card: $0) == section } }
        return DashboardLayout(order: cards, hidden: hidden).sanitized()
    }
}

/// Reihenfolge + ausgeblendete Karten. Bewusst keine Widget-Engine: eine Liste, ein Schalter je Karte.
nonisolated struct DashboardLayout: Equatable, Sendable {
    var order: [DashboardCard]
    var hidden: Set<DashboardCard>

    /// Kalenderwoche standardmäßig aus: dieselbe Woche steckt rollierend in der Wochenbelastung (deren Detail zeigt beides).
    static let standard = DashboardLayout(order: DashboardCard.allCases, hidden: [.week])

    var visible: [DashboardCard] { order.filter { !hidden.contains($0) } }

    /// Jede Karte genau einmal; neue Karten (spätere Version) an ihrer Standardposition eingefügt und sichtbar.
    func sanitized() -> DashboardLayout {
        var seen = Set<DashboardCard>()
        var cards = order.filter { seen.insert($0).inserted }
        for card in DashboardCard.allCases where !seen.contains(card) {
            let standardIndex = DashboardCard.allCases.firstIndex(of: card) ?? 0
            // Hinter die letzte vorhandene Karte, die im Standard davor steht.
            let predecessor = DashboardCard.allCases[..<standardIndex].last { cards.contains($0) }
            let index = predecessor.flatMap { cards.firstIndex(of: $0) }.map { $0 + 1 } ?? 0
            cards.insert(card, at: index)
        }
        return DashboardLayout(order: cards, hidden: hidden)
    }
}

/// Gespeichert als `{"order": ["readiness", …], "hidden": [...]}` – unbekannte Karten fallen weg, fehlende kommen dazu.
nonisolated extension DashboardLayout: Codable {
    private enum CodingKeys: String, CodingKey { case order, hidden }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let order = ((try? c.decodeIfPresent([String].self, forKey: .order)) ?? nil) ?? []
        // Fehlt der Schlüssel, gilt der Standard (Kalenderwoche aus); eine gespeicherte leere Liste bleibt leer.
        let hidden = ((try? c.decodeIfPresent([String].self, forKey: .hidden)) ?? nil)
        self = DashboardLayout(order: order.compactMap(DashboardCard.init(rawValue:)),
                               hidden: hidden.map { Set($0.compactMap(DashboardCard.init(rawValue:))) } ?? DashboardLayout.standard.hidden).sanitized()
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(order.map(\.rawValue), forKey: .order)
        try c.encode(hidden.map(\.rawValue).sorted(), forKey: .hidden)
    }
}

/// `dashboard.json` über JSONFile: fehlt → Standard, unlesbar → nie überschreiben, kaputt → beiseitelegen.
@Observable
final class DashboardLayoutStore {
    static let shared = DashboardLayoutStore()

    private(set) var layout = DashboardLayout.standard
    @ObservationIgnored private let file: JSONFile
    @ObservationIgnored private var canPersist = true
    @ObservationIgnored private var unsaved = false

    init(fileURL: URL = .applicationSupportDirectory.appending(path: "dashboard.json")) {
        file = JSONFile(url: fileURL)
        load()
    }

    func save(_ layout: DashboardLayout) {
        if !canPersist { load() }
        self.layout = layout.sanitized()
        persist()
    }

    func flush() {
        guard unsaved || !canPersist else { return }
        load()
        if unsaved { persist() }
    }

    private func persist() {
        unsaved = !(canPersist && file.write(layout))
    }

    /// Eine ungesicherte Änderung gewinnt gegen die Datei – sie ist der letzte Wille des Nutzers.
    private func load() {
        switch file.read(DashboardLayout.self) {
        case .unreadable:
            canPersist = false
        case .loaded(let stored):
            canPersist = true
            if !unsaved { layout = stored }
        case .missing, .corrupt:
            canPersist = true
        }
    }
}

/// Heute-Seite anpassen (Phase 12.2): Abschnitte ein-/ausblenden und ordnen – gilt sofort. „Heute“ bleibt immer oben.
struct DashboardSettingsView: View {
    @State private var layout = DashboardLayoutStore.shared.layout

    var body: some View {
        List {
            Section {
                Label(DashboardSection.today.title + String(localized: " – Tagesform & Hinweise"), systemImage: DashboardSection.today.symbol)
                    .foregroundStyle(Palette.textSecondary)
            } header: {
                Text("Immer oben")
            }
            Section {
                ForEach(layout.sectionOrder, id: \.self) { section in
                    Toggle(isOn: Binding(
                        get: { layout.isVisible(section) },
                        set: { visible in update { $0 = $0.setting(section, visible: visible) } }
                    )) {
                        Label(section.title, systemImage: section.symbol)
                    }
                }
                .onMove { source, destination in update { $0 = $0.movingSections(fromOffsets: source, toOffset: destination) } }
            } header: {
                Text("Abschnitte")
            } footer: {
                Text("Schalter: Abschnitt zeigen oder ausblenden. Reihenfolge über „Bearbeiten“ ziehen. Ausgeblendete Daten bleiben erhalten und zählen weiter; alles bleibt über Training und Leistung erreichbar.")
            }
            Section {
                Button("Standard wiederherstellen", systemImage: "arrow.counterclockwise") { update { $0 = .standard } }
                    .disabled(layout == .standard)
            }
        }
        .navigationTitle("Heute anpassen")
        .navigationBarTitleDisplayMode(.inline)
        // Sortiergriffe immer sichtbar – kein zweiter „Fertig“-Knopf neben dem des Blatts (Phase 12.9).
        .environment(\.editMode, .constant(.active))
    }

    private func update(_ change: (inout DashboardLayout) -> Void) {
        var changed = layout
        change(&changed)
        DashboardLayoutStore.shared.save(changed)
        layout = DashboardLayoutStore.shared.layout
    }
}
