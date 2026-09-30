import Foundation
import Testing
@testable import PlayerPulse

// Phase 6 (E32): Spielerprofil – eigene Angaben des Spielers, alles optional. Fehlendes bleibt nil/leer (nie 0), Unplausibles
// wird geleert statt korrigiert, unbekannte Rohwerte neuerer Versionen bleiben erhalten, ein kaputtes Feld kostet nie das Profil.

private let berlin: Calendar = {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "Europe/Berlin")!
    return calendar
}()

private let now = berlin.date(from: DateComponents(year: 2026, month: 9, day: 29, hour: 12))!

private func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 0) -> Date {
    berlin.date(from: DateComponents(year: year, month: month, day: day, hour: hour))!
}

private let sprint = PlayerProfile.PerformanceValue(id: UUID(), kind: "sprint30m", value: 4.3, date: date(2026, 9, 1))

/// Jedes Feld gültig gesetzt.
private let full = PlayerProfile(
    name: "Eron", birthDate: date(2000, 5, 15, 12), heightCm: 182, weightKg: 76.5, positions: ["ZM", "ZOM"], preferredPosition: "ZM",
    strongFoot: .left, team: "FC Test", league: "Kreisliga A", personalGoals: "Stammplatz", trainingFocus: ["speed", "endurance"],
    maxHR: 196, restingHRBaseline: 52, vo2maxBaseline: 51.5, performanceValues: [sprint], updatedAt: now
)

private func decode(_ json: String) throws -> PlayerProfile {
    try JSONDecoder().decode(PlayerProfile.self, from: Data(json.utf8))
}

private func roundTrip(_ profile: PlayerProfile) throws -> PlayerProfile {
    try JSONDecoder().decode(PlayerProfile.self, from: JSONEncoder().encode(profile))
}

private extension PlayerProfile {
    func clean() -> PlayerProfile { sanitized(now: now, calendar: berlin) }
}

// MARK: - Erstellen, fehlende Werte

struct PlayerProfileTests {
    /// Gültige Angaben übersteht die Bereinigung unverändert, die Datei gibt jedes Feld zurück.
    @Test func validProfileKeepsEveryField() throws {
        #expect(full.clean() == full)
        #expect(try roundTrip(full) == full)
        #expect(full.focus == [.speed, .endurance])
        #expect(!full.isEmpty)
    }

    /// Schlüssel sind Dateiformat (Erweiterungsregel 1): nie umbenennen.
    @Test func storedKeysAreStable() throws {
        let object = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(full)) as? [String: Any])
        #expect(Set(object.keys) == ["name", "birthDate", "heightCm", "weightKg", "positions", "preferredPosition", "strongFoot", "team",
                                     "league", "personalGoals", "trainingFocus", "maxHR", "restingHRBaseline", "vo2maxBaseline",
                                     "performanceValues", "updatedAt"])
        #expect(object["strongFoot"] as? String == "left")
        #expect(object["trainingFocus"] as? [String] == ["speed", "endurance"])
    }

    /// Rohwerte stehen in der Datei – nie ändern, neue nur anhängen.
    @Test func rawValuesAreStable() {
        #expect(PlayerProfile.Foot.allCases.map(\.rawValue) == ["right", "left", "both"])
        #expect(PlayerProfile.Foot.allCases.map(\.title) == ["Rechts", "Links", "Beidfüßig"])
        #expect(PlayerProfile.TrainingFocus.allCases.map(\.rawValue) == ["endurance", "speed", "strength", "technique", "tactics", "recovery"])
        #expect(PlayerProfile.TrainingFocus.allCases.map(\.title) == ["Ausdauer", "Schnelligkeit", "Kraft", "Technik", "Taktik", "Regeneration"])
    }

    /// Profil-Positionen = dieselben Kürzel wie bei den Spielen (E17/E20).
    @Test func positionTitlesMatchMatchPositions() {
        #expect(Set(PlayerProfile.positionTitles.keys) == Set(MatchRecord.positions))
        #expect(PlayerProfile.positionTitles["TW"] == "Torwart")
        #expect(PlayerProfile.positionTitles["ST"] == "Stürmer")
    }

    /// Nichts eingetragen: alles nil/leer, nie 0 – auch nach Bereinigung und aus einer leeren Datei.
    @Test func emptyProfileStaysEmpty() throws {
        for profile in [PlayerProfile(), PlayerProfile().clean(), try decode("{}"), try roundTrip(PlayerProfile())] {
            #expect(profile.isEmpty)
            #expect(profile.name == nil && profile.birthDate == nil && profile.heightCm == nil && profile.weightKg == nil)
            #expect(profile.maxHR == nil && profile.restingHRBaseline == nil && profile.vo2maxBaseline == nil)
            #expect(profile.positions.isEmpty && profile.trainingFocus.isEmpty && profile.performanceValues.isEmpty)
            #expect(profile.preferredPosition == nil && profile.strongFoot == nil && profile.team == nil && profile.league == nil)
            #expect(profile.personalGoals == nil && profile.focus.isEmpty && profile.age(at: now, calendar: berlin) == nil)
        }
    }

    /// Nur der Zeitstempel zählt nicht als Angabe; jedes einzelne Feld schon.
    @Test func everySingleFieldMakesProfileNonEmpty() {
        #expect(PlayerProfile(updatedAt: .distantPast).isEmpty)
        let singles: [PlayerProfile] = [
            .init(name: "E"), .init(birthDate: date(2000, 1, 1)), .init(heightCm: 180), .init(weightKg: 70), .init(positions: ["ST"]),
            .init(preferredPosition: "ST"), .init(strongFoot: .both), .init(team: "T"), .init(league: "L"), .init(personalGoals: "G"),
            .init(trainingFocus: ["speed"]), .init(maxHR: 190), .init(restingHRBaseline: 50), .init(vo2maxBaseline: 50),
            .init(performanceValues: [sprint]),
        ]
        #expect(singles.filter(\.isEmpty).isEmpty)
    }

    /// Nur Leerzeichen eingetragen = leer.
    @Test func blankInputIsEmptyAfterSanitizing() {
        let blank = PlayerProfile(name: "  ", positions: [" ", ""], preferredPosition: "\n", team: "\t", league: " ", personalGoals: " \n ",
                                  trainingFocus: [""])
        #expect(blank.clean().isEmpty)
    }

    // MARK: Plausibilität

    @Test func textsAreTrimmedAndBlankBecomesNil() {
        let profile = PlayerProfile(name: " Eron \n", preferredPosition: " ST ", team: "  ", league: "\tKreisliga\t", personalGoals: "").clean()
        #expect(profile.name == "Eron")
        #expect(profile.preferredPosition == "ST")
        #expect(profile.team == nil)
        #expect(profile.league == "Kreisliga")
        #expect(profile.personalGoals == nil)
        #expect(profile.positions == ["ST"])
    }

    /// Grenzen jeder Zahl: Randwerte bleiben, knapp daneben → nil (nie auf den Rand korrigiert).
    @Test func numbersOutsideBoundsBecomeNil() {
        func height(_ v: Int) -> Int? { PlayerProfile(heightCm: v).clean().heightCm }
        func weight(_ v: Double) -> Double? { PlayerProfile(weightKg: v).clean().weightKg }
        func maxHR(_ v: Int) -> Int? { PlayerProfile(maxHR: v).clean().maxHR }
        func resting(_ v: Int) -> Int? { PlayerProfile(restingHRBaseline: v).clean().restingHRBaseline }
        func vo2(_ v: Double) -> Double? { PlayerProfile(vo2maxBaseline: v).clean().vo2maxBaseline }

        #expect([0, -180, 99, 100, 230, 231].map(height) == [nil, nil, nil, 100, 230, nil])
        #expect([0, -70, 29.9, 30, 200, 200.1, .nan, .infinity, -.infinity].map(weight) == [nil, nil, nil, 30, 200, nil, nil, nil, nil])
        #expect([0, 119, 120, 230, 231].map(maxHR) == [nil, nil, 120, 230, nil])
        #expect([0, 29, 30, 120, 121].map(resting) == [nil, nil, 30, 120, nil])
        #expect([0, 14.9, 15, 90, 90.1, .nan, .infinity].map(vo2) == [nil, nil, 15, 90, nil, nil, nil])
    }

    /// Ruhepuls/VO₂max: dieselben Grenzen wie die Health-Bereinigung (eine Wahrheit).
    @Test func referenceRangesFollowHealthCleaning() {
        #expect(Double(PlayerProfile.restingHRRange.lowerBound) == HealthCleaning.restingHRRange.lowerBound)
        #expect(Double(PlayerProfile.restingHRRange.upperBound) == HealthCleaning.restingHRRange.upperBound)
        #expect(PlayerProfile.vo2maxRange == HealthCleaning.vo2maxRange)
    }

    /// Geburtsdatum nur in der Vergangenheit und höchstens 100 Jahre zurück.
    @Test func birthDateMustBePastAndAtMostHundredYears() {
        func birth(_ value: Date) -> Date? { PlayerProfile(birthDate: value).clean().birthDate }
        let hundredYears = berlin.date(byAdding: .year, value: -100, to: now)!
        #expect(birth(now.addingTimeInterval(1)) == nil)
        #expect(birth(date(2027, 1, 1)) == nil)
        #expect(birth(date(2026, 9, 28)) == date(2026, 9, 28, 12))
        #expect(birth(date(2000, 5, 15)) == date(2000, 5, 15, 12))
        #expect(birth(hundredYears.addingTimeInterval(86_400)) != nil)
        #expect(birth(hundredYears.addingTimeInterval(-86_400)) == nil)
        #expect(birth(date(1900, 1, 1)) == nil)
    }

    /// Geburtsdatum = Kalendertag, gespeichert um 12 Uhr (Zeitzonenwechsel verschiebt den Tag nicht); Bereinigen ist stabil.
    @Test func birthDateIsStoredAtNoonOfSameDay() {
        for hour in [0, 7, 12, 23] {
            #expect(PlayerProfile(birthDate: date(2000, 5, 15, hour)).clean().birthDate == date(2000, 5, 15, 12))
        }
        #expect(full.clean().clean() == full.clean())
    }

    /// Die bevorzugte Position gehört immer zu den Positionen – angehängt, ohne Duplikat, Reihenfolge bleibt.
    @Test func preferredPositionIsAlwaysAmongPositions() {
        #expect(PlayerProfile(positions: ["IV"], preferredPosition: "ST").clean().positions == ["IV", "ST"])
        #expect(PlayerProfile(positions: ["ST", "IV"], preferredPosition: "ST").clean().positions == ["ST", "IV"])
        #expect(PlayerProfile(positions: ["ST", "IV"], preferredPosition: " IV ").clean().positions == ["ST", "IV"])
        #expect(PlayerProfile(preferredPosition: "ZM").clean().positions == ["ZM"])
        #expect(PlayerProfile(positions: ["IV"], preferredPosition: "  ").clean().positions == ["IV"])
        #expect(PlayerProfile(positions: ["IV"]).clean().positions == ["IV"])
    }

    /// Positionen/Fokus: getrimmt, ohne Leere und Duplikate, Reihenfolge der Eingabe bleibt – Unbekanntes auch.
    @Test func listsAreTrimmedDeduplicatedAndKeepOrder() {
        let profile = PlayerProfile(positions: [" ST ", "IV", "", "  ", "ST", "IV", "XY", "\nST"],
                                    trainingFocus: ["tactics", " speed", "", "tactics", "mobility", "speed "]).clean()
        #expect(profile.positions == ["ST", "IV", "XY"])
        #expect(profile.trainingFocus == ["tactics", "speed", "mobility"])
        #expect(profile.focus == [.tactics, .speed])
    }

    /// Bereinigen ändert nur, was unplausibel ist – Zeitstempel und Leistungswerte bleiben.
    @Test func sanitizingKeepsTimestampAndPerformanceValues() {
        let profile = PlayerProfile(heightCm: 999, performanceValues: [sprint], updatedAt: date(2026, 1, 1)).clean()
        #expect(profile.updatedAt == date(2026, 1, 1))
        #expect(profile.performanceValues == [sprint])
    }

    // MARK: Alter

    @Test func ageCountsCompletedYears() {
        let profile = PlayerProfile(birthDate: date(2000, 5, 15))
        #expect(profile.age(at: date(2026, 5, 14, 23), calendar: berlin) == 25)
        #expect(profile.age(at: date(2026, 5, 15), calendar: berlin) == 26)
        #expect(profile.age(at: now, calendar: berlin) == 26)
        #expect(PlayerProfile().age(at: now, calendar: berlin) == nil)
    }

    // MARK: Tolerantes Lesen

    /// Ein kaputtes Feld wird leer – der Rest des Profils bleibt.
    @Test func brokenFieldOnlyEmptiesThatField() throws {
        let profile = try decode("""
        {"name":5,"birthDate":"gestern","heightCm":"groß","weightKg":76.5,"positions":"ST","preferredPosition":"ZM",
         "team":"FC Test","maxHR":196.5,"restingHRBaseline":52,"trainingFocus":{"a":1},"updatedAt":\(now.timeIntervalSinceReferenceDate)}
        """)
        #expect(profile.name == nil && profile.birthDate == nil && profile.heightCm == nil && profile.maxHR == nil)
        #expect(profile.positions.isEmpty && profile.trainingFocus.isEmpty)
        #expect(profile.weightKg == 76.5 && profile.preferredPosition == "ZM" && profile.team == "FC Test")
        #expect(profile.restingHRBaseline == 52 && profile.updatedAt == now)
    }

    @Test func unknownFootBecomesNil() throws {
        let profile = try decode(#"{"strongFoot":"weak","team":"FC Test"}"#)
        #expect(profile.strongFoot == nil)
        #expect(profile.team == "FC Test")
        #expect(try decode(#"{"strongFoot":"both"}"#).strongFoot == .both)
    }

    /// Unbekannte Fokus-/Positionswerte (neuere Version) bleiben gespeichert und übersteht Bereinigen und erneutes Speichern.
    @Test func unknownFocusAndPositionArePreserved() throws {
        let profile = try decode(#"{"positions":["ST","XY"],"preferredPosition":"XY","trainingFocus":["mobility","speed"]}"#)
        #expect(profile.positions == ["ST", "XY"] && profile.preferredPosition == "XY")
        #expect(profile.trainingFocus == ["mobility", "speed"])
        #expect(profile.focus == [.speed])
        let resaved = try roundTrip(profile.clean())
        #expect(resaved.positions == ["ST", "XY"] && resaved.preferredPosition == "XY")
        #expect(resaved.trainingFocus == ["mobility", "speed"])
    }

    /// Ein kaputter Leistungswert (auch ohne oder mit kaputtem Datum) fällt allein weg; unbekannte Arten bleiben.
    @Test func brokenPerformanceValueDropsAlone() throws {
        let a = UUID(), b = UUID()
        let profile = try decode("""
        {"name":"Eron","performanceValues":[
          {"id":"\(a)","kind":"sprint30m","value":4.3,"date":810000000},
          {"id":"kaputt","kind":"sprint30m","value":4.1,"date":810000000},
          {"id":"\(UUID())","kind":"sprint30m","date":810000000},
          {"id":"\(UUID())","kind":"sprint30m","value":4.2},
          {"id":"\(UUID())","kind":"sprint30m","value":4.2,"date":"gestern"},
          "unsinn",
          {"id":"\(b)","kind":"neueArt","value":12,"date":810000000,"unit":"km/h"}]}
        """)
        #expect(profile.performanceValues.map(\.id) == [a, b])
        #expect(profile.performanceValues.last?.kind == "neueArt" && profile.performanceValues.last?.value == 12)
        #expect(profile.name == "Eron")
        #expect(try decode(#"{"name":"Eron","performanceValues":"kaputt"}"#).performanceValues.isEmpty)
    }

    /// Fehlendes oder kaputtes updatedAt → ganz alt (jede gespeicherte Fassung gewinnt), das Profil bleibt lesbar.
    @Test func missingUpdatedAtIsDistantPast() throws {
        #expect(try decode(#"{"name":"Eron"}"#).updatedAt == .distantPast)
        #expect(try decode(#"{"name":"Eron","updatedAt":"heute"}"#).updatedAt == .distantPast)
        #expect(try decode(#"{"name":"Eron","updatedAt":"heute"}"#).name == "Eron")
    }

    /// Unbekannte Schlüssel (neuere Version) und null sind kein Fehler.
    @Test func unknownKeysAndNullsAreIgnored() throws {
        let profile = try decode(#"{"name":null,"heightCm":null,"sprintAge":21,"sex":"m","positions":null,"maxHR":190}"#)
        #expect(profile.name == nil && profile.heightCm == nil && profile.positions.isEmpty)
        #expect(profile.maxHR == 190)
    }
}

// MARK: - Integration: Apple-Health-Messung > Profil-Referenz > leer

private func day(_ daysAgo: Int) -> Date {
    berlin.date(byAdding: .day, value: -daysAgo, to: berlin.startOfDay(for: now))!
}

private func series(_ daysAgo: some Sequence<Int>, _ value: Double) -> [DayValue] {
    daysAgo.map { DayValue(date: day($0), value: value) }
}

private func readiness(_ health: RecoveryData, sessions: [ActivitySession] = [], wellness: [WellnessEntry] = [],
                       profile: PlayerProfile?) -> Readiness {
    Readiness(sessions: sessions, health: health, wellness: wellness, profile: profile, now: now, calendar: berlin)
}

private extension Readiness {
    var restingHR: RecoveryFactor? { factors.first { $0.kind == .restingHR } }

    func same(as other: Readiness) -> Bool {
        factors == other.factors && coverage == other.coverage && score == other.score
    }
}

struct ProfileReadinessTests {
    /// Ein Profil mit allem außer dem Ruhepuls-Basiswert.
    private let everythingButRestingHR = PlayerProfile(name: "Eron", birthDate: date(2000, 5, 15), heightCm: 182, weightKg: 76,
                                                       positions: ["ST"], preferredPosition: "ST", strongFoot: .right,
                                                       trainingFocus: ["speed"], maxHR: 150, vo2maxBaseline: 20)

    private var sessions: [ActivitySession] {
        let trainings = (0...34).map { daysAgo in
            Training(id: UUID(), date: day(daysAgo).addingTimeInterval(10 * 3600), duration: 90 * 60, distance: 0, energy: 0,
                     averageHR: 150, maxHR: 185, session: SessionMetadata(type: .training, load: 100))
        }
        let ratings = Dictionary(uniqueKeysWithValues: trainings.map { ($0.id, TrainingFeedback.rating($0.id, 5, date: $0.date)) })
        return merged(trainings, ratings: ratings, matches: [MatchRecord(date: day(1).addingTimeInterval(15 * 3600), sessionMinutes: 100, rpe: 8)])
    }

    /// Health-Lagen von „nichts“ bis „alles“, inkl. Müll und zu wenigen Tagen.
    private let healthCases: [RecoveryData] = [
        RecoveryData(),
        RecoveryData(sleepHours: series(0...28, 8), restingHR: series(0...28, 50), hrv: series(0...30, 60)),
        RecoveryData(restingHR: series(1...28, 50) + series([0], 60)),
        RecoveryData(restingHR: series(0...3, 55)),
        RecoveryData(restingHR: series([0], 61)),
        RecoveryData(restingHR: series([2], 61)),
        RecoveryData(sleepHours: series([0], 6), restingHR: series([0], .nan), hrv: series(0...2, 40)),
    ]

    /// Alte Daten ohne Profil: Standard-Parameter, nil und leeres Profil rechnen exakt wie bisher.
    @Test func withoutProfileNothingChanges() {
        for health in healthCases {
            for sessions in [[], sessions] {
                let before = Readiness(sessions: sessions, health: health, now: now, calendar: berlin)
                for profile in [nil, PlayerProfile(), everythingButRestingHR] {
                    #expect(readiness(health, sessions: sessions, profile: profile).same(as: before))
                }
            }
        }
    }

    /// Mit ≥ 7 Health-Basistagen ist der Profilwert wirkungslos – die Messung hat Vorrang.
    @Test func enoughHealthDaysIgnoreProfile() throws {
        for health in [RecoveryData(restingHR: series(1...7, 50) + series([0], 60)), RecoveryData(restingHR: series(1...28, 50) + series([0], 50)),
                       RecoveryData(restingHR: series([1], 58) + series(2...8, 50))] {
            let without = readiness(health, profile: nil)
            for baseline in [30, 52, 120] {
                let with = readiness(health, profile: PlayerProfile(restingHRBaseline: baseline))
                #expect(with.same(as: without))
                #expect(try #require(with.restingHR).detail.contains("(Ø 50)"))
            }
        }
    }

    /// < 7 Basistage: der Profilwert ist Vergleichswert, gekennzeichnet als „Profil“ statt „Ø“.
    @Test func profileBaselineFillsInBelowSevenHealthDays() throws {
        let profile = PlayerProfile(restingHRBaseline: 52)
        for base in [0, 1, 6] {
            let health = RecoveryData(restingHR: series((0..<base).map { $0 + 1 }, 45) + series([0], 60))
            #expect(readiness(health, profile: nil).restingHR == nil)
            let factor = try #require(readiness(health, profile: profile).restingHR)
            #expect(factor.detail == "60 bpm · 8 über deinem Normalwert (Profil 52)")
            #expect(factor.rating == .normal) // 8 bpm über dem Profilwert: noch nicht „auffällig“ (Toleranz 10)
        }
        let usual = try #require(readiness(RecoveryData(restingHR: series([0], 52)), profile: profile).restingHR)
        #expect(usual.detail == "52 bpm · im Normalbereich (Profil 52)")
        #expect(usual.rating == .good && usual.score == 100)
    }

    /// Profil-Vergleich bewertet genau wie ein gleich hoher Health-Schnitt (nur die Kennzeichnung unterscheidet sich).
    @Test func profileBaselineScoresLikeHealthBaseline() throws {
        for today in [45.0, 52, 54, 56, 62, 75] {
            let fromProfile = try #require(readiness(RecoveryData(restingHR: series([0], today)), profile: PlayerProfile(restingHRBaseline: 50)).restingHR)
            let fromHealth = try #require(readiness(RecoveryData(restingHR: series(1...7, 50) + series([0], today)), profile: nil).restingHR)
            #expect(fromProfile.score == fromHealth.score)
            // Gegen den Profilwert erst > 10 bpm „auffällig“ (gegen Health > 5) – dazwischen „leicht erhöht“.
            let delta = today - 50
            #expect(fromProfile.rating == (delta > Readiness.profileRestingHRTolerance ? .attention
                                            : fromHealth.rating == .attention ? .normal : fromHealth.rating))
            #expect(fromProfile.detail == fromHealth.detail.replacingOccurrences(of: "(Ø 50)", with: "(Profil 50)"))
        }
    }

    /// Ohne heutigen/gestrigen Wert gibt es auch mit Profil keinen Faktor – der Profilwert ersetzt nie die Messung selbst.
    @Test func profileNeverReplacesTodaysMeasurement() {
        let profile = PlayerProfile(restingHRBaseline: 52)
        #expect(readiness(RecoveryData(), profile: profile).restingHR == nil)
        #expect(readiness(RecoveryData(restingHR: series(2...5, 55)), profile: profile).restingHR == nil)
        #expect(readiness(RecoveryData(restingHR: series([0], .nan)), profile: profile).restingHR == nil)
    }

    /// Gestern statt heute: auch dann gilt der Profilwert als Vergleich.
    @Test func profileBaselineWithYesterdaysValue() throws {
        let factor = try #require(readiness(RecoveryData(restingHR: series([1], 58) + series(2...4, 50)), profile: PlayerProfile(restingHRBaseline: 52)).restingHR)
        #expect(factor.detail == "58 bpm · 6 über deinem Normalwert (Profil 52)")
    }

    /// Der Profil-Faktor zählt wie ein Health-Faktor zur Abdeckung (15) und fehlt nicht mehr.
    @Test func profileFactorCountsTowardsCoverage() {
        let health = RecoveryData(sleepHours: series(0...28, 8), restingHR: series([0], 52))
        let without = readiness(health, profile: nil), with = readiness(health, profile: PlayerProfile(restingHRBaseline: 52))
        #expect(without.missing.contains(.restingHR))
        #expect(!with.missing.contains(.restingHR))
        #expect(with.coverage == without.coverage + Readiness.weights[.restingHR]!)
        #expect(with.factors.filter { $0.kind != .restingHR } == without.factors)
    }

    /// Ein volles Profil (HFmax, VO₂max, Alter …) ändert nur den Ruhepuls-Faktor – Belastung (FootballLoad), Schlaf, HRV,
    /// Empfinden bleiben exakt gleich; die HF-Belastung wird mit dem Profil-HFmax (noch) nicht neu berechnet.
    @Test func profileOnlyTouchesRestingHR() {
        let profile = PlayerProfile(birthDate: date(1970, 1, 1), maxHR: 230, restingHRBaseline: 30, vo2maxBaseline: 90)
        for health in healthCases {
            for sessions in [[], sessions] {
                let without = readiness(health, sessions: sessions, profile: nil)
                let with = readiness(health, sessions: sessions, profile: profile)
                #expect(with.factors.filter { $0.kind != .restingHR } == without.factors.filter { $0.kind != .restingHR })
            }
        }
    }

    /// Profilwert deckelt erst bei einem großen Anstieg: 8 bpm darüber kein „auffällig“ und kein 74er-Deckel,
    /// 25 bpm darüber schon (ein echtes Signal, unabhängig von der Messmethode).
    @Test func profileValueCapsOnlyForLargeRise() throws {
        func run(_ today: Double) throws -> (Readiness, RecoveryFactor) {
            let health = RecoveryData(sleepHours: series(0...28, 8), restingHR: series([0], today), hrv: series(0...30, 60))
            let r = readiness(health, profile: PlayerProfile(restingHRBaseline: 50))
            return (r, try #require(r.restingHR))
        }
        let (mild, mildFactor) = try run(58)
        #expect(mildFactor.rating == .normal)
        #expect(!mild.factors.contains { $0.rating == .attention })
        let weighted = mild.factors.reduce(0.0) { $0 + $1.score * Double(Readiness.weights[$1.kind]!) } / Double(mild.coverage)
        #expect(mild.score == Int(weighted.rounded()))
        let (high, highFactor) = try run(75)
        #expect(highFactor.rating == .attention)
        #expect(try #require(high.score) <= Readiness.attentionCap)
    }
}

// MARK: - Position: pro Einheit > Profil-Standard > nil (E17)

struct ProfilePositionTests {
    private let striker = PlayerProfile(preferredPosition: "ST")

    private func match(position: String?) -> ActivitySession {
        merged(matches: [MatchRecord(date: day(1), position: position, sessionMinutes: 100, rpe: 7)])[0]
    }

    private let friendly = merged(matches: [MatchRecord(date: day(1), type: .friendly, sessionMinutes: 100, rpe: 7)])[0]

    private let watchMatch = merged([Training(id: UUID(), date: day(2), duration: 110 * 60, distance: 0, energy: 0, averageHR: nil,
                                              maxHR: nil, session: SessionMetadata(type: .match, load: nil))])[0]

    private let practice = merged([Training(id: UUID(), date: day(1), duration: 90 * 60, distance: 0, energy: 0, averageHR: nil,
                                            maxHR: nil, session: SessionMetadata(type: .training, load: nil))])[0]

    @Test func sessionPositionWinsOverProfile() {
        #expect(match(position: "IV").position(profile: striker) == "IV")
        #expect(match(position: "IV").position(profile: nil) == "IV")
        #expect(match(position: "IV").position(profile: PlayerProfile()) == "IV")
    }

    @Test func profileFillsMissingSessionPosition() {
        #expect(match(position: nil).position(profile: striker) == "ST")
        #expect(match(position: "  ").position(profile: striker) == "ST") // leer eingetragen = keine Position
        #expect(watchMatch.position(profile: striker) == "ST") // Watch-Spiel ohne Formular
        #expect(friendly.position(profile: striker) == "ST")
    }

    @Test func noPositionAnywhereIsNil() {
        #expect(match(position: nil).position(profile: nil) == nil)
        #expect(watchMatch.position(profile: nil) == nil)
        #expect(match(position: nil).position(profile: PlayerProfile(positions: ["ST"])) == nil) // nur die bevorzugte gilt als Standard
    }

    /// Andere Einheiten (Training, Lauf, fremde Workouts) haben keine Position – auch nicht aus dem Profil.
    @Test func nonMatchesHaveNoPosition() {
        #expect(practice.position(profile: striker) == nil)
        #expect(practice.position(profile: nil) == nil)
    }
}

// MARK: - Kommazahlen (Phase 7.10)

struct PlayerProfileDecimalInputTests {
    /// Deutsches Komma und Punkt, ganze Zahlen; Leerzeichen am Rand stören nicht.
    @Test func acceptsCommaAndPoint() {
        #expect(PlayerProfile.parseDecimal("72,5") == 72.5)
        #expect(PlayerProfile.parseDecimal("72.5") == 72.5)
        #expect(PlayerProfile.parseDecimal("72") == 72)
        #expect(PlayerProfile.parseDecimal(" 72,5 ") == 72.5)
        #expect(PlayerProfile.parseDecimal("72,") == 72) // Komma getippt, Nachkommastelle noch nicht
    }

    /// Leer oder kein Zahlenwert → nil (Feld bleibt leer), nie 0.
    @Test func rejectsEmptyAndText() {
        #expect(PlayerProfile.parseDecimal("") == nil)
        #expect(PlayerProfile.parseDecimal(" ") == nil)
        #expect(PlayerProfile.parseDecimal("abc") == nil)
        #expect(PlayerProfile.parseDecimal("72,5,1") == nil)
        #expect(PlayerProfile.parseDecimal("1.000,5") == nil) // Tausenderpunkt wird nicht geraten
        #expect(PlayerProfile.parseDecimal("nan") == nil)
        #expect(PlayerProfile.parseDecimal("inf") == nil)
    }

    /// Gelesen wird nur die Zahl – Grenzen prüft weiterhin `sanitized` (Gewicht 30…200 kg).
    @Test func boundsStayWithSanitize() {
        let heavy = PlayerProfile(weightKg: PlayerProfile.parseDecimal("250,5")).sanitized()
        #expect(heavy.weightKg == nil)
        let normal = PlayerProfile(weightKg: PlayerProfile.parseDecimal("72,5")).sanitized()
        #expect(normal.weightKg == 72.5)
    }
}
