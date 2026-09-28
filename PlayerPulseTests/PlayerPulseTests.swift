import Foundation
import Testing
@testable import PlayerPulse

/// „Diese Woche“ aus ALLEN Health-Workouts (Phase 5.5): Einheiten, Zeit, Distanz und Minuten pro Tag.
struct WeekSummaryTests {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .iso8601)
        calendar.timeZone = TimeZone(identifier: "Europe/Berlin")!
        return calendar
    }

    private func workout(_ day: Int, _ month: Int, hour: Int, minutes: Double = 90, distance: Double? = 8000,
                         source: HistoricalWorkout.Source = .appleWatch) -> HistoricalWorkout {
        let date = calendar.date(from: DateComponents(year: 2026, month: month, day: day, hour: hour))!
        return HistoricalWorkout(start: date, duration: minutes * 60, sport: .football, activityName: "Fußball",
                                 distance: distance, source: source)!
    }

    @Test func currentAndPreviousWeek() {
        // Mittwoch 30.09.2026 → Trainingswoche Mo 28.09. bis So 04.10.
        let now = calendar.date(from: DateComponents(year: 2026, month: 9, day: 30, hour: 12))!
        let workouts = [
            workout(28, 9, hour: 0, minutes: 50),     // Montag 00:00 gehört schon zur neuen Woche
            workout(29, 9, hour: 18, minutes: 100),
            workout(27, 9, hour: 20, minutes: 300),   // Sonntag davor → Vorwoche
            workout(21, 9, hour: 10, minutes: 100),   // Vorwoche
            workout(14, 9, hour: 10, minutes: 300),   // zwei Wochen alt → ignoriert
        ]
        let week = WeekSummary(workouts: workouts, now: now, calendar: calendar)

        #expect(week.sessions == 2)
        #expect(week.duration == 150 * 60)
        #expect(week.distance == 16000)
        #expect(week.days.map(\.minutes) == [50, 100, 0, 0, 0, 0, 0])
        #expect(week.days.first?.date == calendar.date(from: DateComponents(year: 2026, month: 9, day: 28)))
    }

    /// Mehrere Einheiten an einem Tag addieren sich; Sonntag 23:00 ist noch diese Woche.
    @Test func minutesPerDayAddUpUntilSundayNight() {
        let now = calendar.date(from: DateComponents(year: 2026, month: 9, day: 30, hour: 12))!
        let week = WeekSummary(workouts: [
            workout(30, 9, hour: 8, minutes: 30), workout(30, 9, hour: 18, minutes: 45),
            workout(4, 10, hour: 23, minutes: 60), // So 23:00
            workout(5, 10, hour: 0, minutes: 60),  // Mo 00:00 → nächste Woche
        ], now: now, calendar: calendar)
        #expect(week.days.map(\.minutes) == [0, 0, 75, 0, 0, 0, 60])
        #expect(week.sessions == 3)
    }

    /// Distanz nur gemessen: fehlende Distanz zählt nicht als 0-Schätzung, die Einheit zählt trotzdem.
    @Test func missingDistanceIsNotEstimated() {
        let now = calendar.date(from: DateComponents(year: 2026, month: 9, day: 30, hour: 12))!
        let week = WeekSummary(workouts: [workout(29, 9, hour: 18, distance: nil), workout(30, 9, hour: 8, distance: 5000)],
                               now: now, calendar: calendar)
        #expect(week.sessions == 2)
        #expect(week.distance == 5000)
        #expect(week.duration == 180 * 60)
    }

    @Test func emptyWeek() {
        let week = WeekSummary(workouts: [], now: .now, calendar: calendar)
        #expect(week.sessions == 0)
        #expect(week.duration == 0 && week.distance == 0)
        #expect(week.days.count == 7)
        #expect(week.days.allSatisfy { $0.minutes == 0 })
    }
}
