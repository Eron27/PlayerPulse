import Foundation
import Testing
@testable import PlayerPulse

// Phase 10 (E44): InsightEngine – Hinweise nur gegen die eigene Historie, priorisiert, höchstens 1 Haupt + 2 weitere.
// Fester Zeitpunkt wie in RecoveryTests: Mittwoch 28.10.2026 12:00 MEZ, ISO-8601-Kalender Europe/Berlin. „Tag d“ = d Tage
// vor heute. Alles reine Werte – keine Health-Daten. Schwellen kommen aus den bestehenden Bewertungen (Readiness,
// LoadAnalysis, Performance Index, Testreihen); die Tests prüfen, dass die Engine genau dort und nur dort „auffällig“ sagt.

private let berlin: Calendar = {
    var calendar = Calendar(identifier: .iso8601)
    calendar.timeZone = TimeZone(identifier: "Europe/Berlin")!
    return calendar
}()

private let now = berlin.date(from: DateComponents(year: 2026, month: 10, day: 28, hour: 12))!

private func day(_ daysAgo: Int, _ hour: Int = 0) -> Date {
    berlin.date(bySettingHour: hour, minute: 0, second: 0, of: berlin.date(byAdding: .day, value: -daysAgo, to: now)!)!
}

// MARK: - Bausteine

private func series(_ daysAgo: some Sequence<Int>, _ value: Double) -> [DayValue] {
    daysAgo.map { DayValue(date: day($0), value: value) }
}

/// Gewohnt: Schlaf 8 h (Nächte 1–28), Ruhepuls 50 (Tage 1–28), HRV 60 (Tage 3–30); dazu die heutigen Werte
/// (HRV „heute“ = Mittel der Tage 0–2). nil = diese Messgröße fehlt ganz.
private func health(sleep: Double? = 8, restingHR: Double? = 50, hrv: Double? = 60,
                    usualSleep: Double = 8, usualRestingHR: Double = 50, usualHRV: Double = 60) -> RecoveryData {
    RecoveryData(
        sleepHours: sleep.map { series(1...28, usualSleep) + series([0], $0) } ?? [],
        restingHR: restingHR.map { series(1...28, usualRestingHR) + series([0], $0) } ?? [],
        hrv: hrv.map { series(3...30, usualHRV) + series(0...2, $0) } ?? [])
}

/// HF-Belastung je Tag (ohne Bewertungen → HF ist die Hauptbelastung): jeder Tag in `days` 100, einzelne Tage überschrieben,
/// 0 = Ruhetag. Standard Tage 0–34 → Wochen je 700, Quotient 100 %, keine Serie.
private func loads(_ overrides: [Int: Double] = [:], days: ClosedRange<Int> = 0...34) -> [ActivitySession] {
    merged(days.compactMap { daysAgo -> Training? in
        let load = overrides[daysAgo] ?? 100
        guard load > 0 else { return nil }
        return Training(id: UUID(), date: day(daysAgo, 10), duration: 90 * 60, distance: 0, energy: 0, averageHR: nil, maxHR: nil,
                        session: SessionMetadata(type: .training, load: load))
    })
}

/// Letzte 7 Tage nur EINE Einheit (heute) – nie eine Serie. Gekoppelter Quotient 4·x / (2100 + x):
/// 1400 → 160 %, 1020 → 131 %, 1011 → 130 %, 525 → 80 %, 519 → 79 %, 300 → 50 %.
private func week(today load: Double) -> [ActivitySession] {
    loads([0: load, 1: 0, 2: 0, 3: 0, 4: 0, 5: 0, 6: 0])
}

private func speed(_ daysAgo: Int, _ metersPerSecond: Double, accuracy: Double? = 5) -> InsightInputs.SpeedPoint {
    InsightInputs.SpeedPoint(sessionID: UUID(), date: day(daysAgo, 9), speed: metersPerSecond, accuracy: accuracy)
}

/// 5 Einheiten mit gutem GPS, Bestwert 8,2 m/s; die letzte (vor 3 Tagen) ist kein Rekord. Ein neuer Bestwert braucht
/// mehr als 8,2 + 5 % = 8,61 m/s.
private func usualSpeeds(accuracy: Double? = 5) -> [InsightInputs.SpeedPoint] {
    [speed(40, 8.0, accuracy: accuracy), speed(30, 8.2, accuracy: accuracy), speed(20, 7.9, accuracy: accuracy),
     speed(10, 8.1, accuracy: accuracy), speed(3, 7.95, accuracy: accuracy)]
}

private func factor(_ kind: PerformanceFactorKind, _ percentile: Double, weight: Double) -> PerformanceFactor {
    PerformanceFactor(kind: kind, value: 1, percentile: percentile, weight: weight, historyWeeks: 30, provisional: false)
}

/// Alle drei Faktoren mit den Modellgewichten 50/25/25.
private func factors(aerobic: Double = 50, training: Double = 50, speed: Double = 50) -> [PerformanceFactor] {
    [factor(.aerobic, aerobic, weight: 0.5), factor(.trainingBase, training, weight: 0.25), factor(.speed, speed, weight: 0.25)]
}

private func score(_ factors: [PerformanceFactor]) -> Double {
    factors.reduce(0) { $0 + $1.percentile * $1.weight }
}

/// 52 Wochen lang `before`, aktuell `current` → Veränderung über 4 Wochen = Score-Differenz. Sprint-Rohwerte für
/// „über/unter deinem Verlauf“: aktueller Wert gegen den 12-Monats-Median (m/s).
private func performance(before: [PerformanceFactor] = factors(), current: [PerformanceFactor] = factors(),
                         confidence: PerformanceConfidence = .good,
                         speedNow: Double? = 8.0, speedUsual: Double? = 8.0) -> PerformanceReport {
    let old = PerformanceSnapshot(date: day(28), factors: before, missing: [:], coverage: 1, score: score(before), confidence: confidence)
    let latest = PerformanceSnapshot(date: now, factors: current, missing: [:], coverage: 1, score: score(current), confidence: confidence)
    return PerformanceReport(current: latest, history: Array(repeating: old, count: 52) + [latest],
                             stats: [.speed: FactorStats(now: speedNow, yearAgo: nil, baseline: speedUsual, best: nil)])
}

/// VO₂max: je 3 Schätzungen um heute (Tage 1, 5, 10) und um vor 90 Tagen (Tage 91, 95, 100) – Median = der Wert.
private func vo2(current: Double?, before: Double?) -> PerformanceInputs {
    func values(_ days: [Int], _ value: Double?) -> [TimedValue] {
        value.map { value in days.map { TimedValue(date: day($0, 8), value: value) } } ?? []
    }
    return PerformanceInputs(vo2max: values([1, 5, 10], current) + values([91, 95, 100], before))
}

/// Standardisierter Test (erste Methode der Art), Ergebnis in der Einheit des Tests.
private func performanceTest(_ type: PerformanceTestType, _ daysAgo: Int, _ result: Double) -> PerformanceTest {
    var test = PerformanceTest(type: type, date: day(daysAgo, 12), method: type.methods[0], recordedAt: day(daysAgo, 13))
    switch type {
    case .sprint30: test.attempts = [result, result + 0.05, result + 0.1]
    case .submaxRun:
        test.exerciseHR = result
        test.recoveryDrop = 30
    case .yoyoIR1, .yoyoIR2: test.distance = result
    }
    return test
}

/// Alles im eigenen Bereich, überall genug Historie.
private func normal() -> InsightInputs {
    InsightInputs(sessions: loads(), recovery: health(), speeds: usualSpeeds(), performance: performance(),
                  performanceInputs: vo2(current: 50, before: 50),
                  tests: [performanceTest(.sprint30, 30, 4.5), performanceTest(.sprint30, 3, 4.5)], now: now)
}

/// Je Art ein Szenario, das (ausgehend von `normal`) genau diesen Insight auslöst.
private func scenario(_ kind: Insight.Kind) -> InsightInputs {
    var inputs = normal()
    switch kind {
    case .sleepLow: inputs.recovery = health(sleep: 5)
    case .restingHRHigh: inputs.recovery = health(restingHR: 58)
    case .hrvLow: inputs.recovery = health(hrv: 40)
    case .loadHigh: inputs.sessions = week(today: 1400)
    case .loadStreak: inputs.sessions = loads([0: 150, 1: 150, 2: 150])
    case .loadLow: inputs.sessions = week(today: 300)
    case .loadWithWeakRecovery:
        inputs.sessions = week(today: 1400)
        inputs.recovery = health(sleep: 5, restingHR: 58)
    case .speedRecord: inputs.speeds = usualSpeeds() + [speed(1, 9.0)]
    case .speedAbove: inputs.performance = performance(speedNow: 8.8)
    case .speedBelow: inputs.performance = performance(speedNow: 7.2)
    case .testResult: inputs.tests = [performanceTest(.sprint30, 20, 4.5), performanceTest(.sprint30, 2, 4.25)]
    case .enduranceTrend: inputs.performanceInputs = vo2(current: 50, before: 45)
    case .performanceChange: inputs.performance = performance(current: factors(aerobic: 70, speed: 80))
    }
    return inputs
}

private func report(_ inputs: InsightInputs) -> InsightReport {
    InsightEngine.report(inputs, calendar: berlin)
}

private func insight(_ kind: Insight.Kind, domain: Insight.Domain = .recovery, quality: Insight.Quality = .solid,
                     strength: Double = 1, date: Date = now) -> Insight {
    Insight(kind: kind, domain: domain, title: "", observation: "", comparison: "", deviation: "", short: "", meaning: "", suggestion: nil,
            dataUsed: [], limitations: [], references: [], quality: quality, strength: strength, date: date, destination: .readiness)
}

private extension InsightReport {
    var kinds: [Insight.Kind] { all.map(\.kind) }
    func insight(_ kind: Insight.Kind) -> Insight? { all.first { $0.kind == kind } }
    func missing(_ prefix: String) -> [String] { notEnoughData.filter { $0.hasPrefix(prefix) } }
}

private extension Insight {
    var texts: [String] { [title, observation, comparison, deviation, short, meaning, suggestion ?? ""] + dataUsed + limitations }
}

// MARK: - 1. Normale Werte

struct InsightNormalTests {
    /// Alles im eigenen Bereich, genug Historie → nichts behaupten, aber auch nichts als „fehlt“ melden.
    @Test func normalValuesGiveNoInsight() {
        let result = report(normal())
        #expect(result.all.isEmpty)
        #expect(result.main == nil && result.secondary.isEmpty && result.shown.isEmpty)
        #expect(result.notEnoughData.isEmpty)
        #expect(!result.buildingUp)
    }
}

// MARK: - 2. Starke Abweichung → Insight je Art

struct InsightKindTests {
    @Test(arguments: Insight.Kind.allCases)
    func eachKindHasExactlyItsInsight(kind: Insight.Kind) throws {
        let result = report(scenario(kind))
        #expect(result.kinds == [kind])
        let found = try #require(result.main)
        #expect(found.strength > 0)
        #expect(!found.title.isEmpty && !found.observation.isEmpty && !found.comparison.isEmpty && !found.deviation.isEmpty)
        #expect(!found.short.isEmpty && found.short.count <= 60)
        #expect(!found.dataUsed.isEmpty && !found.limitations.isEmpty)
    }

    /// Beschriftete Kurzform je Art (Karte und kombinierter Hinweis).
    @Test(arguments: Insight.Kind.allCases)
    func shortIsLabelled(kind: Insight.Kind) throws {
        let found = try #require(report(scenario(kind)).insight(kind))
        let label: String = switch kind {
        case .sleepLow: "Schlaf −3 h 0 min"
        case .restingHRHigh: "Ruhepuls +8 bpm"
        case .hrvLow: "HRV −35 %"
        case .loadHigh: "Belastung 160 %"
        case .loadLow: "Belastung 50 %"
        case .loadStreak: "3 Tage in Folge viel Belastung"
        case .loadWithWeakRecovery: "Belastung 160 % · Schlaf −3 h 0 min · Ruhepuls +8 bpm"
        case .speedRecord: "Bestwert "
        case .speedAbove: "Spitzentempo +10 %"
        case .speedBelow: "Spitzentempo −10 %"
        case .testResult: "30-m-Sprint −"
        case .enduranceTrend: "VO₂max +5"
        case .performanceChange: "Index +18 Punkte"
        }
        #expect(found.short.hasPrefix(label), "\(found.short)")
    }

    /// Stunden wie in der Health-App: „5 h 10 min“, keine Kommastunden; nie negativ.
    @Test func durationFormatting() {
        #expect(InsightEngine.duration(5 + 10.0 / 60) == "5 h 10 min")
        #expect(InsightEngine.duration(1) == "1 h 0 min")
        #expect(InsightEngine.duration(0.5) == "30 min")
        #expect(InsightEngine.duration(59.6 / 60) == "1 h 0 min") // 59,6 min → 60 min
        #expect(InsightEngine.duration(0) == "0 min")
        #expect(InsightEngine.duration(-1) == "0 min")
    }

    @Test func sleepLowComparesWithOwnNights() throws {
        let sleep = try #require(report(scenario(.sleepLow)).insight(.sleepLow))
        #expect(sleep.domain == .recovery && sleep.destination == .readiness)
        #expect(sleep.observation == "Letzte Nacht: 5 h 0 min Schlaf.")
        #expect(sleep.comparison.contains("28 gemessenen Nächten") && sleep.comparison.hasSuffix("8 h 0 min."))
        #expect(sleep.deviation == "3 h 0 min weniger als dein Schnitt")
        #expect(abs(sleep.strength - 1.875 * 0.7) < 1e-9) // (1 − 5/8) / 0,2; Ruhepuls und HRV gut → × 0,7
        #expect(sleep.quality == .solid) // 62,5 % – noch plausibel
        #expect(sleep.date == now)
    }

    @Test func restingHRHighShowsBeatsAboveOwnAverage() throws {
        let restingHR = try #require(report(scenario(.restingHRHigh)).insight(.restingHRHigh))
        #expect(restingHR.deviation == "8 bpm über deinem Schnitt")
        #expect(restingHR.comparison.contains("28 gemessenen Tagen") && restingHR.comparison.contains("50 bpm"))
        #expect(abs(restingHR.strength - 1.6 * 0.7) < 1e-9) // 8 / 5, einzeln auffällig → × 0,7
        #expect(restingHR.quality == .solid)
    }

    /// HRV (SDNN-Spotmessung) ist nie „solide“.
    @Test func hrvLowIsAlwaysLimited() throws {
        let hrv = try #require(report(scenario(.hrvLow)).insight(.hrvLow))
        #expect(hrv.quality == .limited)
        #expect(hrv.observation.contains("40 ms") && hrv.comparison.contains("60 ms"))
        #expect(hrv.deviation == "HRV etwa 35 % unter deinem Schnitt") // 33 % → auf 5 % gerundet
    }

    @Test func loadHighUsesWeeklyStatus() throws {
        let load = try #require(report(scenario(.loadHigh)).insight(.loadHigh))
        #expect(load.domain == .load && load.destination == .load)
        #expect(load.deviation.hasPrefix("160 %"))
        #expect(load.quality == .solid) // 4 Wochen Basis, nicht vorläufig
        #expect(load.comparison.hasPrefix("Dein Wochenschnitt"))
        #expect(load.references.map(\.citation) == [InsightEngine.impellizzeri2020.citation]) // HF-Belastung: kein Foster
    }

    /// Nach einer Pause (7 Tage davor ohne Belastung) wird der Sprung als solcher erklärt.
    @Test func loadHighAfterBreakExplainsJump() throws {
        var inputs = normal()
        inputs.sessions = loads(Dictionary(uniqueKeysWithValues: (1...13).map { ($0, 0.0) }).merging([0: 1400]) { $1 })
        let load = try #require(report(inputs).insight(.loadHigh))
        #expect(load.comparison.hasPrefix("Die 7 Tage davor ohne Belastung"))
    }

    /// Foster (Session-RPE) nur, wenn die Belastung wirklich Session-RPE ist.
    @Test func fosterOnlyForSessionRPE() throws {
        let trainings = (0...34).map { daysAgo in
            Training(id: UUID(), date: day(daysAgo, 10), duration: 90 * 60, distance: 0, energy: 0, averageHR: nil, maxHR: nil,
                     session: SessionMetadata(type: .training, load: nil))
        }
        // Tage 0–2 RPE 8 (720), sonst RPE 4 (360): Serie, Wochenstatus normal (129 %).
        let ratings = Dictionary(uniqueKeysWithValues: trainings.enumerated().map { index, training in
            (training.id, TrainingFeedback.rating(training.id, index <= 2 ? 8 : 4, date: training.date))
        })
        var inputs = normal()
        inputs.sessions = merged(trainings, ratings: ratings)
        let rpe = try #require(report(inputs).insight(.loadStreak))
        #expect(rpe.references.contains(InsightEngine.foster))
        #expect(rpe.observation.contains("Session-RPE"))

        let heartRate = try #require(report(scenario(.loadStreak)).insight(.loadStreak))
        #expect(!heartRate.references.contains(InsightEngine.foster))
    }

    @Test func loadStreakCountsDaysAboveUsualTrainingDay() throws {
        let streak = try #require(report(scenario(.loadStreak)).insight(.loadStreak))
        #expect(streak.title == "3 Tage in Folge über deinem üblichen Trainingstag")
        #expect(streak.comparison.hasSuffix(": 100.")) // Median eines Trainingstags
        #expect(streak.deviation == "3 Tage in Folge, im Mittel 150 % deines üblichen Trainingstags")
        #expect(abs(streak.strength - 1.5 / 1.3) < 1e-9) // 3/3 × min(1,5 / 1,3; 1,5)
    }

    /// Weniger Training ist ein Hinweis, keine Warnung: Stärke höchstens 0,5 – auch nach einer ganzen Pausenwoche.
    @Test func loadLowIsAHint() throws {
        let low = try #require(report(scenario(.loadLow)).insight(.loadLow))
        #expect(low.deviation.hasPrefix("50 %"))
        #expect(low.strength <= 0.5)
        var inputs = normal()
        inputs.sessions = week(today: 20) // 4 %
        let pause = try #require(report(inputs).insight(.loadLow))
        #expect(pause.strength <= 0.5)
        // Schon ein schwacher, unsicherer, isolierter Erholungs-Hinweis (HRV 75 %: 1,25 × 0,7 × Qualität 0,6 = 0,525) steht davor.
        inputs.recovery = health(hrv: 45)
        #expect(report(inputs).main?.kind == .hrvLow)
    }

    @Test func speedRecordComparesWithEarlierGoodSessions() throws {
        let record = try #require(report(scenario(.speedRecord)).insight(.speedRecord))
        #expect(record.domain == .speed && record.destination == .sprints && record.quality == .solid)
        #expect(record.comparison.contains("aus 5 Einheiten"))
        #expect(record.date == day(1, 9))
        #expect(abs(record.strength - (9.0 - 8.2) / (8.2 * 0.05)) < 1e-9)
    }

    @Test func speedAboveAndBelowFollowOwnMedian() throws {
        let above = try #require(report(scenario(.speedAbove)).insight(.speedAbove))
        let below = try #require(report(scenario(.speedBelow)).insight(.speedBelow))
        #expect(above.deviation == "+10 %" && below.deviation == "−10 %") // ±0,8 / 8
        #expect(above.quality == .limited && below.quality == .limited)
        #expect(above.title == "Spitzentempo über deinem Verlauf" && below.title == "Spitzentempo unter deinem Verlauf")
        #expect(above.date == day(3, 9) && below.date == day(3, 9)) // Datum der letzten guten Einheit, nicht „heute“
    }

    /// Ein Rekord ersetzt „über deinem Verlauf“ – nicht beides für dieselbe Sache.
    @Test func speedRecordSuppressesSpeedAbove() {
        var inputs = scenario(.speedRecord)
        inputs.performance = performance(speedNow: 9.0)
        #expect(report(inputs).kinds == [.speedRecord])
    }

    @Test func sprintTestImprovementIsSpeedDomain() throws {
        let test = try #require(report(scenario(.testResult)).insight(.testResult))
        #expect(test.domain == .speed && test.destination == .tests)
        #expect(test.title == "30-m-Sprint: verbessert")
        #expect(test.quality == .solid) // Lichtschranke, 3 Versuche
        #expect(test.date == day(2, 12))
        #expect(test.meaning.hasPrefix("Größer als die übliche Messschwankung"))
    }

    @Test func yoyoChangeIsEnduranceDomain() throws {
        var inputs = normal()
        inputs.tests = [performanceTest(.yoyoIR1, 30, 1000), performanceTest(.yoyoIR1, 5, 1200)]
        let better = try #require(report(inputs).insight(.testResult))
        #expect(better.domain == .endurance && better.title == "Yo-Yo IR1: verbessert")
        inputs.tests = [performanceTest(.yoyoIR1, 30, 1000), performanceTest(.yoyoIR1, 5, 850)]
        #expect(report(inputs).insight(.testResult)?.title == "Yo-Yo IR1: verschlechtert")
    }

    /// Submax asymmetrisch (Buchheit 2012): gesunken spricht für bessere Ausdauer, gestiegen ist unklar – kein Leistungsverlust.
    @Test func submaxHigherIsUnclearNotWorse() throws {
        var inputs = normal()
        inputs.tests = [performanceTest(.submaxRun, 20, 150), performanceTest(.submaxRun, 2, 160)]
        let higher = try #require(report(inputs).insight(.testResult))
        #expect(higher.title == "Submax-Lauf: höher – Müdigkeit, Hitze oder Tagesform möglich")
        #expect(higher.meaning.contains("unklar") && higher.meaning.contains("nicht belegt"))
        #expect(!higher.title.contains("verschlechtert") && !higher.meaning.contains("Messschwankung"))
        #expect(higher.suggestion?.contains("Wiederhole") == true)

        inputs.tests = [performanceTest(.submaxRun, 20, 150), performanceTest(.submaxRun, 2, 140)]
        let lower = try #require(report(inputs).insight(.testResult))
        #expect(lower.title == "Submax-Lauf: niedriger – spricht für bessere Ausdauer")
        #expect(lower.suggestion == nil)
    }

    /// Nicht standardisierte Methode (Handstoppung) → eingeschränkte Datenbasis.
    @Test func handTimedTestIsLimited() throws {
        var inputs = normal()
        var old = PerformanceTest(type: .sprint30, date: day(20, 12), method: .handTimed, recordedAt: day(20, 13))
        old.attempts = [4.8, 4.9, 5.0]
        var new = PerformanceTest(type: .sprint30, date: day(2, 12), method: .handTimed, recordedAt: day(2, 13))
        new.attempts = [4.3, 4.4, 4.5] // −0,5 s > 0,35 s
        inputs.tests = [old, new]
        #expect(try #require(report(inputs).insight(.testResult)).quality == .limited)
    }

    @Test func enduranceTrendBothDirections() throws {
        let up = try #require(report(scenario(.enduranceTrend)).insight(.enduranceTrend))
        #expect(up.title == "Cardio-Fitness gestiegen" && up.quality == .limited && up.destination == .performance)
        #expect(up.observation.contains(": 50 ml/kg/min") && up.comparison == "Vor 90 Tagen: 45 ml/kg/min.") // ganze Zahlen
        #expect(up.date == day(1, 8)) // jüngste VO₂max-Schätzung, nicht „heute“
        #expect(up.suggestion == nil)
        var inputs = normal()
        inputs.performanceInputs = vo2(current: 41, before: 45)
        let down = try #require(report(inputs).insight(.enduranceTrend))
        #expect(down.title == "Cardio-Fitness gesunken")
        #expect(down.suggestion == "Prüfe, ob dein Gewicht in Apple Health stimmt.")
    }

    /// Prove-it (rot): Ganze Zahlen machen aus +3,1 „+3 ml/kg/min (mehr als die Toleranz von ±3)“ – Zahl und Text widersprechen sich.
    @Test func enduranceDeviationDoesNotContradictTolerance() throws {
        var inputs = normal()
        inputs.performanceInputs = vo2(current: 48.1, before: 45)
        let trend = try #require(report(inputs).insight(.enduranceTrend))
        #expect(!trend.deviation.hasPrefix("+3 ml/kg/min"), "\(trend.deviation)")
        #expect(trend.short != "VO₂max +3", "\(trend.short)")
    }

    /// Treiber = größte Änderung von Perzentil × Gewicht – nicht die größte Perzentil-Änderung.
    /// Ausdauer +20 × 0,5 = +10 schlägt Schnelligkeit +30 × 0,25 = +7,5.
    @Test func performanceChangeNamesWeightedDriver() throws {
        let change = try #require(report(scenario(.performanceChange)).insight(.performanceChange))
        #expect(change.title == "Performance Index gestiegen")
        #expect(change.deviation == "+18 Punkte · vor allem durch Ausdauer") // 67,5 − 50
        #expect(change.meaning.hasPrefix("Hauptgrund ist Ausdauer"))
        #expect(change.quality == .solid)
    }

    @Test func performanceChangeDriverWhenFalling() throws {
        var inputs = normal()
        // Ausdauer −5 × 0,5 = −2,5; Schnelligkeit −50 × 0,25 = −12,5 → Schnelligkeit; Index 50 → 35.
        inputs.performance = performance(current: factors(aerobic: 45, speed: 0))
        let change = try #require(report(inputs).insight(.performanceChange))
        #expect(change.title == "Performance Index gesunken")
        #expect(change.deviation == "−15 Punkte · vor allem durch Schnelligkeit")
        inputs.performance = performance(current: factors(training: 90))
        #expect(report(inputs).insight(.performanceChange)?.deviation.hasSuffix("vor allem durch Trainingszeit") == true)
        #expect(change.meaning.contains("Kein Leistungsverlust belegt") == false) // Treiber unter deinem Üblichen
    }

    /// Rückgang, weil ein hohes Niveau zum Üblichen wird (Treiber wieder „im Bereich deines Üblichen“) → kein Leistungsverlust.
    @Test func performanceDropToUsualIsNoLoss() throws {
        var inputs = normal()
        inputs.performance = performance(before: factors(aerobic: 90), current: factors()) // 70 → 50
        let change = try #require(report(inputs).insight(.performanceChange))
        #expect(change.title == "Performance Index gesunken")
        #expect(change.meaning.contains("Kein Leistungsverlust belegt"))
        inputs.performance = performance(before: factors(), current: factors(aerobic: 90)) // gestiegen: kein Zusatz
        #expect(report(inputs).insight(.performanceChange)?.meaning.contains("Kein Leistungsverlust") == false)
    }

    @Test func performanceChangeQualityFollowsConfidence() {
        var inputs = normal()
        inputs.performance = performance(current: factors(aerobic: 80), confidence: .limited)
        #expect(report(inputs).insight(.performanceChange)?.quality == .limited)
    }

    /// Andere Faktoren/Quellen = anderer Index → keine Veränderung behaupten.
    @Test func performanceChangeNeedsSameSources() {
        var inputs = normal()
        let before = [factor(.aerobic, 50, weight: 2.0 / 3), factor(.trainingBase, 50, weight: 1.0 / 3)]
        inputs.performance = performance(before: before, current: factors(aerobic: 90, speed: 90))
        #expect(report(inputs).all.isEmpty)
    }
}

// MARK: - 3. Zu wenig Daten

struct InsightNotEnoughDataTests {
    @Test func sleepNeedsFiveNights() {
        var inputs = normal()
        inputs.recovery.sleepHours = series(1...4, 8) + series([0], 4)
        let result = report(inputs)
        #expect(result.all.isEmpty) // 4 h – aber noch kein persönlicher Schnitt
        #expect(result.notEnoughData == result.missing("Schlaf:"))
        #expect(result.missing("Schlaf:").first?.contains("5 Nächte") == true)

        inputs.recovery.sleepHours = series(1...5, 8) + series([0], 4)
        #expect(report(inputs).kinds == [.sleepLow])
    }

    /// Prove-it (rot): Ohne Profilwert liefert die Bereitschaft bei < 7 Tagen Historie gar keinen Ruhepuls-Faktor –
    /// die Engine meldet dann „kein aktueller Wert“, obwohl der heutige Wert vorliegt und nur der Schnitt fehlt.
    @Test func restingHRNeedsSevenDaysWithoutProfile() {
        var inputs = normal()
        inputs.recovery.restingHR = series(1...6, 50) + series([0], 70)
        let result = report(inputs)
        #expect(result.all.isEmpty)
        #expect(result.missing("Ruhepuls: weniger als 7 Tage").count == 1)
        #expect(result.missing("Ruhepuls: kein aktueller Wert").isEmpty)
    }

    /// Mit Profilwert gibt es den Faktor – aber der Insight vergleicht nur mit der eigenen Health-Historie.
    @Test func restingHRWithProfileButShortHistory() {
        var inputs = normal()
        inputs.profile = PlayerProfile(restingHRBaseline: 50)
        inputs.recovery.restingHR = series(1...6, 50) + series([0], 70)
        let result = report(inputs)
        #expect(result.all.isEmpty)
        #expect(result.notEnoughData.count == 1)
        #expect(result.missing("Ruhepuls: weniger als 7 Tage").count == 1)

        inputs.recovery.restingHR = series(1...7, 50) + series([0], 70)
        #expect(report(inputs).kinds == [.restingHRHigh])
    }

    @Test func hrvNeedsTwoRecentAndSevenEarlierValues() {
        var inputs = normal()
        inputs.recovery.hrv = series(3...8, 60) + series(0...2, 30) // nur 6 Basistage
        #expect(report(inputs).all.isEmpty)
        #expect(report(inputs).notEnoughData == report(inputs).missing("HRV:"))

        inputs.recovery.hrv = series(3...30, 60) + series([0], 30) // nur 1 aktueller Wert
        #expect(report(inputs).all.isEmpty)
        #expect(report(inputs).missing("HRV:").count == 1)

        inputs.recovery.hrv = series(3...9, 60) + series(0...1, 30)
        #expect(report(inputs).kinds == [.hrvLow])
    }

    @Test func loadNeedsTwoWeeks() {
        var inputs = normal()
        inputs.sessions = loads([0: 1400], days: 0...12)
        let result = report(inputs)
        #expect(result.all.isEmpty)
        #expect(result.notEnoughData == result.missing("Belastung:"))
        #expect(result.missing("Belastung:").first?.contains("2 Wochen") == true)

        inputs.sessions = loads(days: 0...13)
        #expect(report(inputs).notEnoughData.isEmpty)
    }

    /// Ab 2 Wochen gibt es einen Status – vorläufig, also „eingeschränkt“.
    @Test func provisionalLoadIsLimited() {
        var inputs = normal()
        inputs.sessions = loads([0: 1400, 1: 0, 2: 0, 3: 0, 4: 0, 5: 0, 6: 0], days: 0...13)
        let high = report(inputs).insight(.loadHigh)
        #expect(high?.quality == .limited)
    }

    /// Lange Pause (keine Einheit in 4 Wochen, davor Monate Historie) → Status „Erholung“ ohne Prozentwert: nicht „noch keine
    /// 2 Wochen Verlauf“ behaupten, sondern „keine Einheiten im Vergleichszeitraum“.
    @Test func longBreakIsNotMissingHistory() {
        var inputs = normal()
        inputs.sessions = loads(days: 29...90)
        let result = report(inputs)
        #expect(result.all.isEmpty)
        #expect(result.missing("Belastung: noch keine 2 Wochen").isEmpty)
        #expect(result.missing("Belastung: keine Einheiten in deinem Vergleichszeitraum").count == 1)
    }

    @Test func speedNeedsFourGoodSessions() {
        var inputs = normal()
        inputs.speeds = [speed(30, 8.0), speed(20, 8.1), speed(1, 9.0)]
        inputs.performance = performance(speedNow: 9.0)
        let result = report(inputs)
        #expect(result.all.isEmpty)
        #expect(result.notEnoughData == result.missing("Schnelligkeit:"))

        inputs.speeds = [speed(40, 7.9), speed(30, 8.0), speed(20, 8.1), speed(1, 9.0)] // 9,0 > 8,1 + 5 %
        #expect(report(inputs).kinds == [.speedRecord])
    }

    @Test func enduranceNeedsVO2maxAtBothTimes() {
        var inputs = normal()
        inputs.tests = []
        inputs.performanceInputs = vo2(current: 50, before: nil)
        #expect(report(inputs).all.isEmpty)
        #expect(report(inputs).notEnoughData == report(inputs).missing("Ausdauer:"))

        // Nur 2 Schätzungen in 30 Tagen reichen nicht (Median aus mind. 3).
        inputs.performanceInputs = PerformanceInputs(vo2max: [TimedValue(date: day(1), value: 55), TimedValue(date: day(5), value: 55)]
                                                     + vo2(current: nil, before: 45).vo2max)
        #expect(report(inputs).all.isEmpty)
        #expect(report(inputs).missing("Ausdauer:").count == 1)
    }

    /// Ein aktueller Test mit Veränderung reicht für Ausdauer – dann fehlt nichts.
    @Test func enduranceTestWithoutVO2maxIsEnough() {
        var inputs = normal()
        inputs.performanceInputs = PerformanceInputs()
        inputs.tests = [performanceTest(.yoyoIR1, 30, 1000), performanceTest(.yoyoIR1, 5, 1200)]
        #expect(report(inputs).kinds == [.testResult])
        #expect(report(inputs).missing("Ausdauer:").isEmpty)
    }

    @Test func performanceNeedsIndex() {
        var inputs = normal()
        inputs.performance = nil
        #expect(report(inputs).all.isEmpty)
        #expect(report(inputs).notEnoughData == report(inputs).missing("Performance Index:"))

        let empty = PerformanceSnapshot(date: now, factors: [], missing: [:], coverage: 0, score: nil, confidence: .provisional)
        inputs.performance = PerformanceReport(current: empty, history: Array(repeating: empty, count: 53), stats: [:])
        #expect(report(inputs).missing("Performance Index:").count == 1)
    }
}

// MARK: - 4. GPS-Qualität

struct InsightGPSQualityTests {
    /// Nur ungenaue Einheiten (> 15 m oder unbekannt) → gar kein Speed-Insight, auch nicht aus dem Verlauf.
    @Test func inaccurateSessionsGiveNoSpeedInsight() {
        var inputs = normal()
        inputs.speeds = usualSpeeds(accuracy: 20) + [speed(1, 9.5, accuracy: nil)]
        inputs.performance = performance(speedNow: 9.0)
        let result = report(inputs)
        #expect(result.all.isEmpty)
        #expect(result.missing("Schnelligkeit:").count == 1)
    }

    @Test(arguments: [25.0, nil])
    func inaccurateLatestIsNoRecord(accuracy: Double?) {
        var inputs = normal()
        inputs.speeds = usualSpeeds() + [speed(1, 9.5, accuracy: accuracy)]
        #expect(report(inputs).all.isEmpty)
    }

    /// Eine ungenaue, „schnellere“ frühere Einheit setzt keinen Bestwert, der echte Rekorde verhindert.
    @Test func inaccurateEarlierSessionIsNoBest() throws {
        var inputs = normal()
        inputs.speeds = usualSpeeds() + [speed(15, 10, accuracy: 30), speed(1, 9.0)]
        let record = try #require(report(inputs).insight(.speedRecord))
        #expect(record.comparison.contains("aus 5 Einheiten"))
    }

    /// Grenze 15 m: genau 15 m zählt, 15,1 m nicht.
    @Test func accuracyLimitIsInclusive() {
        var inputs = normal()
        inputs.speeds = usualSpeeds(accuracy: 15) + [speed(1, 9.0, accuracy: 15)]
        #expect(report(inputs).kinds == [.speedRecord])
        inputs.speeds = usualSpeeds(accuracy: 15) + [speed(1, 9.0, accuracy: 15.1)]
        #expect(report(inputs).all.isEmpty)
    }

    @Test func inaccurateSessionsDoNotCountTowardsMinimum() {
        var inputs = normal()
        inputs.speeds = [speed(30, 8.0), speed(20, 8.1), speed(10, 8.0, accuracy: 40), speed(5, 8.0, accuracy: nil), speed(1, 9.0)]
        #expect(report(inputs).all.isEmpty)
        #expect(report(inputs).missing("Schnelligkeit:").count == 1)
    }

    @Test func speedsInTheFutureAreIgnored() {
        var inputs = normal()
        inputs.speeds = usualSpeeds() + [InsightInputs.SpeedPoint(sessionID: UUID(), date: now.addingTimeInterval(3600), speed: 9.5, accuracy: 5)]
        #expect(report(inputs).all.isEmpty)
    }
}

// MARK: - 5. Fehlende HRV-/Schlafdaten

struct InsightMissingRecoveryDataTests {
    @Test func missingSleepAndHRVLeaveRestingHRUnaffected() throws {
        var inputs = normal()
        inputs.recovery = health(sleep: nil, restingHR: 58, hrv: nil)
        let result = report(inputs)
        #expect(result.kinds == [.restingHRHigh])
        #expect(result.missing("Schlaf: keine Messung").count == 1)
        #expect(result.missing("HRV:").count == 1)
        #expect(try #require(result.insight(.restingHRHigh)).quality == .solid) // nichts Widersprüchliches da
    }

    @Test func missingHRVLeavesSleepAndRestingHR() {
        var inputs = normal()
        inputs.recovery = health(sleep: 5, restingHR: 58, hrv: nil)
        let result = report(inputs)
        #expect(Set(result.kinds) == [.sleepLow, .restingHRHigh])
        #expect(result.all.allSatisfy { $0.quality == .solid }) // beide auffällig → kein Widerspruch
        #expect(result.notEnoughData == result.missing("HRV:"))
    }

    @Test func missingSleepLeavesHRV() {
        var inputs = normal()
        inputs.recovery = health(sleep: nil, hrv: 40)
        let result = report(inputs)
        #expect(result.kinds == [.hrvLow])
        #expect(result.notEnoughData == result.missing("Schlaf:"))
    }

    /// Schlafhistorie da, aber weder heute noch gestern eine Nacht → keine Behauptung über „letzte Nacht“.
    @Test func noRecentNightGivesNoSleepInsight() {
        var inputs = normal()
        inputs.recovery.sleepHours = series(2...28, 8)
        let result = report(inputs)
        #expect(result.all.isEmpty)
        #expect(result.missing("Schlaf: keine Messung").count == 1)
    }

    /// Nacht auf gestern zählt noch (Alter 1) – Datum = gestern.
    @Test func lastNightYesterdayStillCounts() throws {
        var inputs = normal()
        inputs.recovery.sleepHours = series(2...29, 8) + series([1], 5)
        let sleep = try #require(report(inputs).insight(.sleepLow))
        #expect(sleep.observation.hasPrefix("Vorletzte Nacht"))
        #expect(berlin.isDate(sleep.date, inSameDayAs: day(1)))
    }
}

// MARK: - 6. Mehrere Insights

struct InsightLimitTests {
    /// Alles zugleich auffällig: höchstens 1 Haupt + 2 weitere sichtbar, `all` enthält alle – nach Priorität.
    @Test func atMostOneMainAndTwoSecondary() throws {
        var inputs = normal()
        inputs.recovery = health(sleep: 5, restingHR: 58, hrv: 40)
        inputs.sessions = week(today: 300)
        inputs.speeds = usualSpeeds() + [speed(1, 9.0)]
        inputs.tests = [performanceTest(.sprint30, 20, 4.5), performanceTest(.sprint30, 2, 4.25)]
        inputs.performanceInputs = vo2(current: 50, before: 45)
        inputs.performance = performance(current: factors(aerobic: 70, speed: 80))
        let result = report(inputs)

        #expect(Set(result.kinds) == [.sleepLow, .restingHRHigh, .hrvLow, .loadLow, .speedRecord, .testResult, .enduranceTrend, .performanceChange])
        #expect(result.all.count == 8 && Set(result.all.map(\.id)).count == 8)
        #expect(result.shown.count == 3 && result.secondary.count == 2)
        #expect(result.shown == Array(result.all.prefix(3)))
        #expect(result.main == result.all.first && result.secondary == Array(result.all[1...2]))
        let priorities = result.all.map { InsightEngine.priority($0, now: now, calendar: berlin) }
        #expect(priorities == priorities.sorted(by: >))
        // Schlaf: solide, Stärke 1,875 (nicht isoliert – andere Erholungswerte ebenfalls auffällig), heute, Erholung → vorn.
        #expect(result.main?.kind == .sleepLow)
    }

    @Test func twoInsightsShowNoEmptySlots() {
        var inputs = normal()
        inputs.recovery = health(sleep: 5, restingHR: 58)
        let result = report(inputs)
        #expect(result.shown.count == 2 && result.secondary.count == 1)
    }
}

// MARK: - 7. Priorisierung

struct InsightPriorityTests {
    private func priority(_ insight: Insight) -> Double {
        InsightEngine.priority(insight, now: now, calendar: berlin)
    }

    @Test func qualityFactor() {
        #expect(priority(insight(.sleepLow, quality: .solid)) == 1.0)
        #expect(abs(priority(insight(.sleepLow, quality: .limited)) - 0.6) < 1e-12)
    }

    /// „Qualität vor Stärke“: Eine eingeschränkte Abweichung muss deutlich stärker sein, um eine solide zu überholen.
    @Test func qualityBeforeStrength() {
        let solid = insight(.restingHRHigh, quality: .solid, strength: 1)
        let limited = insight(.hrvLow, quality: .limited, strength: 1.6)
        #expect(InsightEngine.prioritized([limited, solid], now: now, calendar: berlin).map(\.kind) == [.restingHRHigh, .hrvLow])
    }

    @Test func strengthIsCappedAndNeverNegative() {
        #expect(priority(insight(.sleepLow, strength: 2)) > priority(insight(.sleepLow, strength: 1.5)))
        #expect(priority(insight(.sleepLow, strength: 10)) == priority(insight(.sleepLow, strength: 3)))
        #expect(priority(insight(.sleepLow, strength: -2)) == 0)
    }

    @Test func recencyFactor() {
        let expected: [(Int, Double)] = [(0, 1), (1, 0.85), (2, 0.6), (7, 0.6), (8, 0.4), (60, 0.4)]
        for (daysAgo, factor) in expected {
            #expect(abs(priority(insight(.sleepLow, date: day(daysAgo, 18))) - factor) < 1e-12, "Tag \(daysAgo)")
        }
        #expect(priority(insight(.sleepLow, date: day(0, 23))) == 1) // später heute zählt als heute
    }

    @Test func relevanceFactor() {
        let expected: [(Insight.Domain, Double)] = [(.recovery, 1), (.load, 1), (.performance, 0.8), (.speed, 0.7), (.endurance, 0.6)]
        for (domain, factor) in expected {
            #expect(abs(priority(insight(.testResult, domain: domain)) - factor) < 1e-12, "\(domain)")
        }
    }

    @Test func recentBeforeOldAndRelevantBeforeLessRelevant() {
        let old = insight(.speedRecord, domain: .speed, date: day(3))
        let fresh = insight(.speedAbove, domain: .speed, date: now)
        let endurance = insight(.enduranceTrend, domain: .endurance)
        let recovery = insight(.hrvLow, domain: .recovery)
        #expect(InsightEngine.prioritized([old, endurance, fresh, recovery], now: now, calendar: berlin).map(\.kind)
                == [.hrvLow, .speedAbove, .enduranceTrend, .speedRecord]) // 1 · 0,7 · 0,6 · 0,42
    }

    /// Gleichstand → feste Reihenfolge der Arten, unabhängig von der Eingabereihenfolge.
    @Test func tiesAreStable() {
        let tied = [insight(.loadLow), insight(.hrvLow), insight(.sleepLow), insight(.speedBelow, domain: .recovery)]
        let expected: [Insight.Kind] = [.sleepLow, .hrvLow, .loadLow, .speedBelow]
        #expect(InsightEngine.prioritized(tied, now: now, calendar: berlin).map(\.kind) == expected)
        #expect(InsightEngine.prioritized(tied.reversed(), now: now, calendar: berlin).map(\.kind) == expected)
        #expect(InsightEngine.prioritized([tied[2], tied[0], tied[3], tied[1]], now: now, calendar: berlin).map(\.kind) == expected)
    }

    @Test func emptyStaysEmpty() {
        #expect(InsightEngine.prioritized([], now: now, calendar: berlin).isEmpty)
    }
}

// MARK: - 8. Persönliche Baseline

struct InsightPersonalBaselineTests {
    /// 6 h Schlaf: bei Schnitt 6,2 h unauffällig, bei Schnitt 8 h ein Insight.
    @Test func sameSleepDifferentUsual() {
        var inputs = normal()
        inputs.recovery = health(sleep: 6, usualSleep: 6.2)
        #expect(report(inputs).all.isEmpty)
        inputs.recovery = health(sleep: 6, usualSleep: 8)
        #expect(report(inputs).kinds == [.sleepLow])
    }

    /// Die Bereitschaft misst Schlaf mindestens gegen 7 h – der Insight aber nur gegen den EIGENEN Schnitt:
    /// 5 h bei Schnitt 6 h sind „kurz“ (5/7), aber nicht unter 80 % des eigenen Üblichen (4,8 h).
    @Test func sleepInsightUsesOwnAverageNotTarget() {
        var inputs = normal()
        inputs.recovery = health(sleep: 5, usualSleep: 6)
        #expect(report(inputs).all.isEmpty)
        inputs.recovery = health(sleep: 4.7, usualSleep: 6)
        #expect(report(inputs).kinds == [.sleepLow])
    }

    @Test func sameRestingHRDifferentUsual() {
        var inputs = normal()
        inputs.recovery = health(restingHR: 58, usualRestingHR: 55)
        #expect(report(inputs).all.isEmpty)
        inputs.recovery = health(restingHR: 58, usualRestingHR: 50)
        #expect(report(inputs).kinds == [.restingHRHigh])
    }

    @Test func sameHRVDifferentUsual() {
        var inputs = normal()
        inputs.recovery = health(hrv: 40, usualHRV: 45)
        #expect(report(inputs).all.isEmpty)
        inputs.recovery = health(hrv: 40, usualHRV: 60)
        #expect(report(inputs).kinds == [.hrvLow])
    }

    @Test func sameSpeedDifferentUsual() {
        var inputs = normal()
        inputs.performance = performance(speedNow: 8.6, speedUsual: 8.4)
        #expect(report(inputs).all.isEmpty)
        inputs.performance = performance(speedNow: 8.6, speedUsual: 8.0)
        #expect(report(inputs).kinds == [.speedAbove])
    }

    /// Gleiche Wochenbelastung (1011) – je nach eigenem Wochenschnitt normal oder hoch.
    @Test func sameLoadDifferentUsual() {
        var inputs = normal()
        inputs.sessions = week(today: 1011) // gegen Wochen à 700 → 130 %
        #expect(report(inputs).all.isEmpty)
        inputs.sessions = loads([0: 1011, 1: 0, 2: 0, 3: 0, 4: 0, 5: 0, 6: 0, 7: 50, 8: 50, 9: 50, 10: 50, 11: 50, 12: 50, 13: 50])
        #expect(report(inputs).kinds == [.loadHigh])
    }
}

// MARK: - 9. Grenzwerte

struct InsightBoundaryTests {
    /// Schlaf: genau 80 % des Schnitts ist noch unauffällig, knapp darunter ein Insight.
    @Test func sleepEightyPercent() {
        var inputs = normal()
        inputs.recovery = health(sleep: 6.4)
        #expect(report(inputs).all.isEmpty)
        inputs.recovery = health(sleep: 6.35)
        #expect(report(inputs).kinds == [.sleepLow])
    }

    /// Ruhepuls: genau +5 bpm ist „leicht erhöht“, darüber ein Insight. Niedriger Ruhepuls ist nie ein Insight.
    @Test func restingHRPlusFive() {
        var inputs = normal()
        inputs.recovery = health(restingHR: 55)
        #expect(report(inputs).all.isEmpty)
        inputs.recovery = health(restingHR: 55.1)
        #expect(report(inputs).kinds == [.restingHRHigh])
        inputs.recovery = health(restingHR: 40)
        #expect(report(inputs).all.isEmpty)
    }

    @Test func hrvEightyPercent() {
        var inputs = normal()
        inputs.recovery = health(hrv: 48)
        #expect(report(inputs).all.isEmpty)
        inputs.recovery = health(hrv: 47.9)
        #expect(report(inputs).kinds == [.hrvLow])
        inputs.recovery = health(hrv: 90) // höher als üblich: kein Hinweis
        #expect(report(inputs).all.isEmpty)
    }

    /// Belastung in ganzen Prozent: 130 % normal, 131 % hoch; 80 % normal, 79 % Erholung.
    @Test func loadPercentLimits() {
        var inputs = normal()
        inputs.sessions = week(today: 1011)
        #expect(report(inputs).all.isEmpty)
        inputs.sessions = week(today: 1020)
        #expect(report(inputs).kinds == [.loadHigh])
        inputs.sessions = week(today: 525)
        #expect(report(inputs).all.isEmpty)
        inputs.sessions = week(today: 519)
        #expect(report(inputs).kinds == [.loadLow])
    }

    /// Sprint ±5 % des eigenen Medians gelten als gleich.
    @Test func speedFivePercent() {
        var inputs = normal()
        for (current, expected) in [(10.5, [Insight.Kind]()), (10.51, [.speedAbove]), (9.5, []), (9.49, [.speedBelow])] {
            inputs.performance = performance(speedNow: current, speedUsual: 10)
            #expect(report(inputs).kinds == expected, "\(current) m/s")
        }
    }

    /// VO₂max-Toleranz ±3,0.
    @Test func vo2maxThreeTolerance() {
        var inputs = normal()
        for (current, expected) in [(48.0, [Insight.Kind]()), (48.1, [.enduranceTrend]), (42.0, []), (41.9, [.enduranceTrend])] {
            inputs.performanceInputs = vo2(current: current, before: 45)
            #expect(report(inputs).kinds == expected, "\(current)")
        }
    }

    /// Index ±10 Punkte (≥ 10 zählt).
    @Test func performanceIndexTenPoints() {
        var inputs = normal()
        // Index = 0,5 · Ausdauer + 12,5 + 12,5 → Ausdauer 70 = 60, 69,8 = 59,9, 30 = 40, 30,2 = 40,1.
        for (aerobic, expected) in [(70.0, [Insight.Kind.performanceChange]), (69.8, []), (30.0, [.performanceChange]), (30.2, [])] {
            inputs.performance = performance(current: factors(aerobic: aerobic))
            #expect(report(inputs).kinds == expected, "Ausdauer-Perzentil \(aerobic)")
        }
    }

    /// Serie: 3 Tage in Folge über dem Median eines Trainingstags – 2 reichen nicht; muss bis heute oder gestern reichen.
    @Test func streakThreeDays() {
        var inputs = normal()
        inputs.sessions = loads([0: 150, 1: 150])
        #expect(report(inputs).all.isEmpty)
        inputs.sessions = loads([0: 150, 1: 150, 2: 150])
        #expect(report(inputs).kinds == [.loadStreak])
        inputs.sessions = loads([0: 0, 1: 150, 2: 150, 3: 150]) // bis gestern
        #expect(report(inputs).kinds == [.loadStreak])
        inputs.sessions = loads([0: 0, 1: 0, 2: 150, 3: 150, 4: 150]) // endete vorgestern
        #expect(report(inputs).all.isEmpty)
        inputs.sessions = loads([0: 150, 1: 100, 2: 150, 3: 150]) // unterbrochen durch einen üblichen Tag
        #expect(report(inputs).all.isEmpty)
    }

    /// Serie erst mit mindestens 8 Trainingstagen in der Basis (eigener Median).
    @Test func streakNeedsEightTrainingDays() {
        var inputs = normal()
        // Basis (Tage 3–27): nur 7 Trainingstage.
        let sparse = Dictionary(uniqueKeysWithValues: (3...34).map { ($0, [7, 10, 13, 16, 19, 22, 25, 28, 31, 34].contains($0) ? 100.0 : 0) })
        inputs.sessions = loads(sparse.merging([0: 150, 1: 150, 2: 150]) { $1 })
        #expect(report(inputs).insight(.loadStreak) == nil)
        let enough = sparse.merging([4: 100, 0: 150, 1: 150, 2: 150]) { $1 }
        inputs.sessions = loads(enough)
        #expect(report(inputs).insight(.loadStreak) != nil)
    }

    /// Testschwellen: Yo-Yo IR1 genau 10 % gleich, darüber verbessert; Submax genau 3 % gleich, darüber „höher“.
    @Test func testThresholds() {
        var inputs = normal()
        inputs.tests = [performanceTest(.yoyoIR1, 30, 1000), performanceTest(.yoyoIR1, 5, 1100)]
        #expect(report(inputs).all.isEmpty)
        inputs.tests = [performanceTest(.yoyoIR1, 30, 1000), performanceTest(.yoyoIR1, 5, 1101)]
        #expect(report(inputs).kinds == [.testResult])
        inputs.tests = [performanceTest(.submaxRun, 30, 150), performanceTest(.submaxRun, 5, 154.5)]
        #expect(report(inputs).all.isEmpty)
        inputs.tests = [performanceTest(.submaxRun, 30, 150), performanceTest(.submaxRun, 5, 154.6)]
        #expect(report(inputs).kinds == [.testResult])
        inputs.tests = [performanceTest(.sprint30, 30, 4.5), performanceTest(.sprint30, 5, 4.4375)] // −0,0625 s < 0,08 s
        #expect(report(inputs).all.isEmpty)
    }

    /// Aktualität: Test bis 14 Tage, Bestwert bis 7 Tage.
    @Test func recencyLimits() {
        var inputs = normal()
        inputs.tests = [performanceTest(.sprint30, 40, 4.5), performanceTest(.sprint30, 14, 4.25)]
        #expect(report(inputs).kinds == [.testResult])
        inputs.tests = [performanceTest(.sprint30, 40, 4.5), performanceTest(.sprint30, 15, 4.25)]
        #expect(report(inputs).all.isEmpty)

        inputs = normal()
        inputs.speeds = [speed(40, 8.0), speed(30, 8.2), speed(20, 7.9), speed(7, 9.0)]
        #expect(report(inputs).kinds == [.speedRecord])
        inputs.speeds = [speed(40, 8.0), speed(30, 8.2), speed(20, 7.9), speed(8, 9.0)]
        #expect(report(inputs).all.isEmpty)
    }

    /// Gleich schnell oder nur innerhalb der GPS-Schwankung (±5 %) über dem bisherigen Bestwert ist kein neuer Bestwert.
    @Test func recordNeedsMoreThanFivePercent() {
        var inputs = normal()
        inputs.speeds = usualSpeeds() + [speed(1, 8.2)]
        #expect(report(inputs).all.isEmpty)
        inputs.speeds = usualSpeeds() + [speed(1, 8.6)] // +4,9 %
        #expect(report(inputs).all.isEmpty)
        let earlier = [speed(40, 9.0), speed(30, 9.5), speed(20, 10.0)]
        inputs.speeds = earlier + [speed(1, 10.5)] // genau +5 %
        #expect(report(inputs).all.isEmpty)
        inputs.speeds = earlier + [speed(1, 10.51)]
        #expect(report(inputs).kinds == [.speedRecord])
    }

    /// Schlaf unter 60 % des eigenen Schnitts: eher Messfehler (Uhr abgelegt) → „Daten unsicher“; Stärke höchstens 2.
    @Test func implausiblyShortSleepIsUncertain() throws {
        var inputs = normal()
        inputs.recovery = health(sleep: 4.8) // genau 60 %
        let plausible = try #require(report(inputs).insight(.sleepLow))
        #expect(plausible.quality == .solid)
        inputs.recovery = health(sleep: 4.7)
        let short = try #require(report(inputs).insight(.sleepLow))
        #expect(short.quality == .limited)
        #expect(short.limitations.first?.hasPrefix("Sehr kurzer Wert") == true)
        inputs.recovery = health(sleep: 2, restingHR: 58) // nicht isoliert
        #expect(try #require(report(inputs).insight(.sleepLow)).strength == 2)
    }
}

// MARK: - 10. Widersprüchliche Daten

struct InsightContradictionTests {
    /// HRV niedrig, Schlaf und Ruhepuls gut → „Daten unsicher“ (HRV nie solide) und als Ausreißer schwächer (× 0,7).
    @Test func lowHRVWithGoodSleepAndRestingHRIsLimited() throws {
        let hrv = try #require(report(scenario(.hrvLow)).insight(.hrvLow))
        #expect(hrv.quality == .limited)
        #expect(abs(hrv.strength - (1 - 40.0 / 60) / 0.2 * 0.7) < 1e-9)
    }

    /// Ein einzelner Ausreißer bei sonst guten Erholungswerten zählt schwächer (× 0,7) – die Datenqualität bleibt.
    /// Passen andere Werte dazu (auch nur „leicht“ auffällig), volle Stärke.
    @Test func singleOutlierIsWeaker() throws {
        let isolated = try #require(report(scenario(.sleepLow)).insight(.sleepLow))
        var inputs = normal()
        inputs.recovery = health(sleep: 5, restingHR: 54) // Ruhepuls „leicht erhöht“ – nicht gut
        let supported = try #require(report(inputs).insight(.sleepLow))
        #expect(isolated.quality == supported.quality)
        #expect(abs(isolated.strength - supported.strength * 0.7) < 1e-9)

        inputs.recovery = health(sleep: nil, restingHR: 58, hrv: nil) // keine anderen Werte: kein Widerspruch
        #expect(try #require(report(inputs).insight(.restingHRHigh)).strength == 1.6)
    }

    /// Hohe Belastung + schwächere Erholung → genau EIN kombinierter Hinweis, keine Einzel-Hinweise daneben.
    @Test func highLoadWithWeakRecoveryIsOneInsight() throws {
        var inputs = normal()
        inputs.sessions = week(today: 1400)
        inputs.recovery = health(sleep: 5, restingHR: 58, hrv: 40)
        let result = report(inputs)
        #expect(result.kinds == [.loadWithWeakRecovery])
        let combined = try #require(result.main)
        #expect(combined.observation.hasPrefix("Belastung der letzten 7 Tage: 160 %"))
        // Kurzformen der enthaltenen Erholungs-Hinweise, in fester Reihenfolge, mit „ · “ verbunden.
        inputs.sessions = loads()
        let parts = try ["Belastung 160 %"] + [Insight.Kind.sleepLow, .restingHRHigh, .hrvLow].map { try #require(report(inputs).insight($0)).short }
        #expect(combined.short == parts.joined(separator: " · "))
        #expect(combined.deviation == combined.short)
        #expect(combined.quality == .solid)
    }

    /// Ruhepuls und HRV stützen sich beide auf Buchheit 2014 (und Pietilä) – im kombinierten Hinweis steht jede Quelle nur einmal.
    @Test func combinedListsEachReferenceOnce() throws {
        var inputs = normal()
        inputs.sessions = week(today: 1400)
        inputs.recovery = health(sleep: 5, restingHR: 58, hrv: 40)
        let combined = try #require(report(inputs).main)
        let citations = combined.references.map(\.citation)
        #expect(citations.count == Set(citations).count, "\(citations)")
    }

    /// Serie + hoher Status + schwache Erholung → auch die Serie geht im kombinierten Hinweis auf.
    @Test func streakIsAlsoAbsorbed() {
        var inputs = normal()
        inputs.sessions = loads([0: 400, 1: 400, 2: 400, 3: 0, 4: 0, 5: 0, 6: 0]) // 145 %, Serie 3 Tage
        #expect(report(inputs).kinds == [.loadStreak]) // ohne Erholungs-Insight: nur die Serie, nicht zusätzlich „hoch“
        inputs.recovery = health(sleep: 5)
        #expect(report(inputs).kinds == [.loadWithWeakRecovery])
    }

    /// Nur die (immer eingeschränkte) HRV auffällig → kombinierter Hinweis eingeschränkt, Datum heute.
    @Test func combinedWithOnlyHRVIsLimited() throws {
        var inputs = normal()
        inputs.sessions = week(today: 1400)
        inputs.recovery = health(hrv: 40)
        let combined = try #require(report(inputs).insight(.loadWithWeakRecovery))
        #expect(combined.quality == .limited)
        #expect(report(inputs).all.count == 1)
    }

    /// Hohe Belastung ohne schwache Erholung → kein kombinierter Hinweis.
    @Test func highLoadWithGoodRecoveryIsNotCombined() {
        #expect(report(scenario(.loadHigh)).kinds == [.loadHigh])
    }

    /// Kombiniert nur beim Wochenstatus „hoch“: Serie bei normalem Wochenstatus + kurze Nacht bleiben zwei Hinweise (E44-Doku).
    @Test func streakWithNormalWeekIsNotCombined() {
        var inputs = scenario(.loadStreak)
        inputs.recovery = health(sleep: 5)
        #expect(Set(report(inputs).kinds) == [.loadStreak, .sleepLow])
    }
}

// MARK: - 11. Nur heutige Werte

struct InsightNoHistoryTests {
    /// Nur Werte von heute, keine Historie → nichts behaupten, je Bereich „noch nicht genug“.
    @Test func onlyTodayClaimsNothing() {
        var inputs = InsightInputs(now: now)
        inputs.recovery = RecoveryData(sleepHours: series([0], 4), restingHR: series([0], 75), hrv: series(0...2, 25))
        inputs.sessions = loads([0: 1400], days: 0...0)
        inputs.speeds = [speed(0, 9.5)]
        inputs.performanceInputs = PerformanceInputs(vo2max: [8, 9, 10].map { TimedValue(date: day(0, $0), value: 55) })
        inputs.tests = [performanceTest(.sprint30, 0, 4.2)]
        let result = report(inputs)
        #expect(result.all.isEmpty)
        for area in ["Schlaf:", "Ruhepuls:", "HRV:", "Belastung:", "Schnelligkeit:", "Ausdauer:", "Performance Index:"] {
            #expect(result.missing(area).count == 1, "\(area)")
        }
        #expect(result.notEnoughData.count == 7)
    }

    @Test func emptyInputsClaimNothing() {
        let result = report(InsightInputs(now: now))
        #expect(result.all.isEmpty)
        #expect(result.notEnoughData.count == 7)
    }
}

// MARK: - „Noch im Aufbau“

struct InsightBuildingUpTests {
    /// Neue Nutzer: weder Erholung (Schlaf, Ruhepuls, HRV) noch Belastung haben eine persönliche Basis → „im Aufbau“.
    @Test func newUserIsBuildingUp() {
        #expect(report(InsightInputs(now: now)).buildingUp)
        var inputs = InsightInputs(now: now)
        inputs.recovery = RecoveryData(sleepHours: series([0], 7), restingHR: series([0], 55), hrv: series(0...2, 50))
        inputs.sessions = loads(days: 0...5)
        #expect(report(inputs).buildingUp)
    }

    /// Eine persönliche Basis in EINEM Bereich reicht – dann ist „nichts Auffälliges“ eine echte Aussage.
    @Test func oneBaselineIsEnough() {
        #expect(!report(InsightInputs(sessions: loads(), now: now)).buildingUp) // nur Belastung
        #expect(!report(InsightInputs(recovery: health(), now: now)).buildingUp) // nur Erholung
        #expect(!report(InsightInputs(recovery: RecoveryData(sleepHours: series(0...10, 8)), now: now)).buildingUp) // nur Schlaf
    }

    /// Lange Pause ohne Erholungsdaten: kein Prozentvergleich der Belastung → weiter „im Aufbau“.
    @Test func longBreakWithoutRecoveryIsBuildingUp() {
        #expect(report(InsightInputs(sessions: loads(days: 29...90), now: now)).buildingUp)
    }
}

// MARK: - 12. Empfehlungen und Sprache

struct InsightLanguageTests {
    /// Ohne sinnvolle Ableitung kein Vorschlag (Verlauf, Index, „über deinem Verlauf“, Test besser) – sonst immer einer.
    @Test(arguments: Insight.Kind.allCases)
    func suggestionOnlyWhereIntended(kind: Insight.Kind) throws {
        let found = try #require(report(scenario(kind)).insight(kind))
        let withoutSuggestion: Set<Insight.Kind> = [.speedAbove, .enduranceTrend, .performanceChange, .testResult]
        if withoutSuggestion.contains(kind) {
            #expect(found.suggestion == nil)
        } else {
            #expect(found.suggestion?.isEmpty == false)
        }
    }

    /// Keine Diagnosen, keine Alarm- oder Prognosebegriffe; „krank“ nur als Verweis auf ärztlichen Rat oder als „Keine …prognose“.
    private func expectCautiousLanguage(_ insight: Insight) {
        let forbidden = ["infekt", "übertrain", "verletzungsrisiko", "risiko", "unfit", "diagnose", "erkrank", "gefahr", "alarm",
                         "warnung", "leistungsfähig", "du bist", "sofort", "musst"]
        for text in insight.texts {
            let lower = text.lowercased()
            for word in forbidden {
                #expect(!lower.contains(word), "„\(word)“ in \(insight.kind): \(text)")
            }
            if lower.contains("krank") {
                #expect(lower.contains("ärztlich") || lower.hasPrefix("keine"), "„krank“ ohne ärztlichen Rat in \(insight.kind): \(text)")
            }
        }
    }

    @Test(arguments: Insight.Kind.allCases)
    func noDiagnosisOrAlarmWords(kind: Insight.Kind) throws {
        var inputs = scenario(kind)
        if kind == .loadWithWeakRecovery { inputs.recovery = health(sleep: 5, restingHR: 58, hrv: 40) }
        expectCautiousLanguage(try #require(report(inputs).insight(kind)))
    }

    /// Dieselbe Prüfung für die Textvarianten (gesunken, „Daten unsicher“, nach Pause, Submax höher …).
    @Test func noDiagnosisOrAlarmWordsInVariants() {
        var variants: [InsightInputs] = []
        var inputs = normal()
        inputs.performanceInputs = vo2(current: 40, before: 45)
        inputs.performance = performance(before: factors(aerobic: 90), current: factors())
        inputs.recovery = health(sleep: 3, restingHR: 70, hrv: 20)
        inputs.tests = [performanceTest(.submaxRun, 20, 150), performanceTest(.submaxRun, 2, 170)]
        variants.append(inputs)
        inputs = normal()
        inputs.sessions = loads(Dictionary(uniqueKeysWithValues: (1...13).map { ($0, 0.0) }).merging([0: 1400]) { $1 })
        inputs.performance = performance(current: factors(aerobic: 10, speed: 10), speedNow: 6)
        inputs.tests = [performanceTest(.yoyoIR2, 20, 1000), performanceTest(.yoyoIR2, 2, 700)]
        variants.append(inputs)
        inputs = normal()
        inputs.sessions = week(today: 20)
        variants.append(inputs)
        let insights = variants.flatMap { report($0).all }
        #expect(insights.count >= 9)
        insights.forEach(expectCautiousLanguage)
    }

    @Test func submaxHigherHasNoAlarmWords() throws {
        var inputs = normal()
        inputs.tests = [performanceTest(.submaxRun, 20, 150), performanceTest(.submaxRun, 2, 170)]
        let found = try #require(report(inputs).insight(.testResult))
        for text in found.texts {
            #expect(!text.lowercased().contains("krank") && !text.lowercased().contains("verschlechtert"), "\(text)")
        }
    }

    /// Datenqualität nie als Prozentzahl.
    @Test func qualityIsWordsNotPercent() {
        #expect(!Insight.Quality.solid.title.contains("%") && !Insight.Quality.limited.title.contains("%"))
    }
}
