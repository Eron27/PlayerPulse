import Foundation
import Testing
@testable import PlayerPulse

// Phase 12.3 (E52): reine Darstellungs-Logik für Leistung und Bereitschaft – Mini-Verlauf, Test-Übersicht, Farbrollen.

private let noon = Date(timeIntervalSinceReferenceDate: 812_635_200) // 2. Oktober 2026, 14:00 (Berlin)

struct MiniTrendWindowTests {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Berlin")!
        return calendar
    }

    /// Heute eingeschlossen, 7 Kalendertage, älteste zuerst – ältere und künftige Werte fallen weg.
    @Test func keepsTheLastSevenCalendarDays() {
        let day = { (offset: Int) in self.calendar.date(byAdding: .day, value: -offset, to: self.calendar.startOfDay(for: noon))! }
        let values = [8, 7, 6, 3, 0, 1].map { DayValue(date: day($0), value: Double($0)) }
            + [DayValue(date: noon.addingTimeInterval(86400), value: 99)]
        let window = MiniTrend.lastDays(values, now: noon, calendar: calendar)
        #expect(window.map(\.value) == [6, 3, 1, 0])
    }

    /// Lücken bleiben Lücken – nichts aufgefüllt.
    @Test func gapsStayGaps() {
        let values = [DayValue(date: noon, value: 7)]
        #expect(MiniTrend.lastDays(values, now: noon, calendar: calendar).count == 1)
        #expect(MiniTrend.lastDays([], now: noon, calendar: calendar).isEmpty)
    }
}

struct TestHubSummaryTests {
    private func sprint(_ daysAgo: Int, _ time: Double) -> PerformanceTest {
        let date = noon.addingTimeInterval(Double(-daysAgo) * 86400)
        var test = PerformanceTest(type: .sprint30, date: date, method: PerformanceTestType.sprint30.methods[0], recordedAt: date)
        test.attempts = [time + 0.1, time]
        return test
    }

    @Test func emptyStoreHasNoSeries() {
        let summary = TestHubSummary([])
        #expect(summary.withData.isEmpty)
        #expect(summary.withoutData == PerformanceTestType.allCases)
        #expect(summary.latest == nil)
    }

    /// Nur Arten mit gültigem Ergebnis zählen als Reihe; der jüngste Test über alle Reihen ist „letzter Test“.
    @Test func seriesWithDataAndLatestTest() throws {
        var yoyo = PerformanceTest(type: .yoyoIR1, date: noon.addingTimeInterval(-86400), method: PerformanceTestType.yoyoIR1.methods[0],
                                   recordedAt: noon.addingTimeInterval(-86400))
        yoyo.distance = 1200
        let summary = TestHubSummary([sprint(20, 4.40), sprint(5, 4.30), yoyo])
        #expect(summary.withData == [.sprint30, .yoyoIR1])
        #expect(summary.withoutData == [.submaxRun, .yoyoIR2])
        let latest = try #require(summary.latest)
        #expect(latest.test.type == .yoyoIR1)
        #expect(summary.current[.sprint30]?.tests.count == 2)
    }
}

struct PerformanceColorRoleTests {
    /// Faktoren in ihrer Messgrößenfarbe, alle verschieden und keine ist die Index-Farbe.
    @Test func factorsHaveDistinctMetricColors() {
        let metrics = PerformanceFactorKind.allCases.map(\.metric)
        #expect(Set(metrics.map(\.pair.dark)).count == metrics.count)
        #expect(!metrics.contains(.performance))
        #expect(Set(PerformanceFactorKind.allCases.map(\.symbol)).count == PerformanceFactorKind.allCases.count)
    }

    /// Bereitschaftsfaktoren: eigenes Symbol je Faktor.
    @Test func readinessFactorSymbolsAreDistinct() {
        #expect(Set(RecoveryFactor.Kind.allCases.map(\.symbol)).count == RecoveryFactor.Kind.allCases.count)
    }
}
