import Foundation
import Observation

// MARK: Modell (E40)

/// Standardisierte Leistungstests. Test + Protokollversion + Messmethode = eine Reihe: Verglichen wird nur innerhalb einer
/// Reihe – geänderte Protokolle oder andere Methoden nie in eine Linie mischen. Nichts geschätzt, keine Normwerte.
nonisolated enum PerformanceTestType: String, Codable, CaseIterable, Identifiable, Sendable {
    case sprint30, submaxRun, yoyoIR1, yoyoIR2

    var id: Self { self }

    var title: String {
        switch self {
        case .sprint30: "30-m-Sprint"
        case .submaxRun: "Submax-Lauf"
        case .yoyoIR1: String(localized: "Yo-Yo IR1")
        case .yoyoIR2: String(localized: "Yo-Yo IR2")
        }
    }

    var symbol: String {
        switch self {
        case .sprint30: "bolt.fill"
        case .submaxRun: "heart.fill"
        case .yoyoIR1, .yoyoIR2: "arrow.left.arrow.right"
        }
    }

    /// Aktuelle Protokollversion – ein geänderter Ablauf bekommt eine neue Nummer und damit eine neue Reihe.
    var protocolVersion: Int {
        switch self {
        case .submaxRun: SubmaxProtocol.version
        case .sprint30, .yoyoIR1, .yoyoIR2: 1
        }
    }

    /// Wählbare Messmethoden; die erste ist die standardisierte.
    var methods: [TestMethod] {
        switch self {
        case .sprint30: [.timingGates, .handTimed, .other]
        case .submaxRun: [.appleWatch, .other]
        case .yoyoIR1, .yoyoIR2: [.officialAudio, .other]
        }
    }

    /// Index-Faktor, den ein standardisierter Test ersetzt (E40); nil = nur eigener Verlauf.
    var factor: PerformanceFactorKind? {
        switch self {
        case .sprint30: .speed
        case .yoyoIR1: .aerobic
        case .submaxRun, .yoyoIR2: nil
        }
    }

    /// Yo-Yo: Distanz – mehr ist besser. Sprint (Zeit) und Submax (Belastungs-HF): niedriger.
    var higherIsBetter: Bool { self == .yoyoIR1 || self == .yoyoIR2 }

    /// Kleinste Veränderung, die als echt gilt: Nachweisgrenze ≈ 1,8 × typischer Fehler (Vorgehen wie Shushan et al. 2023;
    /// Herleitung in docs/performance-evidence.md) – darunter „im Bereich der Messgenauigkeit“. Dieselben Werte sind die
    /// Index-Toleranz. Die HF-Erholung wird nicht bewertet (typischer Fehler ~25 %).
    func meaningfulChange(at value: Double, method: TestMethod) -> Double {
        switch self {
        case .sprint30: method == .timingGates ? 0.08 : 0.35
        case .submaxRun: value * 0.03
        case .yoyoIR1: value * 0.10
        case .yoyoIR2: value * 0.15
        }
    }

    var resultTitle: String {
        switch self {
        case .sprint30: String(localized: "Bestzeit")
        case .submaxRun: "Belastungs-HF"
        case .yoyoIR1, .yoyoIR2: String(localized: "Distanz")
        }
    }

    /// Beim Submax-Lauf bewusst kein „Bestwert“: Eine niedrige HF kann auch Müdigkeit bedeuten.
    var bestTitle: String {
        switch self {
        case .sprint30: String(localized: "Bestzeit")
        case .submaxRun: String(localized: "Niedrigste Belastungs-HF")
        case .yoyoIR1, .yoyoIR2: String(localized: "Bestwert")
        }
    }

    func format(_ value: Double) -> String {
        switch self {
        case .sprint30: value.formatted(.number.precision(.fractionLength(2))) + " s"
        case .submaxRun: String(localized: "\(Int(value.rounded())) bpm")
        case .yoyoIR1, .yoyoIR2: String(localized: "\(Int(value.rounded())) m")
        }
    }

    /// „−0,08 s“, „+120 m“.
    func formatDelta(_ delta: Double) -> String {
        (delta < 0 ? "−" : "+") + format(abs(delta))
    }

    var comparabilityHint: String {
        switch self {
        case .sprint30: String(localized: "Vergleiche den Wert möglichst unter ähnlichen Bedingungen. Wind, Untergrund, Schuhe, Müdigkeit und Messmethode können das Ergebnis beeinflussen.")
        case .submaxRun: String(localized: "Vergleiche den Wert möglichst unter ähnlichen Bedingungen: gleiche Tageszeit, ausgeruht, ähnliche Temperatur. Hitze, Müdigkeit, Flüssigkeit, Koffein und der Sitz der Uhr beeinflussen die Herzfrequenz.")
        case .yoyoIR1, .yoyoIR2: String(localized: "Vergleiche den Wert möglichst unter ähnlichen Bedingungen. Untergrund, Schuhe, Müdigkeit, Temperatur, Audioquelle und Streckenmarkierung können das Ergebnis beeinflussen.")
        }
    }

    /// Kurzprotokoll zum Nachlesen vor dem Test.
    var protocolSteps: [String] {
        switch self {
        case .sprint30: [
            String(localized: "Aufwärmen: 5 min einlaufen, 3 Steigerungsläufe – ausgeruht testen, nicht nach Training oder Spiel."),
            String(localized: "Stehender Start aus Schrittstellung, vorderer Fuß 0,5 m hinter der Startlinie, kein Anlaufen."),
            String(localized: "30 m durchsprinten – die Zeit endet an der 30-m-Linie."),
            String(localized: "3 Versuche, dazwischen mindestens 3 Minuten Pause."),
            String(localized: "Messung: Lichtschranke. Handstoppung ist deutlich ungenauer und bildet eine eigene Reihe."),
        ]
        case .submaxRun: [
            String(localized: "Zwei Hütchen, 20 m mit dem Maßband abgemessen (1 m Fehler = 5 % Tempo) – immer gleicher Ort, Untergrund, Schuhe."),
            String(localized: "Vor jeder intensiven Belastung, ähnliche Tageszeit, mindestens 48 h nach dem letzten Spiel."),
            String(localized: "Auf der Watch: Leistungstest › Submax-Lauf."),
            String(localized: "Nach 10 s Countdown 5 Minuten hin und her laufen: Bei jedem Tippen der Uhr am nächsten Hütchen sein (9 km/h, locker)."),
            String(localized: "Direkt nach dem Lauf hinsetzen und sitzen bleiben – die Watch beendet den Test nach 75 s selbst."),
            String(localized: "Kein Maximaltest. Uhr fest am Handgelenk."),
        ]
        case .yoyoIR1, .yoyoIR2: [
            String(localized: "Offizielles Protokoll: 2 × 20 m hin und zurück im Takt der Tonsignale, das Tempo steigt stufenweise."),
            String(localized: "Nach jeder Strecke 10 s aktive Pause (2 × 5 m gehen oder traben)."),
            String(localized: "Ende beim zweiten verpassten Signal (das erste ist eine Warnung) oder bei Aufgabe – am besten mit Helfer als Linienrichter."),
            String(localized: "Distanz bis einschließlich der letzten rechtzeitig geschafften Strecke notieren – immer gleich zählen; Stufe optional."),
            String(localized: "Audio aus offizieller Quelle – PlayerPulse liefert keins."),
            String(localized: "Maximaltest: nur ausgeruht und nach dem Aufwärmen."),
        ]
        }
    }
}

nonisolated enum TestMethod: String, Codable, CaseIterable, Sendable {
    case timingGates, handTimed, appleWatch, officialAudio, other

    var title: String {
        switch self {
        case .timingGates: String(localized: "Lichtschranke")
        case .handTimed: String(localized: "Handstoppung")
        case .appleWatch: String(localized: "Apple Watch (geführt)")
        case .officialAudio: String(localized: "Offizielles Audio")
        case .other: String(localized: "Andere Messung")
        }
    }

    /// Automatisch gemessen statt eingetippt.
    var isAutomatic: Bool { self == .appleWatch }
}

nonisolated enum TestSurface: String, Codable, CaseIterable, Sendable {
    case grass, artificialTurf, indoor, track, other

    var title: String {
        switch self {
        case .grass: String(localized: "Rasen")
        case .artificialTurf: String(localized: "Kunstrasen")
        case .indoor: String(localized: "Halle")
        case .track: String(localized: "Laufbahn")
        case .other: String(localized: "Anderer")
        }
    }
}

nonisolated enum TestWind: String, Codable, CaseIterable, Sendable {
    case calm, headwind, tailwind, crosswind

    var title: String {
        switch self {
        case .calm: String(localized: "Windstill")
        case .headwind: String(localized: "Gegenwind")
        case .tailwind: String(localized: "Rückenwind")
        case .crosswind: String(localized: "Seitenwind")
        }
    }
}

/// Ein durchgeführter Test. Alles außer ID, Art, Datum und Methode ist optional; gelesen wird tolerant (neue Felder nur anhängen).
nonisolated struct PerformanceTest: Codable, Equatable, Identifiable, Sendable {
    static let sprintDistance = 30.0
    /// s über 30 m – außerhalb: Tippfehler oder ein anderer Test.
    static let attemptRange = 3.5...8.0
    static let minimumAttempts = 2
    static let plannedAttempts = 3
    static let exerciseHRRange = 60.0...230
    static let recoveryDropRange = 0.0...120
    static let distanceRange = 40.0...5000
    static let temperatureRange = -30.0...50

    let id: UUID
    var type: PerformanceTestType
    var date: Date
    var protocolVersion: Int
    var method: TestMethod
    /// Sprint: Zeit je Versuch in s, in der gelaufenen Reihenfolge.
    var attempts: [Double] = []
    /// Submax: Ø HF der letzten 60 s des Laufs.
    var exerciseHR: Double?
    /// Submax: bpm-Abfall 60 s nach Laufende.
    var recoveryDrop: Double?
    /// Yo-Yo: m
    var distance: Double?
    /// Yo-Yo: Stufe wie auf dem Protokollbogen, z. B. „17.2“.
    var level: String?
    /// false = abgebrochen oder unvollständig – sichtbar, aber nicht im Vergleich.
    var completed = true
    var surface: TestSurface?
    var wind: TestWind?
    /// °C
    var temperature: Int?
    /// Ausgeruht getestet (nicht nach Training oder Spiel).
    var rested: Bool?
    var note: String?
    /// Watch-Workout des Tests (Submax-Lauf).
    var workoutID: UUID?
    /// Seit wann PlayerPulse den Test kennt: Der Index nutzt ihn erst ab da – nachträglich eingetragene Tests schreiben
    /// frühere Wochen nicht um (E40).
    var recordedAt: Date
}

nonisolated extension PerformanceTest {
    /// Neuer Test mit aktueller Protokollversion; ohne Angabe die erste Methode, die man eintragen kann (Watch nur per Import).
    init(type: PerformanceTestType, date: Date = .now, method: TestMethod? = nil, recordedAt: Date = .now) {
        self.init(id: UUID(), type: type, date: date, protocolVersion: type.protocolVersion,
                  method: method ?? type.methods.first { !$0.isAutomatic } ?? .other, recordedAt: recordedAt)
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func optional<T: Decodable>(_ type: T.Type, _ key: CodingKeys) -> T? { (try? c.decodeIfPresent(type, forKey: key)) ?? nil }
        let date = try c.decode(Date.self, forKey: .date)
        self.init(
            id: try c.decode(UUID.self, forKey: .id), type: try c.decode(PerformanceTestType.self, forKey: .type), date: date,
            protocolVersion: optional(Int.self, .protocolVersion) ?? 1, method: try c.decode(TestMethod.self, forKey: .method),
            attempts: optional([Lossy<Double>].self, .attempts)?.compactMap(\.value) ?? [],
            exerciseHR: optional(Double.self, .exerciseHR), recoveryDrop: optional(Double.self, .recoveryDrop),
            distance: optional(Double.self, .distance), level: optional(String.self, .level),
            completed: optional(Bool.self, .completed) ?? true, surface: optional(TestSurface.self, .surface),
            wind: optional(TestWind.self, .wind), temperature: optional(Int.self, .temperature), rested: optional(Bool.self, .rested),
            note: optional(String.self, .note), workoutID: optional(UUID.self, .workoutID),
            recordedAt: optional(Date.self, .recordedAt) ?? date
        )
    }

    /// Sprintversuche im plausiblen Bereich – Tippfehler zählen nicht.
    var validAttempts: [Double] { attempts.filter { Self.attemptRange.contains($0) } }

    /// Hauptergebnis: Sprint = Bestzeit (s), Submax = Belastungs-HF (bpm), Yo-Yo = Distanz (m); nil = kein gültiges Ergebnis.
    var result: Double? {
        switch type {
        case .sprint30: validAttempts.min()
        case .submaxRun: exerciseHR.flatMap { Self.exerciseHRRange.contains($0) ? $0 : nil }
        case .yoyoIR1, .yoyoIR2: distance.flatMap { Self.distanceRange.contains($0) ? $0 : nil }
        }
    }

    /// Typischer Versuch: Median der gültigen Versuche (bei zweien der Mittelwert).
    var typicalAttempt: Double? {
        let sorted = validAttempts.sorted()
        guard !sorted.isEmpty else { return nil }
        let middle = sorted.count / 2
        return sorted.count.isMultiple(of: 2) ? (sorted[middle - 1] + sorted[middle]) / 2 : sorted[middle]
    }

    /// Mittlere Geschwindigkeit über 30 m aus der Bestzeit, m/s – keine Spitzengeschwindigkeit.
    var meanSpeed: Double? { type == .sprint30 ? result.map { Self.sprintDistance / $0 } : nil }

    /// HF-Erholung im plausiblen Bereich.
    var validRecoveryDrop: Double? {
        type == .submaxRun ? recoveryDrop.flatMap { Self.recoveryDropRange.contains($0) ? $0 : nil } : nil
    }

    /// Im Vergleich nutzbar: abgeschlossen, gültiges Ergebnis, Sprint mit mindestens 2 gültigen Versuchen.
    var isComparable: Bool {
        guard completed, result != nil else { return false }
        return type != .sprint30 || validAttempts.count >= Self.minimumAttempts
    }

    /// Warum ein Test nicht im Vergleich zählt; nil = zählt.
    var incompleteReason: String? {
        if !completed {
            guard method.isAutomatic else { return String(localized: "Als unvollständig markiert.") }
            return result == nil ? String(localized: "Zu wenige Herzfrequenzwerte oder vorzeitig beendet.") : String(localized: "Vorzeitig beendet – der 5-Minuten-Lauf war nicht vollständig.")
        }
        if result == nil { return String(localized: "Kein gültiges Ergebnis eingetragen.") }
        if type == .sprint30, validAttempts.count < Self.minimumAttempts { return String(localized: "Nur 1 gültiger Versuch – mindestens 2 nötig.") }
        return nil
    }

    /// Reihe: derselbe Test, dieselbe Protokollversion, dieselbe Messmethode.
    var seriesKey: String { "\(type.rawValue).v\(protocolVersion).\(method.rawValue)" }

    /// Qualitätslabel mit Begründung – Methode und Bedingungen, keine Prozentangabe (E40).
    var quality: TestQuality {
        var level = TestQuality.Level.standardized
        var reasons: [String] = []
        func limit(_ reason: String) {
            reasons.append(reason)
            level = min(level, .limited)
        }
        if method == .other || !type.methods.contains(method) {
            level = .manual
            reasons.append(String(localized: "Eigene Messung ohne festes Protokoll – Genauigkeit unbekannt."))
        } else {
            switch method {
            case .timingGates: reasons.append(String(localized: "Lichtschranke nach festem Protokoll."))
            case .appleWatch: reasons.append(String(localized: "Von der Watch geführt und gemessen."))
            case .officialAudio: reasons.append(String(localized: "Offizielles Audio und abgemessene Strecke."))
            case .handTimed: limit(String(localized: "Handstoppung: im Einzelfall Abweichungen von mehreren Zehntelsekunden, nicht korrigierbar – nur mit anderen Handzeiten vergleichbar."))
            case .other: break
            }
        }
        if protocolVersion != type.protocolVersion { limit(String(localized: "Ältere Protokollversion v\(protocolVersion) – eigene Reihe.")) }
        if type == .sprint30 {
            let invalid = attempts.count - validAttempts.count
            if invalid > 0 { reasons.append(String(localized: "\(invalid) Versuch\(invalid == 1 ? "" : "e") außerhalb 3,5–8 s nicht gewertet.")) }
            if (1..<Self.plannedAttempts).contains(validAttempts.count) {
                reasons.append(String(localized: "\(validAttempts.count) statt \(Self.plannedAttempts) gültige Versuche."))
            }
            if wind == .headwind || wind == .tailwind { limit(String(localized: "\(wind?.title ?? String(localized: "Wind")) verändert Sprintzeiten spürbar.")) }
        }
        if type == .submaxRun, method == .appleWatch, result != nil, validRecoveryDrop == nil {
            limit(String(localized: "Keine HF-Werte in der Erholungsminute – nur die Belastungs-HF."))
        }
        if rested == false { limit(String(localized: "Nicht ausgeruht getestet.")) }
        return TestQuality(level: level, reasons: reasons)
    }
}

/// Qualitätslabel (E40): standardisiert / eingeschränkt vergleichbar / manuell erfasst – immer mit Gründen.
nonisolated struct TestQuality: Equatable, Sendable {
    enum Level: Int, Comparable, Sendable {
        case manual, limited, standardized

        static func < (lhs: Self, rhs: Self) -> Bool { lhs.rawValue < rhs.rawValue }

        var title: String {
            switch self {
            case .standardized: String(localized: "standardisiert")
            case .limited: String(localized: "eingeschränkt vergleichbar")
            case .manual: String(localized: "manuell erfasst")
            }
        }

        var symbol: String {
            switch self {
            case .standardized: "checkmark.seal"
            case .limited: "exclamationmark.triangle"
            case .manual: "pencil"
            }
        }
    }

    let level: Level
    let reasons: [String]
}

// MARK: Reihen und Verlauf

/// Eine Reihe vergleichbarer Tests (gleicher Test, gleiche Protokollversion, gleiche Methode), ältester zuerst.
nonisolated struct TestSeries: Equatable, Identifiable, Sendable {
    enum Assessment: Sendable {
        case better, same, worse
    }

    struct Change: Equatable, Sendable {
        /// Neuer minus alter Wert in der Einheit des Tests.
        let delta: Double
        let reference: PerformanceTest
        let assessment: Assessment
    }

    let type: PerformanceTestType
    let protocolVersion: Int
    let method: TestMethod
    let tests: [PerformanceTest]

    var id: String { "\(type.rawValue).v\(protocolVersion).\(method.rawValue)" }
    var title: String { String(localized: "\(method.title) · Protokoll v\(protocolVersion)") }
    var latest: PerformanceTest? { tests.last }

    var best: PerformanceTest? {
        tests.filter { $0.result != nil }.max { a, b in
            type.higherIsBetter ? a.result! < b.result! : a.result! > b.result!
        }
    }

    /// Vergleichbare Tests nach Reihe, die Reihe mit dem jüngsten Test zuerst.
    static func make(_ tests: [PerformanceTest]) -> [TestSeries] {
        Dictionary(grouping: tests.filter(\.isComparable), by: \.seriesKey).values.compactMap { group -> TestSeries? in
            guard let first = group.first else { return nil }
            return TestSeries(type: first.type, protocolVersion: first.protocolVersion, method: first.method,
                              tests: group.sorted { ($0.date, $0.id.uuidString) < ($1.date, $1.id.uuidString) })
        }.sorted { ($0.latest?.date ?? .distantPast, $0.id) > ($1.latest?.date ?? .distantPast, $1.id) }
    }

    /// Gegenüber dem vorherigen Test der Reihe.
    var previous: Change? {
        tests.count >= 2 ? change(to: tests[tests.count - 2]) : nil
    }

    /// Seit dem ersten Test der Reihe (langfristig).
    var longTerm: Change? {
        tests.count >= 2 ? tests.first.flatMap(change(to:)) : nil
    }

    /// „30/90 Tage“: gegenüber dem jüngsten Test, der mindestens `days` und höchstens doppelt so viele Tage älter ist –
    /// sonst gibt es keinen passenden Vergleich (nie über beliebig alte Tests).
    func change(days: Int) -> Change? {
        guard let latest else { return nil }
        let window = Double(days) * 86400
        let reference = tests.last {
            let age = latest.date.timeIntervalSince($0.date)
            return age >= window && age <= 2 * window
        }
        return reference.flatMap(change(to:))
    }

    private func change(to reference: PerformanceTest) -> Change? {
        guard let now = latest?.result, let old = reference.result, reference.id != latest?.id else { return nil }
        let delta = now - old
        let assessment: Assessment = abs(delta) <= type.meaningfulChange(at: old, method: method)
            ? .same : (delta > 0) == type.higherIsBetter ? .better : .worse
        return Change(delta: delta, reference: reference, assessment: assessment)
    }
}

nonisolated extension TestSeries.Assessment {
    /// Submax-Lauf asymmetrisch (Buchheit et al. 2012): gesunken spricht für bessere Ausdauer, gestiegen ist unklar.
    func title(for type: PerformanceTestType) -> String {
        switch (self, type) {
        case (.same, _): String(localized: "im Bereich der Messgenauigkeit")
        case (.better, .submaxRun): String(localized: "niedriger – spricht für bessere Ausdauer")
        case (.worse, .submaxRun): String(localized: "höher – Müdigkeit, Hitze oder Tagesform möglich")
        case (.better, _): String(localized: "verbessert")
        case (.worse, _): String(localized: "verschlechtert")
        }
    }
}

// MARK: Speicher

/// Eigener Speicher für Leistungstests (`performanceTests.json` über JSONFile, E40): fehlt → leer, unlesbar → nie
/// überschreiben, kaputt → beiseitelegen. Nur das iPhone schreibt; Submax-Läufe der Watch kommen über Apple Health
/// (Workout mit Test-Metadaten + HF-Werte) herein.
@Observable
final class PerformanceTestStore {
    static let shared = PerformanceTestStore()

    private(set) var tests: [UUID: PerformanceTest] = [:]
    /// Gelöschte Watch-Tests: ihr Workout wird nie wieder übernommen.
    private(set) var dismissedWorkouts: Set<UUID> = []
    /// In dieser Sitzung gelöscht – eine später wieder lesbare Datei bringt sie nicht zurück.
    @ObservationIgnored private var deleted: Set<UUID> = []
    @ObservationIgnored private let file: JSONFile
    @ObservationIgnored private let heartRates: (Date, Date) async throws -> [(date: Date, bpm: Double)]
    @ObservationIgnored private var canPersist = true
    @ObservationIgnored private var unsaved = false

    init(fileURL: URL = .applicationSupportDirectory.appending(path: "performanceTests.json"),
         heartRates: @escaping (Date, Date) async throws -> [(date: Date, bpm: Double)] = HeartRateReader.samples) {
        file = JSONFile(url: fileURL)
        self.heartRates = heartRates
        load()
    }

    /// Alle Tests einer Art, ältester zuerst.
    func tests(_ type: PerformanceTestType) -> [PerformanceTest] {
        tests.values.filter { $0.type == type }.sorted { ($0.date, $0.id.uuidString) < ($1.date, $1.id.uuidString) }
    }

    func save(_ test: PerformanceTest) {
        if !canPersist { load() }
        tests[test.id] = test
        deleted.remove(test.id)
        persist()
    }

    func delete(_ id: UUID) {
        if !canPersist { load() }
        if let workoutID = tests[id]?.workoutID { dismissedWorkouts.insert(workoutID) }
        tests[id] = nil
        deleted.insert(id)
        persist()
    }

    /// Beim Aktivieren: gesperrte Datei nachladen, ungesicherte Änderungen schreiben.
    func flush() {
        guard unsaved || !canPersist else { return }
        load()
        if unsaved { persist() }
    }

    /// Submax-Läufe von der Watch übernehmen und aus den HF-Werten in Apple Health auswerten (dieselbe Funktion wie auf der
    /// Watch). Ohne gültiges Ergebnis (z. B. HF noch nicht synchronisiert) wird beim nächsten Mal erneut ausgewertet;
    /// gelöschte nie wieder, nicht lesbare Health-Daten → später erneut versuchen.
    func importWatchTests(_ trainings: [Training]) async {
        // Ohne gelesene Datei wüsste der Import nichts von vorhandenen oder gelöschten Tests → Doubletten bzw. Wiederkehr.
        if !canPersist { load() }
        guard canPersist else { return }
        func pending(_ training: Training) -> Bool {
            training.session.test == SubmaxProtocol.id && !dismissedWorkouts.contains(training.id)
                && tests.values.first { $0.workoutID == training.id }?.result == nil
        }
        for training in trainings where pending(training) {
            guard let samples = try? await heartRates(training.date, training.date.addingTimeInterval(SubmaxProtocol.total + 30)),
                  pending(training) else { continue } // inzwischen gelöscht oder von einem parallelen Lauf übernommen
            let existing = tests.values.first { $0.workoutID == training.id }
            let analysis = SubmaxAnalysis.analyze(samples: samples, start: training.date)
            var test = existing ?? PerformanceTest(type: .submaxRun, date: training.date, method: .appleWatch,
                                                   recordedAt: training.date.addingTimeInterval(training.duration))
            test.workoutID = training.id
            test.exerciseHR = analysis?.exerciseHR
            test.recoveryDrop = analysis?.recoveryDrop
            // Vorzeitig beendet: Der 5-Minuten-Lauf war nicht vollständig.
            test.completed = analysis != nil && training.duration >= SubmaxProtocol.countdown + SubmaxProtocol.run - 2
            if test != existing { save(test) }
        }
    }

    private struct Contents: Codable {
        var tests: [PerformanceTest]
        var dismissedWorkouts: [UUID]

        init(tests: [PerformanceTest], dismissedWorkouts: [UUID]) {
            self.tests = tests
            self.dismissedWorkouts = dismissedWorkouts
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            tests = ((try? c.decodeIfPresent([Lossy<PerformanceTest>].self, forKey: .tests)) ?? nil)?.compactMap(\.value) ?? []
            dismissedWorkouts = ((try? c.decodeIfPresent([Lossy<UUID>].self, forKey: .dismissedWorkouts)) ?? nil)?.compactMap(\.value) ?? []
        }
    }

    private func persist() {
        let contents = Contents(tests: tests.values.sorted { ($0.date, $0.id.uuidString) < ($1.date, $1.id.uuidString) },
                                dismissedWorkouts: dismissedWorkouts.sorted { $0.uuidString < $1.uuidString })
        unsaved = !(canPersist && file.write(contents))
    }

    /// Datei unter den Speicher mischen: Einträge im Speicher sind neuer und gewinnen, in dieser Sitzung gelöschte bleiben weg.
    private func load() {
        switch file.read(Contents.self) {
        case .unreadable:
            canPersist = false
        case .loaded(let stored):
            canPersist = true
            let fromFile = Dictionary(stored.tests.filter { !deleted.contains($0.id) }.map { ($0.id, $0) }, uniquingKeysWith: { _, last in last })
            tests = fromFile.merging(tests) { _, current in current }
            dismissedWorkouts.formUnion(stored.dismissedWorkouts)
        case .missing, .corrupt:
            canPersist = true
        }
    }
}

// MARK: Erklärung je Test (ⓘ-System, E40)

nonisolated extension PerformanceTestType {
    /// Phase 12.6: warum unter ähnlichen Bedingungen wiederholen – für alle Tests gleich.
    static let sameConditions = String(localized: "Wiederhole den Test unter möglichst gleichen Bedingungen (Untergrund, Schuhe, Aufwärmen, Tageszeit, ausgeruht) – nur dann zeigt ein Unterschied eine echte Veränderung und nicht die Tagesform.")

    /// Übersicht „Leistungstests“ (ⓘ der Testliste, Phase 12.6) – fasst nur zusammen, was die einzelnen Tests erklären.
    static let overviewExplanation = ScoreExplanation(
        title: String(localized: "Leistungstests"),
        meaning: String(localized: "Standardisierte Tests messen eine Fähigkeit unter festen Bedingungen: 30-m-Sprint (Schnelligkeit), Yo-Yo IR1 und IR2 (wiederholte intensive Läufe), Submax-Lauf (Reaktion von Herz und Kreislauf auf eine feste, lockere Belastung)."),
        calculation: String(localized: "Du führst den Test nach seinem Protokoll durch und trägst das Ergebnis ein; den Submax-Lauf führt und misst die Watch. Jede Messmethode und Protokollversion bildet eine eigene Reihe – verglichen wird nur Gleiches."),
        used: [], missing: [],
        influences: [String(localized: "Untergrund, Schuhe, Wetter"), String(localized: "Aufwärmen, Müdigkeit, Tageszeit"), String(localized: "Messmethode")],
        dataSources: [String(localized: "Deine eingetragenen Ergebnisse"), String(localized: "Herzfrequenz der Apple Watch beim Submax-Lauf")],
        fluctuation: String(localized: "Jeder Test hat eine eigene Grenze, oberhalb der eine Veränderung als echt gilt – sie steht beim jeweiligen Test."),
        references: [],
        limitations: [String(localized: "Keine Normwerte und keine Profivergleiche – nur dein eigener Verlauf."), String(localized: "Keine Gesundheitsaussage.")],
        usage: String(localized: "30-m-Sprint mit Lichtschranke und Yo-Yo IR1 mit offiziellem Audio können im Performance Index die Uhr-Schätzung ihres Faktors ersetzen; Submax-Lauf und Yo-Yo IR2 bleiben eigener Verlauf."),
        reliability: sameConditions,
        assessment: String(localized: "Nur gegen deine eigenen Tests derselben Art und Methode.")
        // Herkunft gemischt (Submax misst die Watch) – steht beim jeweiligen Test.
    )

    var explanation: ScoreExplanation {
        switch self {
        case .sprint30:
            ScoreExplanation(
                title: "30-m-Sprint",
                meaning: String(localized: "Misst deine lineare Schnelligkeit: Beschleunigung aus dem Stand und Tempo bis 30 m. Kurze Antritte und Sprints entscheiden im Fußball viele Situationen – Zweikämpfe, Tiefenläufe, Rückwärtsbewegung."),
                calculation: String(localized: "Stehender Start aus Schrittstellung, vorderer Fuß 0,5 m hinter der Startlinie; 3 Versuche mit mindestens 3 Minuten Pause nach dem Aufwärmen. Gewertet wird die Bestzeit, dazu der typische Versuch (Median) und die mittlere Geschwindigkeit über 30 m (30 m ÷ Zeit – keine Spitzengeschwindigkeit)."),
                used: [], missing: [],
                influences: [String(localized: "Messmethode (Lichtschranke oder Hand)"), String(localized: "Startposition und Auslösung der Zeit"), String(localized: "Wind"), String(localized: "Untergrund und Schuhe"), String(localized: "Aufwärmen, Müdigkeit, Temperatur")],
                dataSources: [String(localized: "Von dir eingetragene Zeiten – je Test mit Messmethode und Protokollversion")],
                fluctuation: String(localized: "Mit Lichtschranke gilt eine Veränderung ab etwa 0,08 s als echt, darunter liegt sie im Bereich der Messgenauigkeit. Handzeiten schwanken viel stärker – erst ab etwa 0,35 s. Verglichen werden nur Tests mit derselben Methode und derselben Protokollversion."),
                references: [
                    .init(citation: String(localized: "Haugen T, Buchheit M. Sports Med 2016;46(5):641–56"), supports: String(localized: "Methodik der Sprintmessung: Lichtschranke und Hochgeschwindigkeitsvideo genau, Handzeit über kurze Strecken meiden")),
                    .init(citation: String(localized: "Altmann S et al. PLoS One 2019;14(8):e0220982"), supports: String(localized: "Sprinttests mit Lichtschranke bei erwachsenen Fußballern gut wiederholbar")),
                    .init(citation: String(localized: "Hetzler RK et al. J Strength Cond Res 2008;22(6):1969–76"), supports: String(localized: "Handstoppung: im Mittel kleine, im Einzelfall große Abweichungen, nicht korrigierbar")),
                    .init(citation: String(localized: "Haugen TA et al. Int J Sports Physiol Perform 2014;9(3):432–41"), supports: String(localized: "Schnelligkeit ist im Fußball leistungsrelevant (Profis, Lichtschranke)")),
                ],
                limitations: [
                    String(localized: "Die GPS-Spitze der Watch (1 Hz) ist keine Zeitmessung – PlayerPulse rechnet sie nie in Sprintzeiten um."),
                    String(localized: "Handzeiten nie mit Lichtschranken-Zeiten vergleichen – deshalb getrennte Reihen."),
                    String(localized: "Zeitmessung per Zeitlupenvideo ist eine spätere Erweiterung."),
                    String(localized: "Keine Normwerte und keine Profivergleiche – nur dein eigener Verlauf."),
                ],
                usage: String(localized: "Mit Lichtschranke ersetzt der Test im Performance Index die GPS-Schätzung des Faktors Schnelligkeit (letzter Test höchstens 90 Tage alt, mindestens 3 frühere vergleichbare Tests). Handzeiten bleiben eigener Verlauf."),
                reliability: String(localized: "Mit Lichtschranke gut wiederholbar, per Hand deutlich ungenauer. \(Self.sameConditions)"),
                assessment: String(localized: "Nur gegen deine eigenen Tests derselben Methode: Unterschiede bis 0,08 s (Lichtschranke) bzw. 0,35 s (Hand) gelten als gleich, größere als echte Veränderung."),
                origin: .selfReported
            )
        case .submaxRun:
            ScoreExplanation(
                title: "Submax-Lauf",
                meaning: String(localized: "Zeigt, wie dein Herz-Kreislauf-System auf eine feste, lockere Laufbelastung reagiert. Sinkt die Herzfrequenz bei gleichem Tempo über Wochen, passt das meist zu besserer Ausdauer. Kurz, nicht erschöpfend und oft wiederholbar – auch in der Saison."),
                calculation: String(localized: "Die Watch führt: 10 s Countdown, 5 Minuten Pendellauf über 20 m bei 9 km/h (bei jedem Tippen der Uhr am nächsten Hütchen), danach sofort hinsetzen und sitzen bleiben, bis die Uhr nach 75 s beendet. Belastungs-HF = Mittel der letzten 60 s des Laufs; HF-Erholung = Belastungs-HF minus Mittel der HF 55–65 s nach Laufende."),
                used: [], missing: [],
                influences: [String(localized: "Hitze und Luftfeuchtigkeit"), String(localized: "Flüssigkeit und Koffein"), String(localized: "Müdigkeit, Schlaf, Stress, Krankheit"), String(localized: "Tageszeit"), String(localized: "Takt eingehalten?"), String(localized: "Sitz der Uhr (optische Messung)")],
                dataSources: [String(localized: "Herzfrequenz der Apple Watch während des geführten Tests (Apple Health)")],
                fluctuation: String(localized: "Die Belastungs-HF ist von Test zu Test recht stabil: Veränderungen über 3 % gelten als echt. Ist sie gesunken, spricht das für bessere Ausdauer; ist sie gestiegen, ist das unklar – Müdigkeit, Hitze, Flüssigkeit oder Tagesform sind möglich, ein Leistungsverlust ist damit nicht belegt. Die HF-Erholung schwankt stark (typischer Fehler um 25 %) – nur als Verlauf, ohne Bewertung."),
                references: [
                    .init(citation: String(localized: "Buchheit M et al. Eur J Appl Physiol 2012;112(2):711–23"), supports: String(localized: "Hochtrainierte junge Fußballer, 5 min bei 9 km/h: Veränderungen der Belastungs-HF über 3 % aussagekräftig")),
                    .init(citation: String(localized: "Buchheit M. Front Physiol 2014;5:73"), supports: String(localized: "HF im Gleichgewicht nach 3–4 min; Einflüsse; HF-Erholung deutlich unzuverlässiger")),
                    .init(citation: String(localized: "Shushan T et al. Sports Med Open 2023 (doi 10.1186/s40798-023-00564-w)"), supports: String(localized: "Submax-Tests im Teamsport: Belastungs-HF gut wiederholbar (ICC 0,88), Protokollformat ohne großen Einfluss")),
                ],
                limitations: [
                    String(localized: "Feldvariante als Pendellauf statt auf der Laufbahn – ihre Wiederholbarkeit ist nicht eigens untersucht."),
                    String(localized: "Kein Belastungs-EKG, keine Gesundheitsaussage – nur dein persönlicher Verlauf."),
                    String(localized: "Nicht im Performance Index: reagiert auch auf Tagesform und Hitze und würde neben der Ausdauer doppelt zählen."),
                    String(localized: "Die optische HF-Messung am Handgelenk reagiert bei schnellem HF-Abfall verzögert – ein Grund, die HF-Erholung nicht zu bewerten."),
                ],
                usage: String(localized: "Nur dein eigener Verlauf unter Leistungstests – nicht im Performance Index."),
                reliability: String(localized: "Die Belastungs-HF ist gut wiederholbar, die HF-Erholung schwankt stark. \(Self.sameConditions)"),
                assessment: String(localized: "Belastungs-HF: Unterschiede bis 3 % gelten als gleich, größere als echte Veränderung. Die HF-Erholung wird nicht bewertet."),
                origin: .measured
            )
        case .yoyoIR1, .yoyoIR2:
            ScoreExplanation(
                title: title,
                meaning: self == .yoyoIR1
                    ? String(localized: "Misst, wie oft du intensiv laufen und dich in kurzen Pausen erholen kannst – typisch für Fußball. Das Ergebnis hängt mit der Laufleistung im Spiel zusammen.")
                    : String(localized: "Wie IR1, aber mit höherem Starttempo – stärker die Fähigkeit zu wiederholten, sehr intensiven Läufen (größerer anaerober Anteil)."),
                calculation: String(localized: "Offizielles Protokoll: 2 × 20 m hin und zurück im Takt der Tonsignale mit steigendem Tempo, dazwischen 10 s aktive Pause. Ende beim zweiten verpassten Signal. Eingetragen werden die Distanz und optional die Stufe."),
                used: [], missing: [],
                influences: [String(localized: "Motivation und Tagesform"), String(localized: "Untergrund und Schuhe"), String(localized: "Audioquelle und Streckenmarkierung"), String(localized: "Temperatur"), String(localized: "Aufwärmen")],
                dataSources: [String(localized: "Von dir eingetragene Distanz – offizielles Audio oder andere Durchführung als eigene Reihe")],
                fluctuation: self == .yoyoIR1
                    ? String(localized: "Von Test zu Test schwankt die Distanz um etwa 5–7 %: Veränderungen über 10 % gelten als echt. In der Vorbereitung sind deutlich größere Sprünge möglich.")
                    : String(localized: "Von Test zu Test schwankt die Distanz um etwa 7–10 %: Veränderungen über 15 % gelten als echt. IR1 und IR2 sind nicht austauschbar – eigene Reihen."),
                references: [
                    .init(citation: String(localized: "Krustrup P et al. Med Sci Sports Exerc 2003;35(4):697–705"), supports: String(localized: "Yo-Yo IR1: Wiederholbarkeit (CV 4,9 %), Zusammenhang mit intensiven Läufen im Spiel")),
                    .init(citation: String(localized: "Fanchini M et al. J Sports Sci 2014;32(20):1950–7"), supports: String(localized: "Junge Fußballer: IR1 und IR2 ähnlich wiederholbar, aber nicht austauschbar; IR1 reagiert stärker auf Training")),
                    .init(citation: String(localized: "Krustrup P et al. Med Sci Sports Exerc 2006;38(9):1666–73"), supports: String(localized: "Yo-Yo IR2: Protokoll und Wiederholbarkeit")),
                    .init(citation: String(localized: "Bangsbo J et al. Sports Med 2008;38(1):37–51"), supports: String(localized: "Protokoll und Einsatz von IR1/IR2 in Spielsportarten")),
                ],
                limitations: [
                    String(localized: "PlayerPulse liefert kein Audio – nutze eine offizielle Quelle."),
                    String(localized: "Keine Umrechnung in VO₂max: Die Formeln stammen aus speziellen Stichproben und haben einen großen Schätzfehler."),
                    String(localized: "Maximaltest – nur ausgeruht und nach dem Aufwärmen."),
                    String(localized: "Keine Normwerte – nur dein eigener Verlauf."),
                ],
                usage: self == .yoyoIR1
                    ? String(localized: "Mit offiziellem Audio ersetzt der Test im Performance Index die VO₂max-Schätzung des Faktors Ausdauer (letzter Test höchstens 90 Tage alt, mindestens 3 frühere vergleichbare Tests).")
                    : String(localized: "Nur dein eigener Verlauf unter Leistungstests – nicht im Performance Index."),
                reliability: String(localized: "Wiederholbar, wenn Ablauf und Audio gleich bleiben; Motivation und Tagesform wirken stark mit. \(Self.sameConditions)"),
                assessment: self == .yoyoIR1
                    ? String(localized: "Nur gegen deine eigenen Tests: Unterschiede bis 10 % gelten als gleich, größere als echte Veränderung.")
                    : String(localized: "Nur gegen deine eigenen Tests: Unterschiede bis 15 % gelten als gleich, größere als echte Veränderung."),
                origin: .selfReported
            )
        }
    }
}
