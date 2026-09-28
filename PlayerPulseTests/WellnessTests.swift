import Foundation
import Testing
@testable import PlayerPulse

// Wie RecoveryTests: Mittwoch 28.10.2026 12:00 MEZ, drei Tage nach der Zeitumstellung (So 25.10.).
// Wellness-Tage sind Schlüssel "yyyy-MM-dd" im lokalen Kalender; „Tag d“ = d Tage vor heute.

private let berlin = calendar("Europe/Berlin")
private let now = berlin.date(from: DateComponents(year: 2026, month: 10, day: 28, hour: 12))!

private func calendar(_ zone: String) -> Calendar {
    var calendar = Calendar(identifier: .iso8601)
    calendar.timeZone = TimeZone(identifier: zone)!
    return calendar
}

private func day(_ daysAgo: Int, _ hour: Int = 12) -> Date {
    berlin.date(bySettingHour: hour, minute: 0, second: 0, of: berlin.date(byAdding: .day, value: -daysAgo, to: now)!)!
}

private func key(_ daysAgo: Int) -> String {
    WellnessEntry.dayKey(day(daysAgo), calendar: berlin)
}

private func entry(_ daysAgo: Int, _ values: [WellnessItem: Int]) -> WellnessEntry {
    WellnessEntry(day: key(daysAgo), values: values, updatedAt: day(daysAgo))
}

/// Alle fünf Werte angegeben, Summe `sum` (5…25) → average = sum / 5.
private func entry(_ daysAgo: Int, sum: Int) -> WellnessEntry {
    let base = sum / 5, extra = sum % 5
    return entry(daysAgo, Dictionary(uniqueKeysWithValues: WellnessItem.allCases.enumerated().map { ($1, base + ($0 < extra ? 1 : 0)) }))
}

// MARK: - Eintrag

struct WellnessEntryTests {
    @Test func itemsTitlesAndHints() {
        #expect(WellnessItem.allCases.map(\.title) == ["Müdigkeit", "Schlafqualität", "Muskelkater", "Stress", "Stimmung"])
        #expect(WellnessItem.allCases.map(\.lowHint)
            == ["Müdigkeit erhöht", "Schlafqualität niedrig", "Muskelkater erhöht", "Stress erhöht", "Stimmung niedrig"])
        // Rohwerte sind Speicherschlüssel: Müdigkeit, Muskelkater, Stimmung bleiben die des ersten Bogens.
        #expect(WellnessItem.allCases.map(\.rawValue) == ["fatigue", "sleepQuality", "soreness", "stress", "mood"])
    }

    /// Jede Angabe landet genau in ihrem Feld (keine vertauschten Zuordnungen).
    @Test(arguments: WellnessItem.allCases)
    func eachItemIsStoredInItsOwnField(item: WellnessItem) {
        let single = WellnessEntry(day: "2026-10-28", values: [item: 2])
        for other in WellnessItem.allCases {
            #expect(single.value(other) == (other == item ? 2 : nil), "\(other)")
        }
        #expect(single.average == 2)
    }

    /// Skala 1…5: Grenzen gelten, alles außerhalb wird nil – nie auf 1 oder 5 geklemmt.
    @Test func extremeValuesAreKeptInvalidOnesDropped() {
        #expect(WellnessEntry.range == 1...5)
        let entry = WellnessEntry(day: "2026-10-28", values: [.sleepQuality: 1, .fatigue: 5, .soreness: 0, .mood: 6, .stress: -1])
        #expect(entry.value(.sleepQuality) == 1)
        #expect(entry.value(.fatigue) == 5)
        #expect(entry.value(.soreness) == nil)
        #expect(entry.value(.mood) == nil)
        #expect(entry.value(.stress) == nil)
        #expect(entry.average == 3)
    }

    /// Nicht angegeben ist nicht schlecht: der Schnitt kommt nur aus den angegebenen Werten.
    @Test func missingItemsDoNotLowerTheAverage() {
        #expect(WellnessEntry(day: "2026-10-28", values: [.mood: 5]).average == 5)
        #expect(WellnessEntry(day: "2026-10-28", values: [.sleepQuality: 2, .mood: 5]).average == 3.5)
        #expect(WellnessEntry(day: "2026-10-28", values: [:]).average == nil)
        #expect(WellnessEntry(day: "2026-10-28", values: [.sleepQuality: 0, .mood: 9]).average == nil)
    }

    /// Ältere/neuere App-Versionen: ungültige Werte werden nil, unbekannte Felder ignoriert – nie ein Lesefehler.
    @Test func decodingDropsInvalidValuesAndIgnoresUnknownFields() throws {
        let json = #"{"day":"2026-10-28","sleepQuality":0,"fatigue":6,"soreness":-1,"mood":3,"stress":5,"updatedAt":0,"unknown":4}"#
        let entry = try JSONDecoder().decode(WellnessEntry.self, from: Data(json.utf8))
        #expect(entry.day == "2026-10-28")
        #expect([entry.sleepQuality, entry.fatigue, entry.soreness] == [nil, nil, nil])
        #expect(entry.mood == 3)
        #expect(entry.stress == 5)
        #expect(entry.average == 4)
        #expect(entry.retired.isEmpty)

        let sparse = try JSONDecoder().decode(WellnessEntry.self, from: Data(#"{"day":"2026-10-28","mood":2,"sleepQuality":"gut","updatedAt":0}"#.utf8))
        #expect(sparse.value(.mood) == 2)
        #expect(sparse.value(.sleepQuality) == nil)
        #expect(sparse.average == 2)
    }

    /// Einträge des ersten Bogens (bis Phase 4.5): Müdigkeit, Muskelkater, Stimmung gelten unverändert weiter;
    /// Energie und Befinden werden nie umgedeutet, bleiben aber erhalten (auch über Speichern/Laden) und zählen nicht.
    @Test func firstQuestionnaireEntriesStayCompatible() throws {
        let old = #"{"day":"2026-10-27","energy":4,"fatigue":3,"soreness":4,"mood":5,"overall":2,"updatedAt":0}"#
        let entry = try JSONDecoder().decode(WellnessEntry.self, from: Data(old.utf8))
        #expect(entry.values == [.fatigue: 3, .soreness: 4, .mood: 5])
        #expect(entry.sleepQuality == nil && entry.stress == nil)
        #expect(entry.average == 4) // ohne Energie/Befinden
        #expect(entry.retired == ["energy": 4, "overall": 2])

        let rewritten = try JSONEncoder().encode(entry)
        let object = try #require(JSONSerialization.jsonObject(with: rewritten) as? [String: Any])
        #expect(object["energy"] == nil && object["overall"] == nil) // nicht mehr als aktive Fragen geschrieben
        #expect(try JSONDecoder().decode(WellnessEntry.self, from: rewritten) == entry)

        // Ungültige alte Werte werden auch beim Aufbewahren verworfen; fremde Schlüssel in `retired` ebenso.
        let invalid = #"{"day":"2026-10-27","energy":9,"overall":0,"updatedAt":0,"retired":{"energy":3,"x":2}}"#
        let cleaned = try JSONDecoder().decode(WellnessEntry.self, from: Data(invalid.utf8))
        #expect(cleaned.retired == ["energy": 3])
        #expect(cleaned.average == nil)
    }

    /// Ein Tag nur mit alten Werten (kein aktueller Wert) zählt nicht als Wellness-Faktor.
    @Test func dayWithOnlyRetiredValuesIsIgnoredByReadiness() throws {
        let old = #"{"day":"\#(key(0))","energy":1,"overall":1,"updatedAt":0}"#
        let entry = try JSONDecoder().decode(WellnessEntry.self, from: Data(old.utf8))
        #expect(entry.average == nil)
        let readiness = Readiness(trainings: [], ratings: [:], health: RecoveryData(), wellness: [entry], now: now, calendar: berlin)
        #expect(!readiness.factors.contains { $0.kind == .wellness })
    }

    @Test func encodingRoundTrips() throws {
        let original = entry(0, [.sleepQuality: 1, .soreness: 5, .stress: 3])
        let decoded = try JSONDecoder().decode(WellnessEntry.self, from: JSONEncoder().encode(original))
        #expect(decoded == original)
    }

    // MARK: Tagesschlüssel

    @Test func dayKeyIsLocalCalendarDate() {
        #expect(WellnessEntry.dayKey(now, calendar: berlin) == "2026-10-28")
        #expect(key(0) == "2026-10-28")
        #expect(WellnessEntry.dayKey(day(0, 0), calendar: berlin) == WellnessEntry.dayKey(berlin.date(bySettingHour: 23, minute: 59, second: 59, of: now)!, calendar: berlin))
        // Derselbe Zeitpunkt (00:30 MEZ = 23:30 UTC am Vortag) ist in zwei Zeitzonen ein anderer Tag.
        let justAfterMidnight = berlin.date(bySettingHour: 0, minute: 30, second: 0, of: now)!
        #expect(WellnessEntry.dayKey(justAfterMidnight, calendar: calendar("UTC")) == "2026-10-27")
    }

    /// Kalenderjahr, nicht Jahr der Kalenderwoche („YYYY“-Falle): Mo 29.12.2025 und Fr 1.1.2027.
    @Test func dayKeyUsesCalendarYearAtYearBoundaries() {
        for (y, m, d) in [(2025, 12, 29), (2026, 1, 1), (2026, 12, 31), (2027, 1, 1)] {
            let date = berlin.date(from: DateComponents(year: y, month: m, day: d, hour: 12))!
            #expect(WellnessEntry.dayKey(date, calendar: berlin) == String(format: "%04d-%02d-%02d", y, m, d))
        }
    }

    /// Zeitumstellung: Der 25-h-Tag (25.10.) und der 23-h-Tag (29.03.) sind je genau ein Schlüssel;
    /// date(calendar:) liefert deren Tagesbeginn, der wieder zum selben Schlüssel führt.
    @Test(arguments: ["2026-10-25", "2026-03-29"])
    func dstDayIsOneKey(key: String) throws {
        let parts = key.split(separator: "-").map { Int($0)! }
        let start = berlin.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))!
        let next = berlin.date(byAdding: .day, value: 1, to: start)!
        #expect(next.timeIntervalSince(start) != 24 * 3600) // wirklich ein Umstellungstag
        for offset in stride(from: 0.0, to: next.timeIntervalSince(start), by: 900) {
            #expect(WellnessEntry.dayKey(start.addingTimeInterval(offset), calendar: berlin) == key, "+\(offset) s")
        }
        #expect(WellnessEntry.dayKey(start.addingTimeInterval(-1), calendar: berlin) != key)
        #expect(WellnessEntry.dayKey(next, calendar: berlin) != key)
        #expect(WellnessEntry(day: key, values: [.mood: 3]).date(calendar: berlin) == start)
    }

    /// Schlüssel → Tagesbeginn → Schlüssel für jeden Tag 2026, auch in Zonen mit Sommerzeit um Mitternacht (Santiago)
    /// und an der Datumsgrenze.
    @Test(arguments: ["Europe/Berlin", "America/Santiago", "UTC", "Pacific/Kiritimati", "Pacific/Pago_Pago"])
    func dayKeyAndDateRoundTrip(zone: String) throws {
        let calendar = calendar(zone)
        var noon = calendar.date(from: DateComponents(year: 2026, month: 1, day: 1, hour: 12))!
        for _ in 0..<365 {
            let key = WellnessEntry.dayKey(noon, calendar: calendar)
            let start = try #require(WellnessEntry(day: key, values: [:]).date(calendar: calendar), "\(key)")
            #expect(start == calendar.startOfDay(for: noon), "\(key)")
            #expect(WellnessEntry.dayKey(start, calendar: calendar) == key)
            noon = calendar.date(byAdding: .day, value: 1, to: noon)!
        }
    }

    @Test func invalidDayKeyHasNoDate() {
        for key in ["", "heute", "2026-10", "2026-10-28-01", "abcd-ef-gh"] {
            #expect(WellnessEntry(day: key, values: [.mood: 3]).date(calendar: berlin) == nil, "\(key)")
        }
    }
}

// MARK: - Trend

struct WellnessTrendTests {
    /// Aktuell: 2 Einträge (Tage 0, 3 – über die Zeitumstellung); Basis: 4 Einträge (Tage 7, 10, 20, 34).
    private func trend(recent: [Int], usual: Int = 20, recentDays: [Int] = [0, 3], usualDays: [Int] = [7, 10, 20, 34],
                       extra: [WellnessEntry] = []) -> Readiness.Trend? {
        let entries = zip(recentDays, recent).map { entry($0, sum: $1) } + usualDays.map { entry($0, sum: usual) } + extra
        return WellnessTrend.trend(entries, now: now, calendar: berlin)
    }

    @Test func risingFallingStable() {
        #expect(trend(recent: [25, 25]) == .rising)
        #expect(trend(recent: [10, 10]) == .falling)
        #expect(trend(recent: [20, 20]) == .stable)
    }

    /// Grenze genau ± Schwelle – mit Kommazahlen wie 4,2 und 4,4 (Ø 4,3 − 4,0 ist in Double 0,2999…).
    @Test func thresholdIsInclusiveDespiteRounding() {
        let tenths = Int((WellnessTrend.threshold * 10).rounded()) // Ø zweier Einträge mit je 5 Werten: Schritte von 0,1
        let up = 40 + tenths, down = 40 - tenths
        #expect(trend(recent: [up / 2, up - up / 2]) == .rising)
        #expect(trend(recent: [(up - 1) / 2, up - 1 - (up - 1) / 2]) == .stable)
        #expect(trend(recent: [down / 2, down - down / 2]) == .falling)
        #expect(trend(recent: [(down + 1) / 2, down + 1 - (down + 1) / 2]) == .stable)
    }

    @Test func needsTwoRecentAndFourUsualDays() {
        #expect(trend(recent: [25], recentDays: [0]) == nil)
        #expect(trend(recent: [25, 25], usualDays: [7, 10, 20]) == nil)
        #expect(trend(recent: [25, 25], usualDays: [7, 10, 20, 35]) == nil) // Tag 35 zählt nicht mehr
        #expect(trend(recent: [], recentDays: []) == nil)
        #expect(WellnessTrend.trend([], now: now, calendar: berlin) == nil)
    }

    /// Tag 6 ist aktuell, Tag 7 Basis.
    @Test func windowBoundaries() {
        #expect(trend(recent: [25, 25], recentDays: [0, 6]) == .rising)
        #expect(trend(recent: [25, 25], recentDays: [0, 7]) == nil) // Tag 7 zählt zur Basis → nur 1 aktueller Eintrag
    }

    /// Einträge ohne Werte und Einträge in der Zukunft zählen nicht mit.
    @Test func emptyAndFutureEntriesAreIgnored() {
        #expect(trend(recent: [25], recentDays: [0], extra: [entry(1, [:])]) == nil)
        #expect(trend(recent: [25], recentDays: [0], extra: [entry(-1, sum: 25)]) == nil)
    }
}

// MARK: - Datei

/// Jeder Test bekommt ein eigenes, noch nicht angelegtes Verzeichnis – wie Application Support beim ersten Start.
final class JSONFileTests {
    private let directory = FileManager.default.temporaryDirectory.appending(path: "JSONFileTests-\(UUID().uuidString)")
    private var url: URL { directory.appending(path: "data.json") }

    deinit {
        try? FileManager.default.removeItem(at: directory)
    }

    private func state(_ read: JSONFile.Read<[Int]>) -> String {
        switch read {
        case .missing: "missing"
        case .unreadable: "unreadable"
        case .corrupt: "corrupt"
        case .loaded(let value): "loaded \(value)"
        }
    }

    private func others() throws -> [URL] {
        try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent != url.lastPathComponent }
    }

    @Test func missingFileIsMissingAndNotCreated() {
        #expect(state(JSONFile(url: url).read([Int].self)) == "missing")
        #expect(!FileManager.default.fileExists(atPath: directory.path))
    }

    /// Schreiben legt fehlende Ordner an; Lesen liefert denselben Wert.
    @Test func writeThenReadRoundTrips() {
        #expect(JSONFile(url: url).write([3, 1, 2]))
        #expect(state(JSONFile(url: url).read([Int].self)) == "loaded [3, 1, 2]")
    }

    /// Kaputt (auch: gültiges JSON mit falschem Typ) → beiseitegelegt als "<name>.corrupt-<UUID>.json", Inhalt erhalten.
    @Test(arguments: ["kaputt", #"{"a":1}"#])
    func corruptFileIsMovedAside(content: String) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try Data(content.utf8).write(to: url)
        #expect(state(JSONFile(url: url).read([Int].self)) == "corrupt")
        #expect(!FileManager.default.fileExists(atPath: url.path))
        let backups = try others()
        #expect(backups.count == 1)
        let name = try #require(backups.first).lastPathComponent
        #expect(name.hasPrefix("data.corrupt-") && name.hasSuffix(".json"))
        #expect(UUID(uuidString: String(name.dropFirst("data.corrupt-".count).dropLast(".json".count))) != nil, "\(name)")
        #expect(try Data(contentsOf: try #require(backups.first)) == Data(content.utf8))
    }

    /// Zwei kaputte Dateien nacheinander → zwei Sicherungen, keine verdrängt die andere.
    @Test func secondCorruptionKeepsFirstBackup() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        for content in ["kaputt 1", "kaputt 2"] {
            try Data(content.utf8).write(to: url)
            #expect(state(JSONFile(url: url).read([Int].self)) == "corrupt")
        }
        #expect(Set(try others().map { try Data(contentsOf: $0) }) == [Data("kaputt 1".utf8), Data("kaputt 2".utf8)])
    }

    /// Unlesbar (z. B. vor dem ersten Entsperren) → weder verschoben noch verändert.
    @Test func unreadableFileStaysUntouched() throws {
        #expect(JSONFile(url: url).write([1]))
        let bytes = try Data(contentsOf: url)
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: url.path)
        #expect(state(JSONFile(url: url).read([Int].self)) == "unreadable")
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: url.path)
        #expect(try Data(contentsOf: url) == bytes)
        #expect(try others().isEmpty)
    }

    @Test func failedWriteReturnsFalse() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try Data("Datei statt Ordner".utf8).write(to: directory.appending(path: "blocked"))
        #expect(!JSONFile(url: directory.appending(path: "blocked/data.json")).write([1]))
    }
}

// MARK: - Speicher

@MainActor
final class WellnessStoreTests {
    private let directory = FileManager.default.temporaryDirectory.appending(path: "WellnessStoreTests-\(UUID().uuidString)")
    private var fileURL: URL { directory.appending(path: "wellness.json") }

    deinit {
        try? FileManager.default.removeItem(at: directory) // löscht auch eine auf 000 gesetzte Datei (Ordner bleibt schreibbar)
    }

    private func relaunch() -> [String: WellnessEntry] {
        WellnessStore(fileURL: fileURL).entries
    }

    private func setPermissions(_ permissions: Int) throws {
        try FileManager.default.setAttributes([.posixPermissions: permissions], ofItemAtPath: fileURL.path)
    }

    @Test func missingFileMeansEmpty() {
        #expect(WellnessStore(fileURL: fileURL).entries.isEmpty)
    }

    /// Mehrere Tage, je ein Eintrag; eine neue Instanz (= App-Neustart) liest dieselben Daten.
    @Test func entriesSurviveRelaunch() {
        let store = WellnessStore(fileURL: fileURL)
        let today = entry(0, [.sleepQuality: 1, .mood: 5]), yesterday = entry(1, [.soreness: 3])
        store.save(today)
        store.save(yesterday)
        let expected = [today.day: today, yesterday.day: yesterday]
        #expect(store.entries == expected)
        #expect(relaunch() == expected)
    }

    /// Ein Eintrag pro Tag: erneutes Speichern überschreibt komplett (auch weggelassene Werte).
    @Test func savingSameDayOverwrites() {
        let store = WellnessStore(fileURL: fileURL)
        store.save(entry(0, [.sleepQuality: 2, .mood: 2]))
        let corrected = entry(0, [.sleepQuality: 4])
        store.save(corrected)
        #expect(store.entries == [corrected.day: corrected])
        #expect(relaunch() == [corrected.day: corrected])
    }

    /// Ein Eintrag ohne (gültige) Werte löscht den Tag – andere Tage bleiben.
    @Test(arguments: [[WellnessItem: Int](), [.sleepQuality: 0, .mood: 6]])
    func entryWithoutValuesDeletesDay(values: [WellnessItem: Int]) {
        let store = WellnessStore(fileURL: fileURL)
        let yesterday = entry(1, [.mood: 3])
        store.save(yesterday)
        store.save(entry(0, [.mood: 4]))
        store.save(entry(0, values))
        #expect(store.entries == [yesterday.day: yesterday])
        #expect(relaunch() == [yesterday.day: yesterday])
    }

    /// Kaputte Datei → leer starten, Datei beiseitelegen; Speichern danach schreibt eine neue, gültige Datei.
    @Test func corruptFileIsMovedAsideThenReplaced() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let bytes = Data(#"[{"day":42}]"#.utf8)
        try bytes.write(to: fileURL)
        let store = WellnessStore(fileURL: fileURL)
        #expect(store.entries.isEmpty)
        let fresh = entry(0, [.mood: 4])
        store.save(fresh)
        #expect(relaunch() == [fresh.day: fresh])
        let backups = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent.hasPrefix("wellness.corrupt-") }
        #expect(try backups.map { try Data(contentsOf: $0) } == [bytes])
    }

    /// Unlesbare Datei wird nie überschrieben; sobald sie wieder lesbar ist, wird zusammengeführt statt verdrängt.
    @Test func unreadableFileIsNeverOverwritten() throws {
        let stored = entry(3, [.mood: 3]), replaced = entry(2, [.mood: 1])
        let original = WellnessStore(fileURL: fileURL)
        original.save(stored)
        original.save(replaced)
        let bytes = try Data(contentsOf: fileURL)

        try setPermissions(0o000)
        let store = WellnessStore(fileURL: fileURL)
        #expect(store.entries.isEmpty)
        let whileLocked = entry(2, [.sleepQuality: 5]) // derselbe Tag wie in der Datei – die neuere Eingabe gewinnt
        store.save(whileLocked)
        #expect(store.entries[whileLocked.day] == whileLocked) // die Anzeige zeigt die Eingabe sofort
        try setPermissions(0o644)
        #expect(try Data(contentsOf: fileURL) == bytes)

        let afterUnlock = entry(0, [.stress: 4])
        store.save(afterUnlock)
        let expected = [stored.day: stored, whileLocked.day: whileLocked, afterUnlock.day: afterUnlock]
        #expect(store.entries == expected)
        #expect(relaunch() == expected)
    }
}
