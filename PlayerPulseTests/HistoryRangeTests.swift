import Foundation
import Testing
@testable import PlayerPulse

// Phase 9.9 (E43): Zeiträume für Verläufe – Fenster oder freier Zeitraum (Kalendertage, beide inklusive).
// Fester Zeitpunkt wie in BaselineTests: Mittwoch 28.10.2026 12:00 MEZ, Kalender Europe/Berlin (Zeitumstellung am 25.10.).

private let berlin: Calendar = {
    var calendar = Calendar(identifier: .iso8601)
    calendar.timeZone = TimeZone(identifier: "Europe/Berlin")!
    return calendar
}()

private let now = berlin.date(from: DateComponents(year: 2026, month: 10, day: 28, hour: 12))!

private func date(_ month: Int, _ day: Int, _ hour: Int = 0, _ minute: Int = 0, _ second: Int = 0) -> Date {
    berlin.date(from: DateComponents(year: 2026, month: month, day: day, hour: hour, minute: minute, second: second))!
}

private func day(_ daysAgo: Int, _ hour: Int = 0) -> Date {
    berlin.date(bySettingHour: hour, minute: 0, second: 0, of: berlin.date(byAdding: .day, value: -daysAgo, to: now)!)!
}

private func workout(at start: Date, minutes: Double = 60) -> HistoricalWorkout {
    HistoricalWorkout(start: start, duration: minutes * 60, sport: .football, activityName: "Fußball", source: .appleWatch)!
}

// MARK: - HistoryRange

struct HistoryRangeTests {
    /// Fenster: n Kalendertage inklusive heute, bis Tagesende heute.
    @Test(arguments: [BaselineWindow.days30, .days90, .months12])
    func windowCoversCalendarDaysIncludingToday(window: BaselineWindow) throws {
        let days = try #require(window.days)
        let interval = try #require(HistoryRange.window(window).interval(now: now, calendar: berlin))
        #expect(interval.start == day(days - 1))
        #expect(interval.end == date(10, 29))
        let range = HistoryRange.window(window)
        #expect(range.contains(interval.start, now: now, calendar: berlin))
        #expect(!range.contains(interval.start.addingTimeInterval(-1), now: now, calendar: berlin))
        #expect(range.contains(date(10, 28, 23, 59, 59), now: now, calendar: berlin))
        #expect(!range.contains(date(10, 29), now: now, calendar: berlin))
    }

    /// „Alle“: kein Intervall, alles bis jetzt – Zukunft nie.
    @Test func allHasNoIntervalAndExcludesFuture() {
        let all = HistoryRange.window(.all)
        #expect(all.interval(now: now, calendar: berlin) == nil)
        #expect(all.contains(.distantPast, now: now, calendar: berlin))
        #expect(all.contains(now, now: now, calendar: berlin))
        #expect(!all.contains(now.addingTimeInterval(1), now: now, calendar: berlin))
    }

    /// Freier Zeitraum: ganzer erster bis ganzer letzter Tag, Uhrzeiten der Auswahl egal.
    @Test func customCoversWholeDays() throws {
        let range = HistoryRange.custom(start: date(10, 1, 15), end: date(10, 10, 8))
        let interval = try #require(range.interval(now: now, calendar: berlin))
        #expect(interval.start == date(10, 1))
        #expect(interval.end == date(10, 11))
        #expect(range.contains(date(10, 1), now: now, calendar: berlin))
        #expect(!range.contains(date(9, 30, 23, 59, 59), now: now, calendar: berlin))
        #expect(range.contains(date(10, 10, 23, 59, 59), now: now, calendar: berlin))
        #expect(!range.contains(date(10, 11), now: now, calendar: berlin))
    }

    /// Vertauschte Daten ergeben denselben Zeitraum.
    @Test func swappedCustomDatesAreOrdered() {
        let forward = HistoryRange.custom(start: date(10, 1, 15), end: date(10, 10, 8))
        let swapped = HistoryRange.custom(start: date(10, 10, 8), end: date(10, 1, 15))
        #expect(forward.interval(now: now, calendar: berlin) == swapped.interval(now: now, calendar: berlin))
        #expect(swapped.contains(date(10, 5), now: now, calendar: berlin))
    }

    /// Start = Ende: genau dieser eine Tag (über die Zeitumstellung hinweg 25 h).
    @Test func singleDay() throws {
        let interval = try #require(HistoryRange.custom(start: date(10, 25, 9), end: date(10, 25, 9)).interval(now: now, calendar: berlin))
        #expect(interval.start == date(10, 25))
        #expect(interval.end == date(10, 26))
        #expect(interval.duration == 25 * 3600)
    }

    // MARK: clamped

    private let available = date(9, 1) ... now

    @Test func clampedInsideStaysAndIsOrdered() {
        #expect(HistoryRange.clamped(start: date(9, 10), end: date(10, 1), available: available) == .custom(start: date(9, 10), end: date(10, 1)))
        #expect(HistoryRange.clamped(start: date(10, 1), end: date(9, 10), available: available) == .custom(start: date(9, 10), end: date(10, 1)))
    }

    /// Nie vor den ersten Daten, nie nach heute.
    @Test func clampedToAvailableData() {
        #expect(HistoryRange.clamped(start: date(1, 1), end: date(12, 31), available: available) == .custom(start: date(9, 1), end: now))
        #expect(HistoryRange.clamped(start: date(1, 1), end: date(2, 1), available: available) == .custom(start: date(9, 1), end: date(9, 1)))
        #expect(HistoryRange.clamped(start: date(11, 5), end: date(12, 1), available: available) == .custom(start: now, end: now))
    }

    // MARK: available

    /// Ohne Daten: nur heute.
    @Test func availableWithoutDataIsToday() {
        let range = RangePicker.available(sessions: [], health: HealthHistory(), now: now)
        #expect(range.lowerBound == Calendar.current.startOfDay(for: now))
        #expect(range.upperBound == now)
    }

    /// Erster Tag mit Daten (Einheit oder Health-Reihe) bis jetzt; Zukünftiges zählt nicht.
    @Test func availableStartsAtFirstData() {
        let sessions = merged(history: [workout(at: day(20, 18)), workout(at: now.addingTimeInterval(86_400 * 30))])
        #expect(RangePicker.available(sessions: sessions, health: HealthHistory(), now: now).lowerBound
                == Calendar.current.startOfDay(for: day(20, 18)))
        let health = HealthHistory(sleepHours: [DayValue(date: day(40, 6), value: 7)], hrv: [DayValue(date: day(400), value: 60)])
        #expect(RangePicker.available(sessions: sessions, health: health, now: now).lowerBound == Calendar.current.startOfDay(for: day(400)))
        let future = HealthHistory(restingHR: [DayValue(date: now.addingTimeInterval(3600), value: 50)])
        #expect(RangePicker.available(sessions: [], health: future, now: now).lowerBound == Calendar.current.startOfDay(for: now))
    }
}

// MARK: - Basislinie für freien Zeitraum

struct BaselineCustomRangeTests {
    private func sleep(_ dates: [Date], _ value: Double = 7) -> [DayValue] {
        dates.map { DayValue(date: $0, value: value) }
    }

    /// Beide Enden zählen (Tagesbeginn des Starts, Tagesende des Endes); davor/danach nicht.
    @Test func bothEndsInclusiveNothingOutside() {
        let inside = [date(10, 1, 0, 0, 1), date(10, 5, 18), date(10, 10, 23, 30)]
        let outside = [date(9, 30, 23, 59), date(10, 11, 0, 30)]
        let sessions = merged(history: (inside + outside).map { workout(at: $0) })
        let health = HealthHistory(sleepHours: sleep(inside + outside))
        let baseline = AthleteBaseline(sessions: sessions, health: health, from: date(10, 1, 14), through: date(10, 10, 9), calendar: berlin)
        #expect(baseline.sessions == inside.count)
        #expect(baseline.window == nil)
        #expect(baseline.coveredDays == 10)
        #expect(baseline.trainingDays == 10)
        #expect(baseline.months.map(\.sessions) == [inside.count])
    }

    /// Ein Tag: nur dessen Daten.
    @Test func singleDay() {
        let sessions = merged(history: [workout(at: date(10, 5, 8)), workout(at: date(10, 5, 19)), workout(at: date(10, 6, 8))])
        let baseline = AthleteBaseline(sessions: sessions, health: HealthHistory(), from: date(10, 5, 12), through: date(10, 5, 12), calendar: berlin)
        #expect(baseline.sessions == 2)
        #expect(baseline.coveredDays == 1)
    }

    /// Keine Daten im Zeitraum: nichts behaupten.
    @Test func emptyRange() {
        let sessions = merged(history: [workout(at: date(8, 1, 18))])
        let baseline = AthleteBaseline(sessions: sessions, health: HealthHistory(sleepHours: sleep([date(8, 2)])),
                                       from: date(10, 1), through: date(10, 10), calendar: berlin)
        #expect(baseline.coveredDays == 0 && baseline.sessions == 0)
        #expect(baseline.sleep == nil && baseline.sessionsPerWeek == nil && baseline.averageSessionMinutes == nil)
    }

    /// Gleicher Zeitraum → gleiche Werte wie die Fenster-Variante (30 und 90 Tage bis heute).
    @Test(arguments: [BaselineWindow.days30, .days90])
    func matchesWindowForSameDays(window: BaselineWindow) {
        let workouts = stride(from: 0, through: 120, by: 2).map { workout(at: day($0, 18), minutes: Double(45 + $0 % 50)) }
        let health = HealthHistory(sleepHours: (0...120).map { DayValue(date: day($0), value: 6 + Double($0 % 3)) },
                                   restingHR: (0...120).map { DayValue(date: day($0), value: 50 + Double($0 % 7)) },
                                   hrv: (0...120).map { DayValue(date: day($0), value: 60 + Double($0 % 11)) },
                                   vo2max: stride(from: 0, through: 120, by: 10).map { DayValue(date: day($0), value: 50 - Double($0) / 20) },
                                   exerciseMinutes: (0...120).map { DayValue(date: day($0), value: Double($0 % 60)) })
        let sessions = merged(history: workouts)
        let fixed = AthleteBaseline(sessions: sessions, health: health, window: window, now: now, calendar: berlin)
        let custom = AthleteBaseline(sessions: sessions, health: health, from: day(window.days! - 1, 15), through: now, calendar: berlin)
        #expect(custom.window == nil && fixed.window == window)
        #expect(custom.coveredDays == fixed.coveredDays)
        #expect(custom.trainingDays == fixed.trainingDays)
        #expect(custom.sessions == fixed.sessions)
        #expect(custom.sessionsBySport == fixed.sessionsBySport)
        #expect(custom.sessionsPerWeek == fixed.sessionsPerWeek)
        #expect(custom.minutesPerWeek == fixed.minutesPerWeek)
        #expect(custom.averageSessionMinutes == fixed.averageSessionMinutes)
        #expect(custom.months == fixed.months)
        #expect(custom.sleep == fixed.sleep && custom.restingHR == fixed.restingHR && custom.hrv == fixed.hrv)
        #expect(custom.exerciseMinutes == fixed.exerciseMinutes)
        #expect(custom.vo2maxLatest == fixed.vo2maxLatest)
        #expect(custom.vo2maxChange == fixed.vo2maxChange)
    }

    /// Zeitraum in der Vergangenheit: spätere Daten (bis heute) zählen nicht.
    @Test func laterDataDoesNotCount() {
        let sessions = merged(history: [workout(at: date(9, 10, 18)), workout(at: day(1, 18)), workout(at: day(0, 8))])
        let baseline = AthleteBaseline(sessions: sessions, health: HealthHistory(), from: date(9, 1), through: date(9, 30), calendar: berlin)
        #expect(baseline.sessions == 1)
    }
}

// MARK: - Wochenverlauf

struct LoadHistoryWeeklyTests {
    private func entry(_ at: Date, _ load: Double) -> LoadEntry {
        LoadEntry(date: at, load: load, type: .training, metric: .sessionRPE)
    }

    private func isMonday(_ date: Date) -> Bool {
        berlin.component(.weekday, from: date) == 2 && berlin.startOfDay(for: date) == date
    }

    @Test func emptyInputWithoutIntervalIsEmpty() {
        #expect(LoadHistory.weekly([], in: nil, now: now, calendar: berlin).isEmpty)
    }

    /// Mit Zeitraum, aber ohne Einheiten: jede Woche als 0 (Lücke sichtbar, nicht weggelassen).
    @Test func emptyInputWithIntervalGivesZeroWeeks() throws {
        let interval = try #require(HistoryRange.window(.days30).interval(now: now, calendar: berlin))
        let weeks = LoadHistory.weekly([], in: interval, now: now, calendar: berlin)
        #expect(weeks.count == 5) // Mo 28.9. … Mo 26.10.
        #expect(weeks.allSatisfy { $0.load == 0 })
        #expect(weeks.first?.start == date(9, 28))
        #expect(weeks.last?.start == date(10, 26))
    }

    /// Wochen beginnen Montag 0 Uhr (ISO), eine Woche ohne Einheit ist 0, Summen je Woche.
    @Test func gapIsZeroAndWeeksStartMonday() {
        let entries = [entry(date(10, 5, 18), 300), entry(date(10, 11, 23, 59), 200), entry(date(10, 19, 0, 0, 1), 400)]
        let weeks = LoadHistory.weekly(entries, in: nil, now: now, calendar: berlin)
        #expect(weeks.map(\.start) == [date(10, 5), date(10, 12), date(10, 19), date(10, 26)])
        #expect(weeks.map(\.load) == [500, 0, 400, 0])
        #expect(weeks.allSatisfy { isMonday($0.start) })
    }

    /// Zeitraumgrenzen: vor dem Start und ab dem Ende zählt nichts – auch nicht in der angeschnittenen Woche.
    @Test func intervalBoundaries() {
        let interval = DateInterval(start: date(10, 7), end: date(10, 15))
        let entries = [entry(date(10, 6, 23), 999), entry(date(10, 7), 100), entry(date(10, 14, 23), 50), entry(date(10, 15), 999)]
        let weeks = LoadHistory.weekly(entries, in: interval, now: now, calendar: berlin)
        #expect(weeks.map(\.start) == [date(10, 5), date(10, 12)])
        #expect(weeks.map(\.load) == [100, 50])
    }

    /// Nie über jetzt hinaus: Einträge in der Zukunft zählen nicht, die letzte Woche ist die aktuelle.
    @Test func neverBeyondNow() throws {
        let entries = [entry(date(10, 27), 100), entry(now.addingTimeInterval(60), 999), entry(date(11, 10), 999)]
        let weeks = LoadHistory.weekly(entries, in: nil, now: now, calendar: berlin)
        #expect(weeks.map(\.start) == [date(10, 26)])
        #expect(weeks.map(\.load) == [100])
        let future = DateInterval(start: date(10, 1), end: date(12, 31))
        let clipped = LoadHistory.weekly(entries, in: future, now: now, calendar: berlin)
        #expect(try #require(clipped.last).start == date(10, 26))
        #expect(clipped.reduce(0) { $0 + $1.load } == 100)
    }

    /// Nur Zukünftiges ohne Zeitraum: keine Wochen.
    @Test func onlyFutureEntries() {
        #expect(LoadHistory.weekly([entry(date(11, 2), 100)], in: nil, now: now, calendar: berlin).isEmpty)
    }

    /// Zusammen mit HistoryRange: „Alle“ (nil) beginnt mit der Woche des ersten Eintrags.
    @Test func allRangeStartsAtFirstEntry() {
        let entries = [entry(date(10, 21, 18), 10), entry(date(9, 3, 18), 20)]
        let weeks = LoadHistory.weekly(entries, in: HistoryRange.window(.all).interval(now: now, calendar: berlin), now: now, calendar: berlin)
        #expect(weeks.first?.start == date(8, 31))
        #expect(weeks.last?.start == date(10, 26))
        #expect(weeks.count == 9)
        #expect(weeks.reduce(0) { $0 + $1.load } == 30)
    }
}
