import Foundation

/// Das persönliche Spielerprofil (E32) – eigene Angaben des Spielers, nur auf dem iPhone. Alles optional, fehlend = leer.
/// Regeln für alle Module: Tageswerte und Stammdaten (Geburtsdatum, Ruhepuls) – Apple Health > Profil > leer;
/// Testwerte (HFmax, Labor-VO₂max) – Test > Schätzung. Profilwerte erscheinen immer als „Profil“.
nonisolated struct PlayerProfile: Codable, Equatable {
    enum Foot: String, Codable, CaseIterable {
        case right, left, both

        var title: String {
            switch self {
            case .right: String(localized: "Rechts")
            case .left: String(localized: "Links")
            case .both: String(localized: "Beidfüßig")
            }
        }
    }

    /// Rohwerte nie ändern, neue nur anhängen.
    enum TrainingFocus: String, CaseIterable {
        case endurance, speed, strength, technique, tactics, recovery

        var title: String {
            switch self {
            case .endurance: String(localized: "Ausdauer")
            case .speed: String(localized: "Schnelligkeit")
            case .strength: String(localized: "Kraft")
            case .technique: String(localized: "Technik")
            case .tactics: String(localized: "Taktik")
            case .recovery: String(localized: "Regeneration")
            }
        }
    }

    /// Persönlicher Leistungswert (z. B. 30-m-Sprint) – nur vorbereitet. Die Art legt auch die Einheit fest (sprint30m → s),
    /// damit nie Einheiten gemischt werden (E4); das Datum ist Pflicht, sonst ist kein Verlauf möglich.
    struct PerformanceValue: Codable, Equatable, Identifiable {
        let id: UUID
        let kind: String
        let value: Double
        let date: Date
    }

    static let heightRange = 100...230
    static let weightRange = 30.0...200
    static let maxHRRange = 120...230
    static let restingHRRange = Int(HealthCleaning.restingHRRange.lowerBound)...Int(HealthCleaning.restingHRRange.upperBound)
    static let vo2maxRange = HealthCleaning.vo2maxRange
    static let maxAge = 100

    /// Feste Kürzel wie bei den Spielen (E17), mit Klartext für die Anzeige.
    static let positionTitles = [
        "TW": String(localized: "Torwart"), "IV": String(localized: "Innenverteidiger"), "RV": String(localized: "Rechter Verteidiger"), "LV": String(localized: "Linker Verteidiger"),
        "ZDM": String(localized: "Defensives Mittelfeld"), "ZM": String(localized: "Zentrales Mittelfeld"), "ZOM": String(localized: "Offensives Mittelfeld"),
        "RM": String(localized: "Rechtes Mittelfeld"), "LM": String(localized: "Linkes Mittelfeld"), "ST": String(localized: "Stürmer"), "LA": String(localized: "Linksaußen"), "RA": String(localized: "Rechtsaußen"),
    ]

    var name: String?
    /// Nur Rückfall: Apple Health (Geburtsdatum) hat Vorrang – ein Alter für alle, wie auf der Watch (TRIMP).
    /// Geschlecht wird nicht genutzt und nicht erfasst. Gespeichert um 12 Uhr, damit ein Zeitzonenwechsel den Tag nicht verschiebt.
    var birthDate: Date?
    var heightCm: Int?
    var weightKg: Double?
    /// Kürzel wie `MatchRecord.positions`; unbekannte (neuere Version) bleiben erhalten.
    var positions: [String]
    /// Standard-Position – die tatsächliche steht pro Einheit (E17).
    var preferredPosition: String?
    var strongFoot: Foot?
    var team: String?
    var league: String?
    /// Persönliche Ziele, Freitext (nicht „goals“ – das sind Tore).
    var personalGoals: String?
    /// Rohwerte von `TrainingFocus`; unbekannte (neuere Version) bleiben erhalten.
    var trainingFocus: [String]
    /// HFmax aus einem Test – schlägt gemessene Werte und 220 − Alter (`MaxHeartRate`, E35); gilt für neue Einheiten,
    /// gespeicherte HF-Belastungen bleiben Momentaufnahmen (E16).
    var maxHR: Int?
    /// Manueller Ruhepuls – nur Rückfall, solange Apple Health zu wenig Tage hat.
    var restingHRBaseline: Int?
    /// Z. B. Labortest – eine Referenz neben der Watch-Schätzung, ersetzt sie nicht.
    var vo2maxBaseline: Double?
    var performanceValues: [PerformanceValue]
    var updatedAt: Date

    init(name: String? = nil, birthDate: Date? = nil, heightCm: Int? = nil, weightKg: Double? = nil, positions: [String] = [],
         preferredPosition: String? = nil, strongFoot: Foot? = nil, team: String? = nil, league: String? = nil, personalGoals: String? = nil,
         trainingFocus: [String] = [], maxHR: Int? = nil, restingHRBaseline: Int? = nil, vo2maxBaseline: Double? = nil,
         performanceValues: [PerformanceValue] = [], updatedAt: Date = .now) {
        self.name = name
        self.birthDate = birthDate
        self.heightCm = heightCm
        self.weightKg = weightKg
        self.positions = positions
        self.preferredPosition = preferredPosition
        self.strongFoot = strongFoot
        self.team = team
        self.league = league
        self.personalGoals = personalGoals
        self.trainingFocus = trainingFocus
        self.maxHR = maxHR
        self.restingHRBaseline = restingHRBaseline
        self.vo2maxBaseline = vo2maxBaseline
        self.performanceValues = performanceValues
        self.updatedAt = updatedAt
    }

    private enum CodingKeys: String, CodingKey {
        case name, birthDate, heightCm, weightKg, positions, preferredPosition, strongFoot, team, league, personalGoals, trainingFocus,
             maxHR, restingHRBaseline, vo2maxBaseline, performanceValues, updatedAt
    }

    /// Tolerant pro Feld (wie MatchRecord): Ein kaputtes oder unbekanntes Einzelfeld wird leer, nie das ganze Profil.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func optional<T: Decodable>(_ type: T.Type, _ key: CodingKeys) -> T? {
            (try? c.decodeIfPresent(type, forKey: key)) ?? nil
        }
        self.init(
            name: optional(String.self, .name),
            birthDate: optional(Date.self, .birthDate),
            heightCm: optional(Int.self, .heightCm),
            weightKg: optional(Double.self, .weightKg),
            positions: optional([Lossy<String>].self, .positions)?.compactMap(\.value) ?? [],
            preferredPosition: optional(String.self, .preferredPosition),
            strongFoot: optional(Foot.self, .strongFoot),
            team: optional(String.self, .team),
            league: optional(String.self, .league),
            personalGoals: optional(String.self, .personalGoals),
            trainingFocus: optional([Lossy<String>].self, .trainingFocus)?.compactMap(\.value) ?? [],
            maxHR: optional(Int.self, .maxHR),
            restingHRBaseline: optional(Int.self, .restingHRBaseline),
            vo2maxBaseline: optional(Double.self, .vo2maxBaseline),
            performanceValues: optional([Lossy<PerformanceValue>].self, .performanceValues)?.compactMap(\.value) ?? [],
            updatedAt: optional(Date.self, .updatedAt) ?? .distantPast
        )
    }

    /// Bekannte Trainingsschwerpunkte (unbekannte Rohwerte bleiben gespeichert, fehlen nur hier).
    var focus: [TrainingFocus] { trainingFocus.compactMap(TrainingFocus.init(rawValue:)) }

    /// Nichts eingetragen (Leistungswerte zählen mit).
    var isEmpty: Bool { self == PlayerProfile(updatedAt: updatedAt) }

    func age(at date: Date = .now, calendar: Calendar = Calendar(identifier: .gregorian)) -> Int? {
        birthDate.flatMap { calendar.dateComponents([.year], from: $0, to: date).year }.flatMap { $0 >= 0 ? $0 : nil }
    }

    /// Kommazahl aus einem Eingabefeld: „72,5“ und „72.5“; leer, Text, NaN/∞ → nil.
    static func parseDecimal(_ text: String) -> Double? {
        Double(text.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")).flatMap { $0.isFinite ? $0 : nil }
    }

    /// So wird gespeichert: Texte getrimmt (leer → nil), Zahlen außerhalb der Grenzen → nil, Geburtsdatum nur in der
    /// Vergangenheit und höchstens 100 Jahre (auf 12 Uhr); Listen ohne Leere und Duplikate, Reihenfolge bleibt, die bevorzugte
    /// Position zählt immer zu den Positionen. Nie korrigiert, nur geleert.
    func sanitized(now: Date = .now, calendar: Calendar = Calendar(identifier: .gregorian)) -> PlayerProfile {
        func text(_ value: String?) -> String? {
            value.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.flatMap { $0.isEmpty ? nil : $0 }
        }
        func list(_ values: [String]) -> [String] {
            var seen = Set<String>()
            return values.compactMap(text).filter { seen.insert($0).inserted }
        }
        var profile = self
        profile.name = text(name)
        profile.birthDate = birthDate.flatMap { date in
            guard date <= now, let oldest = calendar.date(byAdding: .year, value: -Self.maxAge, to: now), date >= oldest else { return nil }
            return calendar.date(bySettingHour: 12, minute: 0, second: 0, of: date) ?? date
        }
        profile.heightCm = heightCm.flatMap { Self.heightRange.contains($0) ? $0 : nil }
        profile.weightKg = weightKg.flatMap { $0.isFinite && Self.weightRange.contains($0) ? $0 : nil }
        profile.preferredPosition = text(preferredPosition)
        profile.positions = list(positions + [profile.preferredPosition].compactMap { $0 })
        profile.team = text(team)
        profile.league = text(league)
        profile.personalGoals = text(personalGoals)
        profile.trainingFocus = list(trainingFocus)
        profile.maxHR = maxHR.flatMap { Self.maxHRRange.contains($0) ? $0 : nil }
        profile.restingHRBaseline = restingHRBaseline.flatMap { Self.restingHRRange.contains($0) ? $0 : nil }
        profile.vo2maxBaseline = vo2maxBaseline.flatMap { $0.isFinite && Self.vo2maxRange.contains($0) ? $0 : nil }
        // NaN/∞ ließe JSONEncoder scheitern – dann würde das ganze Profil nie gespeichert.
        profile.performanceValues = performanceValues.filter(\.value.isFinite)
        return profile
    }
}

/// Wirksame Referenzwerte mit Herkunft und Stand (E35): Apple Health vor Profil – das Profil ist Rückfall, wenn Health
/// nichts hat. Ausnahme HFmax: Profil-Test → gemessen → 220 − Alter (`MaxHeartRate`, dieselbe Quelle wie auf der Watch).
/// HRV, Schlaf und Trainingsminuten gibt es nur aus Health (Tageswerte mit Datum in `HealthHistory`).
nonisolated struct AthleteReferences: Equatable {
    let birthDate: Reference<Date>?
    let heightCm: Reference<Double>?
    let weightKg: Reference<Double>?
    let restingHR: Reference<Double>?
    let vo2max: Reference<Double>?
    let maxHR: Reference<Double>?
    let age: Int?

    /// Gemessener HFmax aus allen Health-Workouts (auch PlayerPulse): nur Fußball und Laufen mit plausibler Dauer, ohne
    /// ausgeblendete – überall dieselbe Grundlage (Übersicht, Historie, Profil, Watch).
    init(profile: PlayerProfile?, health: HealthHistory, hidden: Set<UUID> = [], now: Date = .now,
         calendar: Calendar = Calendar(identifier: .gregorian)) {
        let profile = profile?.sanitized(now: now, calendar: calendar)
        func manual(_ value: Double?) -> Reference<Double>? { value.map { Reference(value: $0, source: .profile, date: profile?.updatedAt) } }
        func latest(_ values: [DayValue], _ valid: ClosedRange<Double>) -> Reference<Double>? {
            values.last { $0.value.isFinite && valid.contains($0.value) }.map { Reference(value: $0.value, source: .health, date: $0.date) }
        }
        func checked(_ reference: Reference<Double>?, _ valid: ClosedRange<Double>) -> Reference<Double>? {
            reference.flatMap { $0.value.isFinite && valid.contains($0.value) ? $0 : nil }
        }
        let healthBirth = health.birthDate.flatMap { $0 <= now ? Reference(value: $0, source: .health, date: nil) : nil }
        birthDate = .first(healthBirth, profile?.birthDate.map { Reference(value: $0, source: .profile, date: profile?.updatedAt) })
        age = birthDate.flatMap { calendar.dateComponents([.year], from: $0.value, to: now).year }
            .flatMap { (0...PlayerProfile.maxAge).contains($0) ? $0 : nil }
        let heights = Double(PlayerProfile.heightRange.lowerBound)...Double(PlayerProfile.heightRange.upperBound)
        heightCm = .first(checked(health.height, heights), manual(profile?.heightCm.map(Double.init)))
        weightKg = .first(checked(health.weight, PlayerProfile.weightRange), manual(profile?.weightKg))
        restingHR = .first(latest(health.restingHR, HealthCleaning.restingHRRange), manual(profile?.restingHRBaseline.map(Double.init)))
        vo2max = .first(latest(health.vo2max, HealthCleaning.vo2maxRange), manual(profile?.vo2maxBaseline))
        let maxima = health.workouts
            .filter { $0.sport != .other && !hidden.contains($0.id) } // Dauer ist schon plausibel (HistoricalWorkout)
            .compactMap { workout in workout.maxHR.map { (date: workout.start, bpm: $0) } }
        maxHR = MaxHeartRate.resolve(test: profile?.maxHR, testDate: profile?.updatedAt, workoutMaxima: maxima, age: age, now: now)
    }
}
