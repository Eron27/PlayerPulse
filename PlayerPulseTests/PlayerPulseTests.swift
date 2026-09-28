import Foundation
import Testing
@testable import PlayerPulse

struct WeekSummaryTests {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .iso8601)
        calendar.timeZone = TimeZone(identifier: "Europe/Berlin")!
        return calendar
    }

    private func training(_ day: Int, _ month: Int, hour: Int, load: Double) -> Training {
        let date = calendar.date(from: DateComponents(year: 2026, month: month, day: day, hour: hour))!
        return Training(id: UUID(), date: date, title: "", duration: 5400, distance: 8000, energy: 700, averageHR: 150, maxHR: 180, load: load)
    }

    @Test func currentAndPreviousWeek() {
        // Mittwoch 30.09.2026 → Trainingswoche Mo 28.09. bis So 04.10.
        let now = calendar.date(from: DateComponents(year: 2026, month: 9, day: 30, hour: 12))!
        let trainings = [
            training(28, 9, hour: 0, load: 50),    // Montag 00:00 gehört schon zur neuen Woche
            training(29, 9, hour: 18, load: 300),
            training(27, 9, hour: 20, load: 400),  // Sonntag davor → Vorwoche
            training(21, 9, hour: 10, load: 100),  // Vorwoche
            training(14, 9, hour: 10, load: 999),  // zwei Wochen alt → ignoriert
        ]
        let week = WeekSummary(trainings, now: now, calendar: calendar)

        #expect(week.sessions == 2)
        #expect(week.load == 350)
        #expect(week.previousLoad == 500)
        #expect(week.duration == 10800)
        #expect(week.distance == 16000)
        #expect(week.days.map(\.load) == [50, 300, 0, 0, 0, 0, 0])
    }

    @Test func emptyWeek() {
        let week = WeekSummary([], now: .now, calendar: calendar)
        #expect(week.sessions == 0)
        #expect(week.load == 0)
        #expect(week.days.count == 7)
    }
}
