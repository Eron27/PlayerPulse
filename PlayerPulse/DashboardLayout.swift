import Observation
import SwiftUI

/// Karten der Übersicht (Phase 9.9, E43). Rohwerte gespeichert – nie umbenennen, nur anhängen.
nonisolated enum DashboardCard: String, CaseIterable, Codable, Sendable {
    /// „Heute für dich“ (E44) zuerst – neue Karten erscheinen bei alten Dateien an ihrer Standardposition.
    case insights
    case readiness, wellness, load, week, lastSession, feedback, performance, tests, sprints, baseline

    var title: String {
        switch self {
        case .insights: "Heute für dich"
        case .readiness: "Bereitschaft"
        case .wellness: "Wellness"
        case .load: "Wochenbelastung"
        case .week: "Kalenderwoche"
        case .lastSession: "Letzte Einheit"
        case .feedback: "Eigene Einschätzung (RPE)"
        case .performance: "Performance Index"
        case .tests: "Leistungstests"
        case .sprints: "Sprints"
        case .baseline: "Dein Normalwert"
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

/// Karten ein-/ausblenden und ordnen – gilt sofort.
struct DashboardSettingsView: View {
    @State private var layout = DashboardLayoutStore.shared.layout

    var body: some View {
        List {
            Section {
                ForEach(layout.order, id: \.self) { card in
                    Toggle(isOn: Binding(
                        get: { !layout.hidden.contains(card) },
                        set: { visible in update { if visible { $0.hidden.remove(card) } else { $0.hidden.insert(card) } } }
                    )) {
                        Label(card.title, systemImage: card.symbol)
                    }
                }
                .onMove { source, destination in update { $0.order.move(fromOffsets: source, toOffset: destination) } }
            } header: {
                Text("Karten")
            } footer: {
                Text("Schalter: Karte zeigen oder ausblenden. Reihenfolge über „Bearbeiten“ ziehen. Ausgeblendete Daten bleiben erhalten und zählen weiter.")
            }
            Section {
                Button("Standard wiederherstellen", systemImage: "arrow.counterclockwise") { update { $0 = .standard } }
                    .disabled(layout == .standard)
            }
        }
        .navigationTitle("Übersicht anpassen")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { EditButton() }
    }

    private func update(_ change: (inout DashboardLayout) -> Void) {
        var changed = layout
        change(&changed)
        DashboardLayoutStore.shared.save(changed)
        layout = DashboardLayoutStore.shared.layout
    }
}
