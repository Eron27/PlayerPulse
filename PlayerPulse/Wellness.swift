import Foundation
import Observation

/// Tägliche Selbsteinschätzung. Skala immer 1 = sehr schlecht … 5 = sehr gut.
nonisolated enum WellnessItem: String, CaseIterable, Codable {
    case energy, fatigue, soreness, mood, overall

    var title: String {
        switch self {
        case .energy: "Energie"
        case .fatigue: "Müdigkeit"
        case .soreness: "Muskelkater"
        case .mood: "Stimmung"
        case .overall: "Befinden"
        }
    }

    /// Bedeutung von 1.
    var lowAnchor: String {
        switch self {
        case .energy: "sehr wenig"
        case .fatigue: "sehr müde"
        case .soreness: "stark"
        case .mood, .overall: "sehr schlecht"
        }
    }

    /// Bedeutung von 5.
    var highAnchor: String {
        switch self {
        case .energy: "sehr viel"
        case .fatigue: "ausgeruht"
        case .soreness: "keiner"
        case .mood, .overall: "sehr gut"
        }
    }

    var lowHint: String {
        switch self {
        case .energy: "Energie niedrig"
        case .fatigue: "Müdigkeit erhöht"
        case .soreness: "Muskelkater erhöht"
        case .mood: "Stimmung niedrig"
        case .overall: "Befinden eingeschränkt"
        }
    }
}

/// Ein Tag Wellness – eigener Datensatz, nicht in HealthKit. Nicht angegebene Werte bleiben nil (nie „schlecht“).
nonisolated struct WellnessEntry: Codable, Equatable {
    static let range = 1...5

    /// "yyyy-MM-dd" im lokalen Kalender (E18) – Zeitzonenwechsel verschieben keine Tage.
    let day: String
    var energy: Int?
    var fatigue: Int?
    var soreness: Int?
    var mood: Int?
    var overall: Int?
    var updatedAt: Date

    init(day: String, values: [WellnessItem: Int], updatedAt: Date = .now) {
        self.day = day
        self.updatedAt = updatedAt
        func valid(_ item: WellnessItem) -> Int? { values[item].flatMap { Self.range.contains($0) ? $0 : nil } }
        energy = valid(.energy)
        fatigue = valid(.fatigue)
        soreness = valid(.soreness)
        mood = valid(.mood)
        overall = valid(.overall)
    }

    private enum CodingKeys: String, CodingKey {
        case day, energy, fatigue, soreness, mood, overall, updatedAt
    }

    /// Ungültige Werte werden beim Lesen zu nil statt die ganze Datei unlesbar zu machen.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func valid(_ key: CodingKeys) -> Int? {
            ((try? c.decodeIfPresent(Int.self, forKey: key)) ?? nil).flatMap { Self.range.contains($0) ? $0 : nil }
        }
        day = try c.decode(String.self, forKey: .day)
        energy = valid(.energy)
        fatigue = valid(.fatigue)
        soreness = valid(.soreness)
        mood = valid(.mood)
        overall = valid(.overall)
        updatedAt = (try? c.decode(Date.self, forKey: .updatedAt)) ?? .distantPast
    }

    func value(_ item: WellnessItem) -> Int? {
        switch item {
        case .energy: energy
        case .fatigue: fatigue
        case .soreness: soreness
        case .mood: mood
        case .overall: overall
        }
    }

    var values: [WellnessItem: Int] {
        Dictionary(uniqueKeysWithValues: WellnessItem.allCases.compactMap { item in value(item).map { (item, $0) } })
    }

    /// Mittel der angegebenen Werte; nil, wenn keiner angegeben ist.
    var average: Double? {
        let given = WellnessItem.allCases.compactMap(value)
        return given.isEmpty ? nil : Double(given.reduce(0, +)) / Double(given.count)
    }

    static func dayKey(_ date: Date, calendar: Calendar) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    /// Tagesbeginn des Schlüssels im angegebenen Kalender.
    func date(calendar: Calendar) -> Date? {
        let parts = day.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3, let date = calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2])),
              Self.dayKey(date, calendar: calendar) == day else { return nil } // „2026-02-31“ nicht still zum 3. März machen
        return calendar.startOfDay(for: date)
    }
}

/// Wellness-Verlauf: Ø der letzten 7 Tage gegen Ø der Tage 7–34.
nonisolated enum WellnessTrend {
    static let threshold = 0.3

    static func trend(_ entries: [WellnessEntry], now: Date = .now, calendar: Calendar = Calendar(identifier: .iso8601)) -> Readiness.Trend? {
        let days = DayCounter(now: now, calendar: calendar)
        let aged = entries.compactMap { entry in
            entry.average.flatMap { average in entry.date(calendar: calendar).flatMap(days.age).map { (age: $0, average: average) } }
        }
        let recent = aged.filter { (0...6).contains($0.age) }.map(\.average)
        let baseline = aged.filter { (7...34).contains($0.age) }.map(\.average)
        guard recent.count >= 2, baseline.count >= 4 else { return nil }
        let difference = recent.reduce(0, +) / Double(recent.count) - baseline.reduce(0, +) / Double(baseline.count)
        let epsilon = 1e-9 // Mittelwerte sind Kommazahlen – Grenzfälle wie 3,3 − 3,0 nicht an Rundung scheitern lassen
        return difference >= threshold - epsilon ? .rising : difference <= -threshold + epsilon ? .falling : .stable
    }
}

/// Eigener Wellness-Speicher (nur iPhone schreibt), ein Eintrag pro Tag.
@Observable
final class WellnessStore {
    static let shared = WellnessStore()

    private(set) var entries: [String: WellnessEntry] = [:]
    @ObservationIgnored private let file: JSONFile
    @ObservationIgnored private var canPersist = true
    @ObservationIgnored private var unsaved = false

    init(fileURL: URL = .applicationSupportDirectory.appending(path: "wellness.json")) {
        file = JSONFile(url: fileURL)
        load()
    }

    /// Überschreibt den Tag; ein Eintrag ohne Werte löscht ihn.
    func save(_ entry: WellnessEntry) {
        if !canPersist { load() }
        entries[entry.day] = entry.average == nil ? nil : entry
        persist()
    }

    /// Beim Aktivieren: gesperrte Datei nachladen, ungesicherte Änderungen schreiben.
    func flush() {
        guard unsaved || !canPersist else { return }
        load()
        if unsaved { persist() }
    }

    private func persist() {
        unsaved = !(canPersist && file.write(Array(entries.values).sorted { $0.day < $1.day }))
    }

    /// Datei unter den Speicher mischen: Einträge im Speicher sind neuer und gewinnen.
    private func load() {
        switch file.read([WellnessEntry].self) {
        case .unreadable:
            canPersist = false
        case .loaded(let stored):
            canPersist = true
            let fromFile = Dictionary(stored.map { ($0.day, $0) }, uniquingKeysWith: { _, last in last })
            entries = fromFile.merging(entries) { _, current in current }
        case .missing, .corrupt:
            canPersist = true
        }
    }
}
