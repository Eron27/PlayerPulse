import Foundation
import Observation

/// Tägliche Selbsteinschätzung nach dem im Fußball üblichen Fragebogen (McLean 2010).
/// Skala immer 1 = sehr schlecht … 5 = sehr gut. Rohwerte sind Speicherschlüssel und ändern sich nie (E9-Regel).
nonisolated enum WellnessItem: String, CaseIterable, Codable {
    case fatigue, sleepQuality, soreness, stress, mood

    var title: String {
        switch self {
        case .fatigue: String(localized: "Müdigkeit")
        case .sleepQuality: String(localized: "Schlafqualität")
        case .soreness: String(localized: "Muskelkater")
        case .stress: String(localized: "Stress")
        case .mood: String(localized: "Stimmung")
        }
    }

    /// Bedeutung von 1.
    var lowAnchor: String {
        switch self {
        case .fatigue: String(localized: "sehr müde")
        case .sleepQuality: String(localized: "sehr schlecht")
        case .soreness: String(localized: "stark")
        case .stress: String(localized: "sehr gestresst")
        case .mood: String(localized: "sehr schlecht")
        }
    }

    /// Bedeutung von 5.
    var highAnchor: String {
        switch self {
        case .fatigue: String(localized: "ausgeruht")
        case .sleepQuality: String(localized: "sehr gut")
        case .soreness: String(localized: "keiner")
        case .stress: String(localized: "entspannt")
        case .mood: String(localized: "sehr gut")
        }
    }

    var lowHint: String {
        switch self {
        case .fatigue: String(localized: "Müdigkeit erhöht")
        case .sleepQuality: String(localized: "Schlafqualität niedrig")
        case .soreness: String(localized: "Muskelkater erhöht")
        case .stress: String(localized: "Stress erhöht")
        case .mood: String(localized: "Stimmung niedrig")
        }
    }
}

/// Ein Tag Wellness – eigener Datensatz, nicht in HealthKit. Nicht angegebene Werte bleiben nil (nie „schlecht“).
nonisolated struct WellnessEntry: Codable, Equatable {
    static let range = 1...5
    /// Fragen des ersten Bogens (bis Phase 4.5), die nicht mehr gestellt werden.
    static let retiredKeys = ["energy", "overall"]

    /// "yyyy-MM-dd" im lokalen Kalender (E18) – Zeitzonenwechsel verschieben keine Tage.
    let day: String
    var fatigue: Int?
    var sleepQuality: Int?
    var soreness: Int?
    var stress: Int?
    var mood: Int?
    var updatedAt: Date
    /// Werte nicht mehr gestellter Fragen (Energie, Befinden): unverändert aufbewahrt, nie in neue Fragen umgedeutet,
    /// nicht Teil der Bewertung. Ein neu gespeicherter Tag ersetzt sie.
    var retired: [String: Int] = [:]

    init(day: String, values: [WellnessItem: Int], updatedAt: Date = .now) {
        self.day = day
        self.updatedAt = updatedAt
        func valid(_ item: WellnessItem) -> Int? { values[item].flatMap { Self.range.contains($0) ? $0 : nil } }
        fatigue = valid(.fatigue)
        sleepQuality = valid(.sleepQuality)
        soreness = valid(.soreness)
        stress = valid(.stress)
        mood = valid(.mood)
    }

    private enum CodingKeys: String, CodingKey {
        case day, fatigue, sleepQuality, soreness, stress, mood, updatedAt, retired
        case energy, overall // nur lesen: erster Bogen
    }

    /// Ungültige Werte werden beim Lesen zu nil statt die ganze Datei unlesbar zu machen.
    /// Einträge des ersten Bogens: Müdigkeit, Muskelkater, Stimmung gelten unverändert weiter (gleiche Bedeutung),
    /// Energie/Befinden wandern nach `retired`.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func valid(_ key: CodingKeys) -> Int? {
            ((try? c.decodeIfPresent(Int.self, forKey: key)) ?? nil).flatMap { Self.range.contains($0) ? $0 : nil }
        }
        day = try c.decode(String.self, forKey: .day)
        fatigue = valid(.fatigue)
        sleepQuality = valid(.sleepQuality)
        soreness = valid(.soreness)
        stress = valid(.stress)
        mood = valid(.mood)
        updatedAt = (try? c.decode(Date.self, forKey: .updatedAt)) ?? .distantPast
        var retired = ((try? c.decodeIfPresent([String: Int].self, forKey: .retired)) ?? nil) ?? [:]
        if let energy = valid(.energy) { retired["energy"] = energy }
        if let overall = valid(.overall) { retired["overall"] = overall }
        self.retired = retired.filter { Self.retiredKeys.contains($0.key) && Self.range.contains($0.value) }
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(day, forKey: .day)
        try c.encodeIfPresent(fatigue, forKey: .fatigue)
        try c.encodeIfPresent(sleepQuality, forKey: .sleepQuality)
        try c.encodeIfPresent(soreness, forKey: .soreness)
        try c.encodeIfPresent(stress, forKey: .stress)
        try c.encodeIfPresent(mood, forKey: .mood)
        try c.encode(updatedAt, forKey: .updatedAt)
        if !retired.isEmpty { try c.encode(retired, forKey: .retired) }
    }

    func value(_ item: WellnessItem) -> Int? {
        switch item {
        case .fatigue: fatigue
        case .sleepQuality: sleepQuality
        case .soreness: soreness
        case .stress: stress
        case .mood: mood
        }
    }

    var values: [WellnessItem: Int] {
        Dictionary(uniqueKeysWithValues: WellnessItem.allCases.compactMap { item in value(item).map { (item, $0) } })
    }

    /// Mittel der angegebenen Werte des aktuellen Bogens; nil, wenn keiner angegeben ist.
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
