import Foundation
import Testing
@testable import PlayerPulse

// Athleten-Basislinie (Phase 5): „Was ist für diesen Spieler normal?“ aus der Health-Historie.
// Fester Zeitpunkt: Mittwoch 28.10.2026 12:00 MEZ, Kalender Europe/Berlin. „Tag d“ = d Tage vor heute.
// Mindestwerte und Toleranzen aus den Konstanten der Typen – die Tests prüfen Regeln, nicht Zahlen.

private let berlin: Calendar = {
    var calendar = Calendar(identifier: .iso8601)
    calendar.timeZone = TimeZone(identifier: "Europe/Berlin")!
    return calendar
}()

private let now = berlin.date(from: DateComponents(year: 2026, month: 10, day: 28, hour: 12))!

private func day(_ daysAgo: Int, _ hour: Int = 0) -> Date {
    berlin.date(bySettingHour: hour, minute: 0, second: 0, of: berlin.date(byAdding: .day, value: -daysAgo, to: now)!)!
}

private func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 0) -> Date {
    berlin.date(from: DateComponents(year: year, month: month, day: day, hour: hour))!
}

private func workout(at start: Date, minutes: Double = 60, sport: HistoricalWorkout.Sport = .football) -> HistoricalWorkout {
    HistoricalWorkout(start: start, duration: minutes * 60, sport: sport, activityName: sport.title, source: .appleWatch)!
}

private func workout(_ daysAgo: Int, minutes: Double = 60, sport: HistoricalWorkout.Sport = .football) -> HistoricalWorkout {
    workout(at: day(daysAgo, 18), minutes: minutes, sport: sport)
}

private func series(_ daysAgo: some Sequence<Int>, _ value: Double) -> [DayValue] {
    daysAgo.map { DayValue(date: day($0), value: value) }
}

private func history(workouts: [HistoricalWorkout] = [], sleep: [DayValue] = [], restingHR: [DayValue] = [],
                     vo2max: [DayValue] = []) -> HealthHistory {
    HealthHistory(workouts: workouts, sleepHours: sleep, restingHR: restingHR, vo2max: vo2max)
}

private func baseline(_ history: HealthHistory, _ window: BaselineWindow = .all) -> AthleteBaseline {
    AthleteBaseline(history: history, window: window, now: now, calendar: berlin)
}

// MARK: - Neue Nutzer, kurze Historie

struct BaselineCoverageTests {
    /// Keine Daten: nichts behaupten – keine Raten, keine Bereiche, kein Vergleich.
    @Test func emptyHistoryHasNoBaseline() {
        for window in BaselineWindow.allCases {
            let b = baseline(HealthHistory(), window)
            #expect(b.window == window)
            #expect(b.coveredDays == 0 && b.trainingDays == 0 && b.sessions == 0 && b.sessionsBySport.isEmpty && b.months.isEmpty)
            #expect(b.sessionsPerWeek == nil && b.minutesPerWeek == nil && b.averageSessionMinutes == nil)
            #expect(b.sleep == nil && b.restingHR == nil && b.hrv == nil && b.exerciseMinutes == nil)
            #expect(b.vo2maxLatest == nil && b.vo2maxChange == nil)
        }
    }

    /// Neuer Nutzer, ein Workout heute: gezählt und beschrieben, aber keine Wochenrate aus einem Tag.
    @Test func singleWorkoutGivesCountsButNoRates() {
        let b = baseline(history(workouts: [workout(0, minutes: 75)]))
        #expect(b.coveredDays == 1 && b.trainingDays == 1)
        #expect(b.sessions == 1)
        #expect(b.averageSessionMinutes == 75)
        #expect(b.sessionsPerWeek == nil && b.minutesPerWeek == nil)
        #expect(b.months == [AthleteBaseline.Month(month: date(2026, 10, 1), sessions: 1, minutes: 75)])
    }

    /// Raten erst ab `minimumTrainingDays` Trainingstagen (erstes Workout bis heute, heute zählt mit).
    @Test func ratesNeedMinimumTrainingDays() {
        let minimum = AthleteBaseline.minimumTrainingDays
        let short = baseline(history(workouts: [workout(minimum - 2), workout(0)]))
        #expect(short.trainingDays == minimum - 1)
        #expect(short.sessionsPerWeek == nil && short.minutesPerWeek == nil)
        let enough = baseline(history(workouts: [workout(minimum - 1), workout(0)]))
        #expect(enough.trainingDays == minimum)
        #expect(enough.sessionsPerWeek != nil && enough.minutesPerWeek != nil)
    }

    /// 28 abgedeckte Tage = 4 Wochen: 8 Einheiten à 45 min → 2 pro Woche, 90 min pro Woche.
    @Test func ratesArePerCoveredWeek() throws {
        let workouts = [27, 24, 20, 17, 13, 10, 6, 3].map { workout($0, minutes: 45) }
        let b = baseline(history(workouts: workouts))
        #expect(b.trainingDays == 28)
        #expect(b.sessions == 8)
        #expect(abs(try #require(b.sessionsPerWeek) - 2) < 1e-9)
        #expect(abs(try #require(b.minutesPerWeek) - 90) < 1e-9)
        #expect(b.averageSessionMinutes == 45)
    }

    /// Abdeckung zählt jeden Datenpunkt (auch Schlaf), die Raten nur die Zeit seit dem ersten Workout –
    /// Zeit ohne Workout-Aufzeichnung verwässert die Wochenrate nicht.
    @Test func ratesUseTrainingDaysNotHealthCoverage() throws {
        let b = baseline(history(workouts: [27, 20, 13, 6].map { workout($0) }, sleep: series([59], 8)))
        #expect(b.coveredDays == 60)
        #expect(b.trainingDays == 28)
        #expect(abs(try #require(b.sessionsPerWeek) - 1) < 1e-9)
        let sleepOnly = baseline(history(workouts: [workout(3)], sleep: series(0..<60, 8)))
        #expect(sleepOnly.coveredDays == 60 && sleepOnly.trainingDays == 4)
        #expect(sleepOnly.sessionsPerWeek == nil)
    }

    /// Einheiten pro Sportart.
    @Test func sessionsAreCountedBySport() {
        let b = baseline(history(workouts: [workout(1), workout(2), workout(3, sport: .running), workout(4, sport: .other)]))
        #expect(b.sessionsBySport == [.football: 2, .running: 1, .other: 1])
        #expect(b.sessions == 4)
    }
}

// MARK: - Fenster

struct BaselineWindowTests {
    @Test func windowTitles() {
        #expect(BaselineWindow.allCases.map(\.title) == ["30 T", "90 T", "12 M", "Alle"])
    }

    /// Fensterbeginn = heute − (Länge − 1) Kalendertage: der letzte Tag im Fenster zählt, der Tag davor nicht.
    @Test func windowBoundariesAreInclusiveCalendarDays() throws {
        let lengths: [BaselineWindow: Int] = [.days30: 30, .days90: 90, .months12: 365]
        for (window, length) in lengths {
            let inside = baseline(history(workouts: [workout(length - 1)]), window)
            #expect(inside.sessions == 1, "\(window)")
            #expect(inside.coveredDays == length && inside.trainingDays == length, "\(window)")
            let outside = baseline(history(workouts: [workout(length)]), window)
            #expect(outside.sessions == 0, "\(window)")
            #expect(outside.coveredDays == 0 && outside.trainingDays == 0, "\(window)")
        }
        let all = baseline(history(workouts: [workout(2000)]), .all)
        #expect(all.sessions == 1 && all.coveredDays == 2001 && all.trainingDays == 2001)
    }

    /// Lange lückenlose Historie: abgedeckt höchstens die Fensterlänge, bei „Alle“ die ganze Historie.
    @Test func coveredDaysAreCappedByWindow() {
        let long = history(sleep: series(0..<400, 8))
        #expect(BaselineWindow.allCases.map { baseline(long, $0).coveredDays } == [30, 90, 365, 400])
    }

    /// Zukunft (falsche Uhrzeit, geplante Einheit) zählt nie – weder als Einheit noch als Abdeckung.
    @Test func futureDataIsIgnored() {
        let tomorrow = day(-1, 18)
        let b = baseline(history(workouts: [workout(at: tomorrow), workout(0)], sleep: [DayValue(date: day(-2), value: 8)]))
        #expect(b.sessions == 1)
        #expect(b.coveredDays == 1 && b.trainingDays == 1)
    }

    /// Kalendermonate im Fenster, ältester zuerst, nur Monate mit Einheiten; Grenzen im lokalen Kalender.
    @Test func monthsAreCalendarMonthsWithSessions() {
        let workouts = [
            workout(at: date(2026, 10, 28, 8), minutes: 30), workout(at: date(2026, 10, 1, 0, ), minutes: 60),
            workout(at: date(2026, 9, 30, 23), minutes: 45), workout(at: date(2026, 9, 29, 18), minutes: 50), // 29.9. = Tag 29
            workout(at: date(2026, 9, 28, 18), minutes: 90), // Tag 30: außerhalb von 30 T
            workout(at: date(2026, 6, 10, 18), minutes: 70), // Juli ohne Einheit
        ]
        let recent = baseline(history(workouts: workouts), .days30)
        #expect(recent.months == [
            AthleteBaseline.Month(month: date(2026, 9, 1), sessions: 2, minutes: 95),
            AthleteBaseline.Month(month: date(2026, 10, 1), sessions: 2, minutes: 90),
        ])
        let all = baseline(history(workouts: workouts), .all)
        #expect(all.months.map(\.month) == [date(2026, 6, 1), date(2026, 9, 1), date(2026, 10, 1)])
        #expect(all.months.map(\.sessions) == [1, 3, 2])
        #expect(all.months.map(\.sessions).reduce(0, +) == all.sessions)
    }
}

// MARK: - Bereiche

struct BaselineRangeTests {
    /// Fehlende Tage zählen nicht als 0: 7 Nächte à 8 h verteilt über 30 Tage → Ø 8 h aus 7 Tagen.
    @Test func missingDaysAreNotZero() throws {
        let sleep = try #require(baseline(history(sleep: series([0, 4, 9, 13, 18, 22, 29], 8)), .days30).sleep)
        #expect(sleep == AthleteBaseline.Range(mean: 8, low: 8, high: 8, days: 7))
    }

    /// Bereich erst ab `minimumRangeDays` Messtagen – im jeweiligen Fenster.
    @Test func rangeNeedsMinimumDays() {
        let minimum = AthleteBaseline.minimumRangeDays
        #expect(baseline(history(restingHR: series(0..<(minimum - 1), 50))).restingHR == nil)
        #expect(baseline(history(restingHR: series(0..<minimum, 50))).restingHR?.days == minimum)
        // Genug Tage insgesamt, aber nicht im 30-Tage-Fenster.
        let spread = history(restingHR: series([0, 1, 2] + Array(40..<50), 50))
        #expect(baseline(spread, .days30).restingHR == nil)
        #expect(baseline(spread, .days90).restingHR?.days == 13)
    }

    /// 10./90. Perzentil nach „nearest rank“ über die sortierten Tageswerte (Eingabe unsortiert).
    @Test func percentilesUseNearestRank() throws {
        func range(_ values: [Double]) -> AthleteBaseline.Range? {
            baseline(history(sleep: values.enumerated().map { DayValue(date: day($0.offset), value: $0.element) })).sleep
        }
        let twenty = try #require(range((1...20).map(Double.init).shuffled()))
        #expect(twenty == AthleteBaseline.Range(mean: 10.5, low: 2, high: 18, days: 20))
        let ten = try #require(range([10, 3, 7, 1, 9, 2, 8, 4, 6, 5]))
        #expect((ten.low, ten.high) == (1, 9))
        let seven = try #require(range([7, 1, 6, 2, 5, 3, 4]))
        #expect((seven.low, seven.high, seven.mean) == (1, 7, 4))
        let eleven = try #require(range((1...11).map(Double.init).reversed()))
        #expect((eleven.low, eleven.high) == (2, 10))
    }

    /// Nicht-endliche Werte (NaN, ∞) sind keine Messtage.
    @Test func nonFiniteValuesAreIgnored() {
        let values = series(0..<6, 50) + [DayValue(date: day(6), value: .nan), DayValue(date: day(7), value: .infinity)]
        #expect(baseline(history(restingHR: values)).restingHR == nil)
        #expect(baseline(history(restingHR: values + series([8], 52))).restingHR?.days == 7)
    }

    /// Änderung = Mittel der letzten k minus Mittel der ersten k Werte im Fenster (k = min(3, n/2)); einzelne Werte
    /// sind Schätzrauschen. Im 30-Tage-Fenster keine Änderung.
    @Test func vo2maxChangeWithinWindow() {
        let vo2 = history(vo2max: [DayValue(date: day(5), value: 45), DayValue(date: day(100), value: 40), DayValue(date: day(80), value: 42)])
        let recent = baseline(vo2, .days30)
        #expect(recent.vo2maxLatest == DayValue(date: day(5), value: 45))
        #expect(recent.vo2maxChange == nil)
        #expect(baseline(vo2, .days90).vo2maxChange == 3) // 2 Werte: 45 − 42
        #expect(baseline(vo2, .months12).vo2maxChange == 5) // 3 Werte, k = 1: 45 − 40
        #expect(baseline(vo2, .all).vo2maxLatest == DayValue(date: day(5), value: 45))
        #expect(baseline(history(vo2max: [DayValue(date: day(200), value: 40)]), .days90).vo2maxLatest == nil)
        #expect(baseline(history(vo2max: [DayValue(date: day(50), value: 40)]), .days90).vo2maxChange == nil)
    }

    @Test func vo2maxChangeAveragesUpToThreeValuesPerEnd() {
        // Ausreißer in der Mitte (50) zählt nicht; 7 Werte → k = 3: Ø(44, 45, 46) − Ø(40, 41, 42) = 4.
        let seven = [40.0, 41, 42, 50, 44, 45, 46].enumerated().map { DayValue(date: day(70 - $0.offset * 10), value: $0.element) }
        #expect(baseline(history(vo2max: seven.shuffled()), .days90).vo2maxChange == 4)
        // 5 Werte → k = 2: Ø(44, 46) − Ø(40, 42) = 4.
        let five = [40.0, 42, 60, 44, 46].enumerated().map { DayValue(date: day(50 - $0.offset * 10), value: $0.element) }
        #expect(baseline(history(vo2max: five), .days90).vo2maxChange == 4)
        // Viele Werte, aber 30-Tage-Fenster: keine Änderung.
        #expect(baseline(history(vo2max: series(0..<20, 45)), .days30).vo2maxChange == nil)
    }
}

// MARK: - Diese Woche

struct WeekComparisonTests {
    /// ±tolerance gilt als üblich; darüber/darunter.
    @Test func levelsUseTolerance() {
        let usual = 100.0, band = WeekComparison.tolerance * usual
        #expect(WeekComparison(minutes: usual, usual: usual).level == .usual)
        #expect(WeekComparison(minutes: usual + band + 1, usual: usual).level == .above)
        #expect(WeekComparison(minutes: usual + band - 1, usual: usual).level == .usual)
        #expect(WeekComparison(minutes: usual - band - 1, usual: usual).level == .below)
        #expect(WeekComparison(minutes: usual - band + 1, usual: usual).level == .usual)
        #expect(WeekComparison(minutes: 0, usual: usual).level == .below)
        #expect(WeekComparison(minutes: 150, usual: usual).ratio == 1.5)
    }

    /// Angezeigte Prozentzahl und Stufe passen zusammen: „(+15 %)“ darf nie als „über“ erscheinen (wie LoadAnalysis:
    /// Grenzen in ganzen Prozent).
    @Test func shownPercentMatchesLevel() {
        let edge = Int((WeekComparison.tolerance * 100).rounded())
        for minutes in stride(from: 80.0, through: 120.0, by: 0.1) {
            let text = WeekComparison(minutes: minutes, usual: 100).text
            #expect(!text.contains("(+\(edge) %)") && !text.contains("(−\(edge) %)"), "\(minutes): \(text)")
        }
    }

    @Test func textsNameTheDirection() {
        #expect(WeekComparison(minutes: 150, usual: 100).text.contains("über deinem Durchschnitt (+50 %)"))
        #expect(WeekComparison(minutes: 50, usual: 100).text.contains("unter deinem Durchschnitt (−50 %)"))
        #expect(WeekComparison(minutes: 100, usual: 100).text.contains("im üblichen Bereich"))
        #expect(WeekComparison(minutes: 100, usual: 100).text.contains("Trainingszeit"))
    }

    private func current(_ history: HealthHistory) -> WeekComparison? {
        WeekComparison.current(history: history, now: now, calendar: berlin)
    }

    /// Letzte 7 Tage (heute + 6), alle Sportarten, gegen den Wochenschnitt der 90 Tage DAVOR; Zukunft zählt nicht.
    @Test func comparesLastSevenDaysWithPreviousNinetyDays() throws {
        // 90 Tage davor: 30 Tage à 60 min + 60 Tage à 30 min = 3600 min → 280 min pro Woche (30-Tage-Schnitt wäre 420).
        let usualDays = (7..<37).map { workout($0, minutes: 60) } + (37..<97).map { workout($0, minutes: 30) }
        let older = (97..<200).map { workout($0, minutes: 200) } // außerhalb der 90 Tage
        let thisWeek = [workout(0, minutes: 30, sport: .running), workout(6, minutes: 90), workout(at: day(-1, 18), minutes: 300)]
        let comparison = try #require(current(history(workouts: older + usualDays + thisWeek)))
        #expect(comparison.minutes == 120)
        #expect(abs(comparison.usual - 280) < 1e-9)
    }

    /// Die aktuelle Woche verwässert ihren eigenen Vergleichswert nicht.
    @Test func currentWeekIsNotPartOfUsual() throws {
        let usualWeeks = (7..<60).map { workout($0, minutes: 60) }
        let quiet = try #require(current(history(workouts: usualWeeks)))
        let busy = try #require(current(history(workouts: usualWeeks + (0..<7).map { workout($0, minutes: 300) })))
        #expect(quiet.usual == busy.usual)
        #expect(quiet.minutes == 0 && busy.minutes == 2100)
    }

    /// Ohne Basislinie (zu kurz, nur diese Woche, keine Workouts) kein Vergleich – nie „unter deinem Durchschnitt“ aus nichts.
    @Test func noComparisonWithoutBaseline() {
        #expect(current(HealthHistory()) == nil)
        #expect(current(history(workouts: (0..<7).map { workout($0) })) == nil) // neuer Nutzer: nur die aktuelle Woche
        #expect(current(history(workouts: [workout(7 + AthleteBaseline.minimumTrainingDays - 2), workout(7)])) == nil)
        #expect(current(history(workouts: [workout(7 + AthleteBaseline.minimumTrainingDays - 1), workout(7)])) != nil)
        #expect(current(history(sleep: series(0..<60, 8))) == nil)
    }

    /// Mehr als sonst → „über“, weniger → „unter“ – aus der echten Historie.
    @Test func levelFollowsHistory() throws {
        let usualWeeks = (7..<63).map { workout($0, minutes: 60) }
        let heavy = usualWeeks + (0..<7).flatMap { [workout($0, minutes: 60), workout(at: day($0, 8), minutes: 60)] }
        #expect(try #require(current(history(workouts: heavy))).level == .above)
        #expect(try #require(current(history(workouts: usualWeeks + [workout(2, minutes: 60)]))).level == .below)
        #expect(try #require(current(history(workouts: usualWeeks + (0..<7).map { workout($0, minutes: 60) }))).level == .usual)
    }
}
