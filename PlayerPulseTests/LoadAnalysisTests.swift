import Foundation
import Testing
@testable import PlayerPulse

/// Belastungen sind so gewählt, dass alle Summen und Quotienten exakt sind (== ist sicher).
struct LoadAnalysisTests {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .iso8601)
        calendar.timeZone = TimeZone(identifier: "Europe/Berlin")!
        return calendar
    }

    /// Mittwoch 28.10.2026 12:00 MEZ, drei Tage nach der Zeitumstellung (So 25.10., 03:00 MESZ → 02:00 MEZ).
    /// Tag d vor heute liegt im Array `dailyLoads` bei Index 27 - d.
    private var now: Date {
        calendar.date(from: DateComponents(year: 2026, month: 10, day: 28, hour: 12))!
    }

    private func training(daysAgo: Int, hour: Int = 10, load: Double, type: SessionType = .training) -> Training {
        let day = calendar.date(byAdding: .day, value: -daysAgo, to: now)!
        let date = calendar.date(bySettingHour: hour, minute: 0, second: 0, of: day)!
        return Training(id: UUID(), date: date, duration: 5400, distance: 8000, energy: 700, averageHR: 150, maxHR: 180, session: SessionMetadata(type: type, load: load))
    }

    @Test func noTrainings() {
        let a = LoadAnalysis([], now: now, calendar: calendar)
        #expect(a.dailyLoads == Array(repeating: 0, count: 28))
        #expect(a.weeklyLoads == [0, 0, 0, 0])
        #expect(a.historyDays == 0)
        #expect(a.baselineWeeks == 0)
        #expect(a.chronic == 0)
        #expect(a.ratio == nil)
        #expect(a.change == nil)
        #expect(a.status == nil)
        #expect(!a.isProvisional)
        #expect(!a.explanation.isEmpty)
    }

    @Test func singleTrainingToday() {
        let a = LoadAnalysis([training(daysAgo: 0, load: 100)], now: now, calendar: calendar)
        #expect(a.dailyLoads.last == 100)
        #expect(a.acute == 100)
        #expect(a.previous == 0)
        #expect(a.historyDays == 1)
        #expect(a.baselineWeeks == 0)
        #expect(a.chronic == 0)
        #expect(a.ratio == nil)
        #expect(a.change == nil)
        #expect(a.status == nil)
        #expect(!a.isProvisional)
        #expect(!a.explanation.isEmpty)
    }

    /// Zweierpotenzen: Jede Fehlzuordnung an einer Blockgrenze (6|7, 13|14, 20|21, 27|28) ändert eine Summe eindeutig.
    /// Unsortiert übergeben: Der Store liefert neueste zuerst, die Analyse darf sich auf keine Reihenfolge verlassen.
    @Test func rollingBlocksSplitAtExactDayBoundaries() {
        let loads: [(daysAgo: Int, load: Double)] = [(13, 8), (0, 1), (28, 256), (7, 4), (21, 64), (6, 2), (27, 128), (14, 16), (20, 32)]
        let a = LoadAnalysis(loads.map { training(daysAgo: $0.daysAgo, load: $0.load) }, now: now, calendar: calendar)

        var expected = Array(repeating: 0.0, count: 28)
        for (daysAgo, load) in loads where daysAgo < 28 { expected[27 - daysAgo] = load }
        #expect(a.dailyLoads == expected)
        #expect(a.weeklyLoads == [192, 48, 12, 3])
        #expect(a.acute == 3)
        #expect(a.previous == 12)
        #expect(a.historyDays == 29) // Tag 28 zählt für die Historie, nicht für die Last
        #expect(a.baselineWeeks == 4)
        #expect(a.chronic == 63.75)
        #expect(a.change == -0.75)
        #expect(a.status == .recovery)
        #expect(!a.isProvisional)
    }

    /// Tag = Kalendertag in Europe/Berlin, nicht 24 h: Der 25.10. hat 25 Stunden.
    @Test func dayIndexFollowsCalendarDaysAcrossDSTSwitch() {
        let a = LoadAnalysis([
            training(daysAgo: 7, hour: 23, load: 1), // Mi 21.10. 23:00 MESZ → Vorwoche
            training(daysAgo: 6, hour: 0, load: 2), // Do 22.10. 00:00 MESZ → letzte 7 Tage
            training(daysAgo: 3, hour: 0, load: 4), // So 25.10. 00:00 MESZ, vor der Umstellung
            training(daysAgo: 3, hour: 23, load: 8), // So 25.10. 23:00 MEZ, nach der Umstellung
        ], now: now, calendar: calendar)
        #expect(a.dailyLoads[20] == 1)
        #expect(a.dailyLoads[21] == 2)
        #expect(a.dailyLoads[24] == 12)
        #expect(a.weeklyLoads == [0, 0, 1, 14])
        #expect(a.historyDays == 8)
    }

    /// „Zukunft" heißt: späterer Kalendertag. Ein Training heute nach `now` zählt.
    @Test func futureTrainingsAreIgnoredCompletely() {
        let laterToday = training(daysAgo: 0, hour: 23, load: 10)
        let tomorrow = training(daysAgo: -1, hour: 0, load: 1000)
        let inThreeWeeks = training(daysAgo: -21, load: 1000)

        let a = LoadAnalysis([tomorrow, laterToday, inThreeWeeks], now: now, calendar: calendar)
        #expect(a.dailyLoads.reduce(0, +) == 10)
        #expect(a.acute == 10)
        #expect(a.historyDays == 1)

        let onlyFuture = LoadAnalysis([inThreeWeeks], now: now, calendar: calendar)
        #expect(onlyFuture.dailyLoads.reduce(0, +) == 0)
        #expect(onlyFuture.historyDays == 0)
        #expect(onlyFuture.baselineWeeks == 0)
        #expect(onlyFuture.status == nil)
    }

    @Test func severalTrainingsOnOneDayAddUp() {
        let a = LoadAnalysis([
            training(daysAgo: 0, hour: 8, load: 30),
            training(daysAgo: 0, hour: 11, load: 20),
            training(daysAgo: 8, hour: 10, load: 40),
            training(daysAgo: 8, hour: 18, load: 60),
        ], now: now, calendar: calendar)
        #expect(a.dailyLoads[27] == 50)
        #expect(a.dailyLoads[19] == 100)
        #expect(a.acute == 50)
        #expect(a.previous == 100)
        #expect(a.change == -0.5)
    }

    /// Einheiten mit Belastung 0 verlängern die Historie, tragen aber nichts zur Last bei.
    @Test func zeroLoadTrainingsCountForHistoryOnly() {
        let first = training(daysAgo: 13, load: 0)

        let empty = LoadAnalysis([first, training(daysAgo: 0, load: 0)], now: now, calendar: calendar)
        #expect(empty.historyDays == 14)
        #expect(empty.baselineWeeks == 2)
        #expect(empty.chronic == 0)
        #expect(empty.ratio == nil)
        #expect(empty.change == nil)
        #expect(empty.status == .recovery)
        #expect(empty.isProvisional)
        #expect(!empty.explanation.isEmpty)

        // Leere Vorwoche bei 2-Wochen-Basis: Quote ist immer genau 2,0 → hoch, egal wie klein die Last.
        let jump = LoadAnalysis([first, training(daysAgo: 0, load: 100)], now: now, calendar: calendar)
        #expect(jump.chronic == 50)
        #expect(jump.ratio == 2)
        #expect(jump.status == .high)
        #expect(jump.isProvisional)
    }

    /// Status erst ab 2 voll abgedeckten Wochen: ältestes Training vor 13 Tagen = 14 Tage Historie.
    @Test func newUserGetsProvisionalStatusFromDay14() {
        let tooShort = LoadAnalysis([training(daysAgo: 12, load: 100), training(daysAgo: 0, load: 100)], now: now, calendar: calendar)
        #expect(tooShort.historyDays == 13)
        #expect(tooShort.baselineWeeks == 1)
        #expect(tooShort.status == nil)
        #expect(!tooShort.isProvisional)
        #expect(!tooShort.explanation.isEmpty)

        let twoWeeks = LoadAnalysis([training(daysAgo: 13, load: 100), training(daysAgo: 0, load: 100)], now: now, calendar: calendar)
        #expect(twoWeeks.historyDays == 14)
        #expect(twoWeeks.baselineWeeks == 2)
        #expect(twoWeeks.chronic == 100)
        #expect(twoWeeks.ratio == 1)
        #expect(twoWeeks.change == 0)
        #expect(twoWeeks.status == .normal)
        #expect(twoWeeks.isProvisional)
    }

    /// Ein nur teilweise abgedeckter Wochenblock gehört nicht in die Basis, obwohl er Last enthält.
    @Test func baselineUsesOnlyFullyCoveredWeeks() {
        let recent = [training(daysAgo: 14, load: 100), training(daysAgo: 7, load: 100), training(daysAgo: 0, load: 100)]

        // Ältestes Training vor 21 Tagen: Block 21–27 erst zu 1 Tag abgedeckt → Basis 3 Wochen.
        let threeWeeks = LoadAnalysis(recent + [training(daysAgo: 21, load: 400)], now: now, calendar: calendar)
        #expect(threeWeeks.weeklyLoads == [400, 100, 100, 100])
        #expect(threeWeeks.historyDays == 22)
        #expect(threeWeeks.baselineWeeks == 3)
        #expect(threeWeeks.chronic == 100)
        #expect(threeWeeks.status == .normal)
        #expect(threeWeeks.isProvisional)

        // Ältestes Training vor 27 Tagen: alle 4 Blöcke voll → endgültiger Status.
        let fourWeeks = LoadAnalysis(recent + [training(daysAgo: 27, load: 400)], now: now, calendar: calendar)
        #expect(fourWeeks.historyDays == 28)
        #expect(fourWeeks.baselineWeeks == 4)
        #expect(fourWeeks.chronic == 175)
        #expect(fourWeeks.status == .recovery) // 100 / 175 ≈ 0,57
        #expect(!fourWeeks.isProvisional)
    }

    /// Chronisch ist immer genau 100 (Blocksumme 400), die Quote also akut / 100. 0,8 und 1,3 selbst sind „Normal".
    @Test func thresholdsThemselvesAreNormal() {
        let cases: [(acute: Double, status: LoadAnalysis.Status)] = [(79, .recovery), (80, .normal), (130, .normal), (131, .high)]
        for (acute, status) in cases {
            let a = LoadAnalysis([
                training(daysAgo: 27, load: 200 - acute),
                training(daysAgo: 14, load: 100),
                training(daysAgo: 7, load: 100),
                training(daysAgo: 0, load: acute),
            ], now: now, calendar: calendar)
            #expect(a.chronic == 100)
            #expect(a.ratio == acute / 100)
            #expect(a.status == status, "akut \(acute)")
            #expect(!a.explanation.isEmpty)
        }
    }

    /// Gleiches Fenster wie acute (Tag 0–6), gleiche Arten addiert; die Summe über alle Arten ist acute.
    @Test func acuteByTypeSplitsLastSevenDays() {
        let a = LoadAnalysis([
            training(daysAgo: 0, load: 64, type: .match),
            training(daysAgo: 3, load: 1),
            training(daysAgo: 6, hour: 0, load: 2),
            training(daysAgo: 6, load: 8, type: .friendly),
            training(daysAgo: 7, hour: 23, load: 1000, type: .match), // Vorwoche
            training(daysAgo: -1, hour: 0, load: 1000, type: .individual), // Zukunft
        ], now: now, calendar: calendar)
        #expect(a.acuteByType == [.training: 3, .match: 64, .friendly: 8])
        #expect(a.acuteByType.values.reduce(0, +) == a.acute)
    }

    /// Arten ohne Belastung im Fenster fehlen ganz – auch wenn es eine Einheit mit Belastung 0 gab.
    @Test func acuteByTypeOmitsTypesWithoutLoad() {
        #expect(LoadAnalysis([], now: now, calendar: calendar).acuteByType.isEmpty)

        let a = LoadAnalysis([
            training(daysAgo: 1, load: 0, type: .individual),
            training(daysAgo: 2, load: 50),
            training(daysAgo: 20, load: 80, type: .match),
        ], now: now, calendar: calendar)
        #expect(a.acuteByType == [.training: 50])
    }

    /// Nur Trainings vor > 28 Tagen: volle Basis ohne Last → Erholung; das erste Training danach ist ein Sprung.
    @Test func longBreakMeansRecoveryThenSpike() {
        let old = [training(daysAgo: 40, load: 500), training(daysAgo: 60, load: 500)]

        let pause = LoadAnalysis(old, now: now, calendar: calendar)
        #expect(pause.weeklyLoads == [0, 0, 0, 0])
        #expect(pause.historyDays == 61)
        #expect(pause.baselineWeeks == 4)
        #expect(pause.chronic == 0)
        #expect(pause.ratio == nil)
        #expect(pause.status == .recovery)
        #expect(!pause.isProvisional)
        #expect(!pause.explanation.isEmpty)

        let comeback = LoadAnalysis(old + [training(daysAgo: 0, load: 100)], now: now, calendar: calendar)
        #expect(comeback.chronic == 25)
        #expect(comeback.ratio == 4)
        #expect(comeback.status == .high)
    }
}
