import Foundation
import Testing
@testable import PlayerPulse

// Fester Zeitpunkt: Mittwoch 28.10.2026 12:00 MEZ, drei Tage nach der Zeitumstellung (So 25.10., 03:00 MESZ → 02:00 MEZ).
// Tage sind Kalendertage in Europe/Berlin; „Tag d“ = d Tage vor heute.
// Gewichte, Schwellen und Kurven kann die sportwissenschaftliche Prüfung noch verschieben – die Tests prüfen deshalb
// vor allem Beziehungen („auffälliger Wert senkt“, „fehlend statt 0“) und nutzen die Konstanten des Typs.

private let berlin: Calendar = {
    var calendar = Calendar(identifier: .iso8601)
    calendar.timeZone = TimeZone(identifier: "Europe/Berlin")!
    return calendar
}()

private let now = berlin.date(from: DateComponents(year: 2026, month: 10, day: 28, hour: 12))!

private func day(_ daysAgo: Int, _ hour: Int = 0, _ minute: Int = 0) -> Date {
    berlin.date(bySettingHour: hour, minute: minute, second: 0, of: berlin.date(byAdding: .day, value: -daysAgo, to: now)!)!
}

private func series(_ daysAgo: some Sequence<Int>, _ value: Double) -> [DayValue] {
    daysAgo.map { DayValue(date: day($0), value: value) }
}

/// Gewohnte Werte (Schlaf 8 h, Ruhepuls 50, HRV 60) plus die heutigen; nil = diese Messgröße fehlt ganz.
/// HRV „heute“ = Tage 0–2, Basis ab Tag 3.
private func health(sleep: Double? = 8, restingHR: Double? = 50, hrv: Double? = 60) -> RecoveryData {
    RecoveryData(
        sleepHours: sleep.map { series(1...28, 8) + series([0], $0) } ?? [],
        restingHR: restingHR.map { series(1...28, 50) + series([0], $0) } ?? [],
        hrv: hrv.map { series(3...30, 60) + series(0...2, $0) } ?? []
    )
}

private func training(_ daysAgo: Int, hour: Int = 10, load: Double? = 100, type: SessionType = .training) -> Training {
    Training(id: UUID(), date: day(daysAgo, hour), duration: 90 * 60, distance: 0, energy: 0, averageHR: nil, maxHR: nil,
             session: SessionMetadata(type: type, load: load))
}

/// Einheit, deren ENDE `hours` Stunden vor `now` liegt. Ohne HF-Belastung: ändert den Belastungsquotienten nicht.
private func session(endedHoursAgo hours: Double, type: SessionType = .match, minutes: Double = 90) -> Training {
    let end = now.addingTimeInterval(-hours * 3600)
    return Training(id: UUID(), date: end.addingTimeInterval(-minutes * 60), duration: minutes * 60, distance: 0, energy: 0,
                    averageHR: nil, maxHR: nil, session: SessionMetadata(type: type, load: nil))
}

private func rate(_ trainings: [Training], _ rpe: Int) -> [UUID: TrainingFeedback] {
    Dictionary(uniqueKeysWithValues: trainings.map {
        ($0.id, TrainingFeedback(workoutID: $0.id, rpe: rpe, date: $0.date, type: $0.type)!)
    })
}

/// Jeden Tag gleich viel: Quotient 100 % – mit HF und mit Session-RPE.
private let steady = (0...34).map { training($0) }

private func readiness(_ trainings: [Training] = [], ratings: [UUID: TrainingFeedback] = [:], health: RecoveryData = RecoveryData()) -> Readiness {
    Readiness(trainings: trainings, ratings: ratings, health: health, now: now, calendar: berlin)
}

private extension Readiness {
    func factor(_ kind: RecoveryFactor.Kind) -> RecoveryFactor? {
        factors.first { $0.kind == kind }
    }
}

/// Gewichtetes Mittel NUR der vorhandenen Faktoren (ohne Deckel).
private func weightedMean(_ readiness: Readiness) -> Double {
    let weights = readiness.factors.map { Double(Readiness.weights[$0.kind]!) }
    return zip(readiness.factors, weights).map { $0.score * $1 }.reduce(0, +) / weights.reduce(0, +)
}

// MARK: - Bereinigung

struct HealthCleaningTests {
    /// Watch und Schlaf-App messen dieselbe Nacht: vereinigt 22:30–07:00 = 8,5 h, nicht 16 h.
    @Test func overlappingSourcesAreNotCountedTwice() {
        let nights = HealthCleaning.sleepNights([
            DateInterval(start: day(1, 23), end: day(0, 7)), // Watch
            DateInterval(start: day(1, 22, 30), end: day(0, 6, 30)), // iPhone
            DateInterval(start: day(0, 1), end: day(0, 2)), // vollständig enthalten
        ], calendar: berlin)
        #expect(nights == [DayValue(date: day(0), value: 8.5)])
    }

    /// Wachphase vor Mitternacht (Apple Watch zeichnet Schlafphasen einzeln auf): beide Teile gehören zur Nacht auf heute.
    @Test func awakeBeforeMidnightDoesNotSplitTheNight() {
        let nights = HealthCleaning.sleepNights([
            DateInterval(start: day(1, 22, 30), end: day(1, 23, 40)),
            DateInterval(start: day(0, 0, 10), end: day(0, 6, 30)),
        ], calendar: berlin)
        #expect(nights.count == 1)
        #expect(nights.first?.date == day(0))
        #expect(abs((nights.first?.value ?? 0) - 7.5) < 1e-9)
    }

    /// Tagesgrenze 18 Uhr: Schlaf, der bis 17:59 endet, gehört zum selben Tag, ab 18:00 zur folgenden Nacht.
    /// Unsortiert übergeben, sortiert zurück.
    @Test func sleepEndingFromSixPmBelongsToNextDay() {
        let nights = HealthCleaning.sleepNights([
            DateInterval(start: day(2, 17), end: day(2, 18)), // → Tag 1
            DateInterval(start: day(3, 17), end: day(3, 17, 59)), // → Tag 3
        ], calendar: berlin)
        #expect(nights.map(\.date) == [day(3), day(1)])
        #expect(nights.last?.value == 1)
    }

    /// Nacht der Zeitumstellung: 23:00 MESZ bis 07:00 MEZ sind 9 echte Stunden, Aufwachtag So 25.10.
    @Test func dstNightCountsRealHoursOnWakeUpDay() {
        let nights = HealthCleaning.sleepNights([DateInterval(start: day(4, 23), end: day(3, 7))], calendar: berlin)
        #expect(nights == [DayValue(date: day(3), value: 9)])
    }

    @Test func implausibleNightsAreDropped() {
        let nights = HealthCleaning.sleepNights([
            DateInterval(start: day(8, 10), end: day(7, 6)), // 20 h
            DateInterval(start: day(5, 14), end: day(4, 6)), // genau 16 h – gilt noch
            DateInterval(start: day(2, 23), duration: 0),
        ], calendar: berlin)
        #expect(nights == [DayValue(date: day(4), value: HealthCleaning.maxSleepHours)])
    }

    @Test func nightsAreSortedOldestFirst() {
        let nights = HealthCleaning.sleepNights((0...9).map { DateInterval(start: day($0 + 1, 23), end: day($0, 7)) }, calendar: berlin)
        #expect(nights.map(\.date) == (0...9).reversed().map { day($0) })
    }

    @Test func noSleepSamplesGiveNoNights() {
        #expect(HealthCleaning.sleepNights([], calendar: berlin).isEmpty)
    }

    /// NaN, ∞ und Werte außerhalb des Bereichs fallen weg; die Grenzen selbst gelten. Ein Tag nur mit Unsinn fehlt.
    @Test func dailyMeansDropInvalidValues() {
        let range = HealthCleaning.restingHRRange
        let means = HealthCleaning.dailyMeans([
            (day(0, 8), 50), (day(0, 9), 52), (day(0, 10), .nan), (day(0, 11), .infinity),
            (day(0, 12), range.lowerBound - 0.1), (day(0, 13), range.upperBound + 0.1),
            (day(1, 8), range.lowerBound), (day(1, 9), range.upperBound),
            (day(2, 8), -.infinity), (day(2, 9), 0),
        ], valid: range, calendar: berlin)
        #expect(means == [
            DayValue(date: day(1), value: (range.lowerBound + range.upperBound) / 2),
            DayValue(date: day(0), value: 51),
        ])
    }

    @Test func hrvOutsideRangeIsDropped() {
        let range = HealthCleaning.hrvRange
        let means = HealthCleaning.dailyMeans([(day(0, 7), range.lowerBound - 0.1), (day(0, 8), range.upperBound + 0.1)],
                                              valid: range, calendar: berlin)
        #expect(means.isEmpty)
    }

    /// Kalendertag in Berlin: 23:59 und 00:01 sind zwei Tage.
    @Test func dailyMeansSplitAtLocalMidnight() {
        let means = HealthCleaning.dailyMeans([(day(0, 0, 1), 60), (day(1, 23, 59), 50)],
                                              valid: HealthCleaning.restingHRRange, calendar: berlin)
        #expect(means == [DayValue(date: day(1), value: 50), DayValue(date: day(0), value: 60)])
    }

    /// Nur ungültige Messungen → keine Daten → Faktor fehlt, statt schlecht bewertet zu werden.
    @Test func garbageOnlyMeansMissingNotBad() {
        var garbage: [(date: Date, value: Double)] = (0...28).map { (day($0, 7), Double.nan) }
        garbage.append((day(0, 8), 250))
        let data = RecoveryData(restingHR: HealthCleaning.dailyMeans(garbage, valid: HealthCleaning.restingHRRange, calendar: berlin))
        #expect(data.restingHR.isEmpty)
        #expect(readiness(health: data).factor(.restingHR) == nil)
    }
}

// MARK: - Score, Abdeckung, Status

struct ReadinessScoreTests {
    @Test func everythingUsualGivesFullReadiness() {
        let r = readiness(steady, ratings: rate(steady, 5), health: health())
        #expect(r.factors.map(\.kind) == RecoveryFactor.Kind.allCases)
        #expect(r.factors.allSatisfy { $0.score == 100 && $0.rating == .good })
        #expect(r.coverage == 100)
        #expect(r.score == 100)
        #expect(r.status == .good)
        #expect(r.missing.isEmpty)
        #expect(r.headline == "Alle Faktoren im gewohnten Bereich")
    }

    /// Fehlender Schlaf / Ruhepuls / HRV: Faktor fehlt (nicht 0), die übrigen tragen den Score allein.
    @Test(arguments: [RecoveryFactor.Kind.sleep, .restingHR, .hrv])
    func missingHealthValueIsLeftOutNotCountedAsZero(kind: RecoveryFactor.Kind) {
        let data = health(sleep: kind == .sleep ? nil : 8, restingHR: kind == .restingHR ? nil : 50, hrv: kind == .hrv ? nil : 60)
        let r = readiness(steady, ratings: rate(steady, 5), health: data)
        #expect(r.factor(kind) == nil)
        #expect(r.missing == [kind])
        #expect(r.coverage == 100 - Readiness.weights[kind]!)
        #expect(r.score == 100)
    }

    /// Gewichte werden auf die vorhandenen Faktoren umgelegt – kein Abzug für den fehlenden.
    @Test func weightsAreRenormalizedOverAvailableFactors() throws {
        let r = readiness(steady, ratings: rate(steady, 5), health: health(sleep: nil, restingHR: 54))
        #expect(r.factor(.restingHR)?.rating == .normal)
        let score = try #require(r.score)
        #expect(score == Int(weightedMean(r).rounded()))
        let missingAsZero = r.factors.map { $0.score * Double(Readiness.weights[$0.kind]!) }.reduce(0, +) / 100
        #expect(Double(score) > missingAsZero + 10)
    }

    @Test func newUserWithoutAnyDataHasNoScore() {
        let r = readiness()
        #expect(r.factors.isEmpty)
        #expect(r.coverage == 0)
        #expect(r.score == nil)
        #expect(r.status == nil)
        #expect(r.missing == RecoveryFactor.Kind.allCases)
    }

    /// Drei Tage Daten: nur der Schlaf hat schon einen Wert (mit Standardziel) – zu wenig für einen Score.
    @Test func newUserWithFewDaysHasNoScoreYet() {
        let trainings = (0...2).map { training($0) }
        let data = RecoveryData(sleepHours: series(0...2, 7.5), restingHR: series(0...2, 52), hrv: series(0...2, 60))
        let r = readiness(trainings, ratings: rate(trainings, 6), health: data)
        #expect(r.factors.map(\.kind) == [.sleep])
        #expect(r.score == nil)
    }

    /// Ein Faktor allein reicht nie; Score genau dann, wenn die Abdeckung die Mindestschwelle erreicht.
    @Test func scoreNeedsMinimumCoverage() {
        let single: [Readiness] = [
            readiness(health: health(restingHR: nil, hrv: nil)),
            readiness(health: health(sleep: nil, hrv: nil)),
            readiness(health: health(sleep: nil, restingHR: nil)),
            readiness(steady),
        ]
        for r in single {
            #expect(r.factors.count == 1)
            #expect(r.score == nil)
        }
        let pairs: [Readiness] = [
            readiness(health: health(hrv: nil)), // Schlaf + Ruhepuls
            readiness(health: health(sleep: nil)), // Ruhepuls + HRV
            readiness(steady, health: health(restingHR: nil, hrv: nil)), // Belastung + Schlaf
        ]
        for r in pairs + single {
            #expect((r.score != nil) == (r.coverage >= Readiness.minimumCoverage))
        }
        #expect(readiness(health: health()).score != nil) // drei Health-Faktoren ohne Training
    }

    /// Ein auffälliger Faktor deckelt auf „Mittlere Bereitschaft“, auch wenn das Mittel höher läge.
    @Test func attentionFactorCapsScore() throws {
        let r = readiness(steady, ratings: rate(steady, 5), health: health(restingHR: 62))
        #expect(r.factor(.restingHR)?.rating == .attention)
        #expect(weightedMean(r) > Double(Readiness.attentionCap))
        #expect(r.score == Readiness.attentionCap)
        #expect(r.status == .moderate)
    }

    /// Der Deckel senkt nur – ein ohnehin niedrigerer Score bleibt das gewichtete Mittel.
    @Test func capNeverRaisesScore() throws {
        let r = readiness(health: health(sleep: 1, restingHR: 62, hrv: 36))
        let score = try #require(r.score)
        #expect(weightedMean(r) < Double(Readiness.attentionCap))
        #expect(score == Int(weightedMean(r).rounded()))
        #expect(r.status == .low)
    }

    @Test func statusTitles() {
        #expect(Readiness.Status.good.title == "Gute Bereitschaft")
        #expect(Readiness.Status.moderate.title == "Mittlere Bereitschaft")
        #expect(Readiness.Status.low.title == "Niedrige Bereitschaft")
    }

    /// Status folgt allein dem Score: ≥ 75 gut, ≥ 50 mittel, sonst niedrig – geprüft über zwei Reihen,
    /// die die Grenzwerte 49/50 und 74/75 treffen.
    @Test func statusBandsFollowScore() {
        var seen: [Int: Readiness.Status] = [:]
        // Schlaf 2–8 h, Ruhepuls deutlich erhöht (auffällig) → Scores ~30…74.
        for step in 0...300 {
            let r = readiness(health: health(sleep: 2 + Double(step) * 0.02, restingHR: 62, hrv: nil))
            if let score = r.score, let status = r.status { seen[score] = status }
        }
        // HF-Belastung 100…160 % plus ruhiger Ruhepuls → Scores ~72…100 ohne auffälligen Faktor.
        for step in 0...120 {
            let acute = 1000 * (1 + Double(step) * 0.005)
            let trainings = [training(27, load: 1000), training(20, load: 1000), training(13, load: 1000), training(6, load: acute)]
            let r = readiness(trainings, health: health(sleep: nil, hrv: nil))
            if let score = r.score, let status = r.status { seen[score] = status }
        }
        #expect(Set([49, 50, 74, 75]).isSubset(of: seen.keys))
        for (score, status) in seen {
            #expect(status == (score >= 75 ? .good : score >= 50 ? .moderate : .low), "Score \(score)")
        }
    }
}

// MARK: - Hinweise

struct ReadinessHeadlineTests {
    /// Mehrere auffällige Faktoren: der mit dem niedrigsten Score bestimmt den Hinweis.
    @Test func headlineNamesLowestAttentionFactor() {
        let restingHRWorst = readiness(steady, health: health(restingHR: 60, hrv: 45)) // Ruhepuls 30, HRV 58
        #expect(restingHRWorst.factor(.hrv)?.rating == .attention)
        #expect(restingHRWorst.headline == "Ruhepuls über deinem Durchschnitt")

        let hrvWorst = readiness(steady, health: health(restingHR: 56, hrv: 36)) // Ruhepuls 65, HRV 30
        #expect(hrvWorst.factor(.restingHR)?.rating == .attention)
        #expect(hrvWorst.headline == "HRV unter deinem Durchschnitt")
    }

    @Test func slightDeviationsAreListedInFactorOrder() {
        let r = readiness(steady, ratings: rate(steady, 5), health: health(restingHR: 54, hrv: 51))
        #expect(r.factor(.restingHR)?.rating == .normal)
        #expect(r.factor(.hrv)?.rating == .normal)
        #expect(r.headline == "Leicht abweichend: Ruhepuls, HRV")
    }

    @Test func shortNightIsNamed() {
        let r = readiness(steady, ratings: rate(steady, 5), health: health(sleep: 5))
        #expect(r.factor(.sleep)?.rating == .attention)
        #expect(r.headline == "Schlaf unter deinem Durchschnitt")
    }
}

// MARK: - Schlaf

struct SleepFactorTests {
    private func sleep(_ nights: [DayValue]) -> RecoveryFactor? {
        readiness(health: RecoveryData(sleepHours: nights)).factor(.sleep)
    }

    @Test func lastNightFallsBackToYesterday() throws {
        let yesterday = try #require(sleep(series(1...28, 8)))
        #expect(yesterday.score == 100)
        #expect(yesterday.detail.contains("(Nacht auf gestern)"))
        let today = try #require(sleep(series(0...28, 8)))
        #expect(!today.detail.contains("gestern"))
    }

    @Test func noNightSinceYesterdayMeansMissing() {
        #expect(sleep(series(2...28, 8)) == nil)
        #expect(sleep([]) == nil)
    }

    /// Unter 5 Nächten Basis gilt das Standardziel; ab 5 das eigene (hier niedrigere) Mittel.
    @Test func personalTargetNeedsFiveNights() throws {
        let tonight = series([0], 6.5)
        let fourNights = try #require(sleep(tonight + series(1...4, 6)))
        let fiveNights = try #require(sleep(tonight + series(1...5, 6)))
        #expect(fiveNights.score > fourNights.score)
        #expect(!fourNights.detail.contains("Ø"))
    }

    /// Basis = die Nächte VOR der letzten; die letzte Nacht zählt nicht zu ihrem eigenen Maßstab.
    @Test func baselineExcludesLastNight() throws {
        let factor = try #require(sleep(series([0], 5) + series(1...5, 8)))
        #expect(factor.detail.contains("Ø 8"))
    }

    /// Ziel begrenzt: Langschläfer erreichen mit 9 h die volle Punktzahl, Kurzschläfer brauchen trotzdem 7 h.
    @Test func targetIsBounded() throws {
        #expect(try #require(sleep(series([0], 9) + series(1...28, 10))).score == 100)
        #expect(try #require(sleep(series([0], 7) + series(1...28, 5))).score == 100)
        #expect(try #require(sleep(series([0], 6) + series(1...28, 5))).score < 100)
    }

    /// Kürzer = schlechter, aber mit Untergrenze (unvollständige Aufzeichnung ≠ keine Nacht); länger nie über 100.
    @Test func scoreIsMonotoneWithFloorAndCeiling() throws {
        #expect(try #require(sleep(series([0], 7.4) + series(1...28, 8))).rating == .normal)
        let hours: [Double] = [1, 2, 5, 7, 8, 12]
        let scores = try hours.map { try #require(sleep(series([0], $0) + series(1...28, 8))).score }
        #expect(scores == scores.sorted())
        #expect(scores[0] == scores[1])
        #expect(scores[0] > 0)
        #expect(scores[4] == 100 && scores[5] == 100)
        #expect(try #require(sleep(series([0], 1) + series(1...28, 8))).rating == .attention)
    }
}

// MARK: - Ruhepuls & HRV

struct HeartFactorTests {
    private func restingHR(_ values: [DayValue]) -> RecoveryFactor? {
        readiness(health: RecoveryData(restingHR: values)).factor(.restingHR)
    }

    private func hrv(_ values: [DayValue]) -> RecoveryFactor? {
        readiness(health: RecoveryData(hrv: values)).factor(.hrv)
    }

    @Test func restingHRNeedsSevenBaselineDays() {
        #expect(restingHR(series(0...6, 50)) == nil)
        #expect(restingHR(series(0...7, 50)) != nil)
    }

    /// Heute fehlt → gestern; Basis dann ab vorgestern. Älter als gestern → fehlt.
    @Test func restingHRFallsBackToYesterday() throws {
        let factor = try #require(restingHR(series([1], 60) + series(2...8, 50)))
        #expect(factor.detail.contains("Ø 50"))
        #expect(factor.rating == .attention)
        #expect(restingHR(series(2...30, 50)) == nil)
    }

    /// Höher als gewohnt senkt, niedriger nicht.
    @Test func elevatedRestingHRLowersScore() throws {
        let scores = try [45.0, 50, 52, 54, 62].map { try #require(restingHR(series(1...28, 50) + series([0], $0))) }
        #expect(scores.map(\.rating) == [.good, .good, .good, .normal, .attention])
        #expect(scores[0].score == 100 && scores[1].score == 100 && scores[2].score == 100)
        #expect(scores[3].score < 100)
        #expect(scores[4].score < scores[3].score)
    }

    @Test func hrvNeedsTwoRecentValues() {
        let baseline = series(3...30, 60)
        #expect(hrv(baseline + series([0], 60)) == nil)
        #expect(hrv(baseline + series([0, 2], 60)) != nil)
        #expect(hrv(baseline) == nil)
    }

    /// Basis = Tage 3–30, mindestens 7 Werte; Tage 0–2 zählen nicht dazu.
    @Test func hrvBaselineStartsAtDayThree() {
        #expect(hrv(series(0...8, 60)) == nil)
        #expect(hrv(series(0...9, 60)) != nil)
        #expect(hrv(series(0...2, 60) + series(24...30, 60)) != nil)
        #expect(hrv(series(0...2, 60) + series(25...31, 60)) == nil) // Tag 31 zählt nicht mehr
    }

    /// Niedriger als gewohnt senkt, höher nicht.
    @Test func lowerHRVLowersScore() throws {
        let scores = try [72.0, 60, 51, 45, 36].map { try #require(hrv(series(3...30, 60) + series(0...2, $0))) }
        #expect(scores.map(\.rating) == [.good, .good, .normal, .attention, .attention])
        #expect(scores[0].score == 100 && scores[1].score == 100)
        #expect(scores[2].score < 100)
        #expect(scores[3].score < scores[2].score)
        #expect(scores[4].score < scores[3].score)
    }
}

// MARK: - Belastung

struct LoadFactorTests {
    private func load(_ trainings: [Training], ratings: [UUID: TrainingFeedback] = [:]) -> RecoveryFactor? {
        readiness(trainings, ratings: ratings).factor(.load)
    }

    /// Letzte Woche doppelt so viel wie sonst.
    private let heavyWeek = (0...34).map { training($0, load: $0 < 7 ? 200 : 100) }

    @Test func normalWeekIsFullScore() throws {
        let factor = try #require(load(steady))
        #expect(factor.score == 100)
        #expect(factor.rating == .good)
        #expect(factor.detail.contains("100 %"))
        #expect(factor.detail.contains("Herzfrequenz"))
        #expect(factor.detail.contains("nur PlayerPulse-Einheiten"))
    }

    /// Etwas mehr als sonst (108 %) ist noch voll im Rahmen – erst ab 110 % sinkt der Score.
    @Test func slightlyHigherWeekKeepsFullScore() throws {
        let trainings = [training(27, load: 1000), training(20, load: 1000), training(13, load: 1000), training(6, load: 1110)]
        let factor = try #require(load(trainings))
        #expect(factor.detail.contains("108 %"))
        #expect(factor.score == 100)
    }

    /// Hohe Belastungswoche vs. normale Woche – über HF und über Session-RPE.
    @Test func highLoadWeekScoresLowerThanNormalWeek() throws {
        let normalHR = try #require(load(steady))
        let highHR = try #require(load(heavyWeek))
        #expect(highHR.score < normalHR.score)
        #expect(highHR.rating == .attention)

        let easy = rate(steady, 4)
        let hard = rate(steady.filter { $0.date < day(6) }, 4).merging(rate(steady.filter { $0.date >= day(6) }, 8)) { $1 }
        let normalRPE = try #require(load(steady, ratings: easy))
        let highRPE = try #require(load(steady, ratings: hard))
        #expect(normalRPE.detail.contains("Session-RPE"))
        #expect(highRPE.score < normalRPE.score)
        #expect(highRPE.rating == .attention)

        let r = readiness(heavyWeek, health: health())
        #expect(try #require(r.score) < readiness(steady, health: health()).score!)
        #expect(r.headline == "Hohe Belastung erkannt")
    }

    /// Bewertet → Session-RPE hat Vorrang vor der HF, auch wenn die HF „normal“ sagt.
    @Test func sessionRPEIsPreferredWhenRated() throws {
        let hard = rate(steady.filter { $0.date < day(6) }, 4).merging(rate(steady.filter { $0.date >= day(6) }, 8)) { $1 }
        #expect(try #require(load(steady)).score == 100)
        let factor = try #require(load(steady, ratings: hard))
        #expect(factor.detail.contains("Session-RPE"))
        #expect(factor.score < 100)
    }

    /// Alle Einheiten der 28 Tage bewertet, aber erst seit dieser Woche: Session-RPE ohne Status → HF, nie „0“.
    @Test func ratingsOnlyThisWeekFallBackToHeartRate() throws {
        let thisWeek = (0...6).map { training($0) }
        let trainings = thisWeek + (28...40).map { training($0) }
        let factor = try #require(load(trainings, ratings: rate(thisWeek, 5)))
        #expect(factor.detail.contains("Herzfrequenz"))
        #expect(factor == load(trainings))
    }

    /// Unter dem Mindestanteil bewerteter Einheiten → HF statt einer lückenhaften Session-RPE.
    @Test func partlyRatedWeeksUseHeartRate() throws {
        let factor = try #require(load(heavyWeek, ratings: rate(heavyWeek.filter { $0.date >= day(6) }, 5)))
        #expect(factor.detail.contains("Herzfrequenz"))
        #expect(factor == load(heavyWeek))
    }

    /// Alte Bewertungen, aktuelle Einheiten unbewertet: unbewertet zählt nicht als 0 – sonst sähe die Woche leer aus.
    @Test func staleRatingsDoNotMakeTheWeekLookEmpty() throws {
        let ratings = rate(heavyWeek.filter { $0.date < day(29) }, 5)
        let factor = try #require(load(heavyWeek, ratings: ratings))
        #expect(factor.detail.contains("Herzfrequenz"))
        #expect(factor.rating == .attention)
    }

    /// Session-RPE nur ab dem Mindestanteil bewerteter Einheiten der letzten 28 Tage (Tage 0–27).
    @Test func sessionRPENeedsMinimumRatedShare() throws {
        let window = (0..<10).map { training($0 * 3) } // Tage 0…27
        let older = (28...34).map { training($0) } // Tag 28 unbewertet – liegt außerhalb des Fensters
        let needed = Int((Double(window.count) * Readiness.minimumRatedShare).rounded(.up))
        let enough = rate(Array(older.dropFirst()) + window.prefix(needed), 5)
        let tooFew = rate(Array(older.dropFirst()) + window.prefix(needed - 1), 5)
        #expect(try #require(load(window + older, ratings: enough)).detail.contains("Session-RPE"))
        #expect(try #require(load(window + older, ratings: tooFew)).detail.contains("Herzfrequenz"))
    }

    /// Keine Einheiten, Einheiten ohne HF und ohne Bewertung, zu kurze Historie → Faktor fehlt (nie 0).
    @Test func missingLoadDataMeansNoFactor() {
        #expect(load([]) == nil)
        #expect(load((0...34).map { training($0, load: nil) }) == nil)
        #expect(load((0...9).map { training($0) }) == nil)
        let r = readiness((0...34).map { training($0, load: nil) }, health: health())
        #expect(r.missing == [.load, .feel])
        #expect(r.score == 100)
    }

    /// Nur Einheiten älter als 4 Wochen: ausgeruht, nicht „0 %“.
    @Test func noLoadInFourWeeksIsRested() throws {
        let factor = try #require(load((30...45).map { training($0) }))
        #expect(factor.detail.contains("keine Belastung in 4 Wochen"))
        #expect(factor.rating == .good)
    }
}

// MARK: - Spiel

struct MatchPenaltyTests {
    /// Abzug durch eine Einheit (ohne HF-Belastung) mit Ende vor `hours` h – gegenüber derselben Woche ohne sie.
    private func penalty(_ hours: Double, type: SessionType = .match, minutes: Double = 90) throws -> Double {
        let without = try #require(readiness(steady).factor(.load)).score
        let with = try #require(readiness(steady + [session(endedHoursAgo: hours, type: type, minutes: minutes)]).factor(.load)).score
        return without - with
    }

    /// Je frischer das Spiel, desto größer der Abzug; nach 72 h keiner mehr.
    @Test func recentMatchLowersLoadScoreByTime() throws {
        let under24 = try penalty(12), under48 = try penalty(36), under72 = try penalty(60)
        #expect(under24 > under48)
        #expect(under48 > under72)
        #expect(under72 > 0)
        #expect(try penalty(84) == 0)
        #expect(try penalty(-12) == 0) // Spiel nach `now` (Trend für vergangene Tage) zählt nicht
        #expect(try penalty(12, type: .friendly) == under24)
        #expect(try penalty(12, type: .training) == 0)
        #expect(try penalty(12, type: .individual) == 0)
    }

    /// Grenzen (Dauer 0: Start = Ende, damit unabhängig davon, ab wann gezählt wird).
    @Test func bandBoundaries() throws {
        #expect(try penalty(23.9, minutes: 0) == penalty(12))
        #expect(try penalty(24, minutes: 0) == penalty(36))
        #expect(try penalty(47.9, minutes: 0) == penalty(36))
        #expect(try penalty(71.9, minutes: 0) == penalty(60))
        #expect(try penalty(72.1, minutes: 0) == 0)
    }

    /// Hohe Woche plus Spiel: Score bleibt im Bereich 0–100.
    @Test func loadScoreStaysInRange() throws {
        let heavyWeek = (0...34).map { training($0, load: $0 < 7 ? 200 : 100) }
        let factor = try #require(readiness(heavyWeek + [session(endedHoursAgo: 12)]).factor(.load))
        #expect((0...100).contains(factor.score))
    }

    /// Maßgeblich ist das LETZTE Spiel.
    @Test func latestMatchCounts() throws {
        let trainings = steady + [session(endedHoursAgo: 84), session(endedHoursAgo: 12)]
        let factor = try #require(readiness(trainings).factor(.load))
        #expect(factor.score == 100 - (try penalty(12)))
        #expect(factor.detail.contains("Spiel vor 12 h"))
    }

    /// Spiel < 24 h: Faktor auffällig mit eigenem Hinweis → Score gedeckelt, nie „Gute Bereitschaft“.
    @Test func matchWithin24hCapsReadiness() throws {
        let r = readiness(steady + [session(endedHoursAgo: 12)], ratings: [:], health: health())
        let factor = try #require(r.factor(.load))
        #expect(factor.rating == .attention)
        #expect(factor.hint == "Spiel vor weniger als 24 h – Erholungsphase")
        #expect(try #require(r.score) <= Readiness.attentionCap)
        #expect(r.status != .good)
        #expect(r.headline == factor.hint)

        let dayAfter = try #require(readiness(steady + [session(endedHoursAgo: 36)], health: health()).factor(.load))
        #expect(dayAfter.rating != .attention)
        #expect(dayAfter.hint == "Hohe Belastung erkannt")
    }

    /// Ohne Belastungsstatus (neue Nutzer, Einheiten ohne HF und RPE) erzeugt ein Spiel < 24 h trotzdem einen auffälligen
    /// Belastungsfaktor – der Tag nach dem Spiel ist nie „gute Bereitschaft“.
    @Test func matchWithin24hWithoutLoadHistory() {
        let r = readiness([session(endedHoursAgo: 12)], health: health())
        #expect(r.factor(.load)?.rating == .attention)
        #expect(r.status != .good)
    }
}

// MARK: - Empfinden

struct FeelFactorTests {
    /// Basis: 4 Trainings mit RPE 5 (Tage 8–14), aktuell 2 Trainings (Tage 1, 3).
    private func feel(recent: Int, extra: [(daysAgo: Int, rpe: Int, type: SessionType)] = [], baselineDays: [Int] = [8, 10, 12, 14],
                      recentDays: [Int] = [1, 3]) -> RecoveryFactor? {
        let base = baselineDays.map { training($0, load: nil) }
        let current = recentDays.map { training($0, load: nil) }
        let others = extra.map { (training: training($0.daysAgo, load: nil, type: $0.type), rpe: $0.rpe) }
        var ratings = rate(base, 5).merging(rate(current, recent)) { $1 }
        for other in others { ratings.merge(rate([other.training], other.rpe)) { $1 } }
        return readiness(base + current + others.map { $0.training }, ratings: ratings).factor(.feel)
    }

    @Test func harderThanUsualLowersScore() throws {
        let same = try #require(feel(recent: 5)), bitHarder = try #require(feel(recent: 6)), muchHarder = try #require(feel(recent: 8))
        #expect(same.score == 100 && same.rating == .good)
        #expect(bitHarder.rating == .normal && bitHarder.score < 100)
        #expect(muchHarder.rating == .attention && muchHarder.score < bitHarder.score)
        #expect(try #require(feel(recent: 2)).score == 100) // leichter als sonst ist kein Abzug
    }

    @Test func needsTwoRecentAndFourUsualRatings() {
        #expect(feel(recent: 5, recentDays: [1]) == nil)
        #expect(feel(recent: 5, baselineDays: [8, 10, 12]) == nil)
        #expect(feel(recent: 5, baselineDays: [8, 10, 12, 34]) != nil)
        #expect(feel(recent: 5, baselineDays: [8, 10, 12, 35]) == nil)
    }

    /// Tag 7 gehört zur Basis, nicht zu „aktuell“.
    @Test func daySevenBelongsToBaseline() throws {
        let factor = try #require(feel(recent: 6, extra: [(7, 9, .training)]))
        #expect(factor.rating == .good)
    }

    /// Spiele fühlen sich immer härter an – nur Trainings werden verglichen.
    @Test func matchesAreIgnored() throws {
        let factor = try #require(feel(recent: 5, extra: [(1, 10, .match), (2, 10, .friendly), (2, 10, .individual)]))
        #expect(factor.rating == .good)
        #expect(factor.score == 100)
    }

    /// Ohne Feel-Faktor (nur Spiele bewertet) fehlt er – kein Abzug.
    @Test func onlyRatedMatchesMeansMissing() {
        let matches: [(daysAgo: Int, rpe: Int, type: SessionType)] = [(1, 8, .match), (2, 8, .match), (8, 5, .match), (9, 5, .match), (10, 5, .match), (11, 5, .match)]
        #expect(feel(recent: 5, extra: matches, baselineDays: [], recentDays: []) == nil)
    }
}

// MARK: - Trend

struct ReadinessTrendTests {
    @Test func risingFallingStable() {
        #expect(Readiness.trend([80, 70, 70, 70]) == .rising)
        #expect(Readiness.trend([60, 70, 70, 70]) == .falling)
        #expect(Readiness.trend([72, 70, 70, 70]) == .stable)
    }

    @Test func boundariesAreFiveInclusive() {
        #expect(Readiness.trend([75, 70]) == .rising)
        #expect(Readiness.trend([65, 70]) == .falling)
        #expect(Readiness.trend([74, 70]) == .stable)
        #expect(Readiness.trend([66, 70]) == .stable)
        #expect(Readiness.trend([75, 70, 70, 71]) == .stable) // Mittel 70,33 – nicht ganzzahlig abrunden
    }

    @Test func noTrendWithoutTodayOrPreviousValue() {
        #expect(Readiness.trend([]) == nil)
        #expect(Readiness.trend([70]) == nil)
        #expect(Readiness.trend([nil, 70, 70]) == nil)
        #expect(Readiness.trend([70, nil, nil]) == nil)
    }

    /// Bis zu 3 vorherige VERFÜGBARE Werte: Lücken werden übersprungen, ältere bleiben außen vor.
    @Test func usesUpToThreeAvailablePreviousValues() {
        #expect(Readiness.trend([70, nil, 60, 60, 80]) == .stable)
        #expect(Readiness.trend([70, 70, 70, 70, 10]) == .stable)
    }

    @Test func trendTitles() {
        #expect(Readiness.Trend.rising.title == "steigend")
        #expect(Readiness.Trend.falling.title == "fallend")
        #expect(Readiness.Trend.stable.title == "stabil")
    }
}
