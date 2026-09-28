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

    private func training(daysAgo: Int, hour: Int = 10, load: Double?, type: SessionType = .training) -> Training {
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

    /// Der Weg über Trainings ist nur eine Abkürzung: dieselben Einträge von Hand ergeben dieselbe Analyse.
    /// Einheiten ohne HF-Messung haben keinen Eintrag – auch nicht als 0.
    @Test func trainingsAndTheirTrimpEntriesGiveTheSameAnalysis() {
        let loads: [(daysAgo: Int, load: Double?, type: SessionType)] = [
            (0, 64, .match), (3, nil, .match), (6, 2, .training), (7, 4, .friendly), (13, 0, .training),
            (20, 32, .individual), (40, nil, .training), (27, 128, .training), (35, 256, .match), (-1, 1000, .training),
        ]
        let trainings = loads.map { training(daysAgo: $0.daysAgo, load: $0.load, type: $0.type) }
        let entries = zip(trainings, loads).compactMap { training, source in
            source.load.map { LoadEntry(date: training.date, load: $0, type: source.type, metric: .heartRate) }
        }
        #expect(entries.count == 8)

        let viaTrainings = LoadAnalysis(trainings, now: now, calendar: calendar)
        let viaEntries = LoadAnalysis(entries: entries, metric: .heartRate, now: now, calendar: calendar)
        #expect(viaTrainings.metric == .heartRate)
        #expect(viaTrainings.dailyLoads == viaEntries.dailyLoads)
        #expect(viaTrainings.acuteByType == viaEntries.acuteByType)
        #expect(viaTrainings.historyDays == viaEntries.historyDays)
        #expect(viaTrainings.chronic == viaEntries.chronic)
        #expect(viaTrainings.ratio == viaEntries.ratio)
        #expect(viaTrainings.change == viaEntries.change)
        #expect(viaTrainings.status == viaEntries.status)
        #expect(viaTrainings.explanation == viaEntries.explanation)
        // Und die Werte selbst: ohne diese Zeilen wären zwei gleich falsche Analysen „gleich“.
        #expect(viaEntries.weeklyLoads == [128, 32, 4, 66])
        #expect(viaEntries.acuteByType == [.match: 64, .training: 2])
        #expect(viaEntries.historyDays == 36)
    }

    /// Session-RPE läuft durch dieselbe Analyse – nur nie gemischt mit HF-Belastung (andere Skala).
    @Test func sessionRPEEntriesAreAnalysedOnTheirOwnScale() {
        let rated = [(27, 8), (20, 8), (13, 8), (6, 8), (0, 8)].map { daysAgo, rpe in
            let session = training(daysAgo: daysAgo, load: nil)
            return ActivitySession(training: session, rating: .rating(session.id, rpe, date: session.date)).load(.sessionRPE)
        }
        let a = LoadAnalysis(entries: rated.compactMap { $0 }, metric: .sessionRPE, now: now, calendar: calendar)
        #expect(a.weeklyLoads == [720, 720, 720, 1440])
        #expect(a.chronic == 900)
        #expect(a.percent == 160)
        #expect(a.status == .high)
    }

    /// Gemischt übergeben = nur die eigene Messgröße übergeben (E4). Die fremden Einträge liegen so, dass sie
    /// jede Kennzahl verändern würden: Summen, Art, Historie, Basis, Status.
    @Test func analysisTakesOnlyEntriesOfItsOwnMetric() {
        func entries(_ metric: LoadMetric, _ loads: [(daysAgo: Int, load: Double, type: SessionType)]) -> [LoadEntry] {
            loads.map { LoadEntry(date: training(daysAgo: $0.daysAgo, load: nil).date, load: $0.load, type: $0.type, metric: metric) }
        }
        let heartRate = entries(.heartRate, [(0, 100, .training), (13, 100, .training)])
        let sessionRPE = entries(.sessionRPE, [(1, 720, .match), (27, 480, .friendly), (40, 900, .training)])
        let minutes = entries(.minutes, [(2, 60, .individual), (20, 90, .training)])
        let mixed = [sessionRPE[0], heartRate[0], minutes[0], sessionRPE[1], heartRate[1], sessionRPE[2], minutes[1]]

        for (metric, alone) in [(LoadMetric.heartRate, heartRate), (.sessionRPE, sessionRPE), (.minutes, minutes)] {
            let a = LoadAnalysis(entries: mixed, metric: metric, now: now, calendar: calendar)
            let b = LoadAnalysis(entries: alone, metric: metric, now: now, calendar: calendar)
            #expect(a.metric == metric)
            #expect(a.dailyLoads == b.dailyLoads, "\(metric)")
            #expect(a.acuteByType == b.acuteByType, "\(metric)")
            #expect(a.historyDays == b.historyDays, "\(metric)")
            #expect(a.baselineWeeks == b.baselineWeeks, "\(metric)")
            #expect(a.chronic == b.chronic, "\(metric)")
            #expect(a.ratio == b.ratio, "\(metric)")
            #expect(a.status == b.status, "\(metric)")
            #expect(a.explanation == b.explanation, "\(metric)")
        }
        // Und die Werte selbst: zwei gleich falsche Analysen wären sonst „gleich“.
        let hr = LoadAnalysis(entries: mixed, metric: .heartRate, now: now, calendar: calendar)
        #expect(hr.weeklyLoads == [0, 0, 100, 100])
        #expect(hr.acuteByType == [.training: 100])
        #expect(hr.historyDays == 14)
        #expect(hr.status == .normal)
        let rpe = LoadAnalysis(entries: mixed, metric: .sessionRPE, now: now, calendar: calendar)
        #expect(rpe.weeklyLoads == [480, 0, 0, 720])
        #expect(rpe.acuteByType == [.match: 720])
        #expect(rpe.historyDays == 41)
        #expect(rpe.chronic == 300)
        #expect(rpe.status == .high)
        let volume = LoadAnalysis(entries: mixed, metric: .minutes, now: now, calendar: calendar)
        #expect(volume.weeklyLoads == [0, 90, 0, 60])
        #expect(volume.acuteByType == [.individual: 60])
        #expect(volume.historyDays == 21)

        #expect(LoadAnalysis(entries: heartRate, metric: .sessionRPE, now: now, calendar: calendar).historyDays == 0)
        #expect(LoadAnalysis([], now: now, calendar: calendar).metric == .heartRate)
    }

    /// Session-RPE aus Einheiten + Bewertungen = RPE × Minuten der Einheit. Unbewertet ist eine Lücke, nie 0 (E5) –
    /// auch nicht für Historie und Basis. HF-Messung spielt hier keine Rolle, in der HF-Analyse nur sie.
    @Test func sessionRPEAnalysisUsesRatedTrainingsOnly() throws {
        let rated = training(daysAgo: 0, load: nil, type: .match) // ohne HF, 90 min
        let ratedOld = training(daysAgo: 13, load: 250) // mit HF, 90 min
        let unrated = training(daysAgo: 20, load: 300) // mit HF, ohne Bewertung → Lücke
        let noDuration = Training(id: UUID(), date: training(daysAgo: 27, load: nil).date, duration: 0, distance: 0, energy: 0,
                                  averageHR: nil, maxHR: nil, session: SessionMetadata()) // bewertet, 0 min → ungültig
        let deleted = training(daysAgo: 25, load: nil) // Bewertung zu einem Workout, das es nicht mehr gibt
        func rating(_ training: Training, _ rpe: Int) throws -> (UUID, TrainingFeedback) {
            (training.id, try #require(TrainingFeedback(workoutID: training.id, rpe: rpe, date: training.date, type: training.type)))
        }
        let ratings = try Dictionary(uniqueKeysWithValues: [rating(rated, 8), rating(ratedOld, 6), rating(noDuration, 9), rating(deleted, 10)])
        let trainings = [rated, ratedOld, unrated, noDuration]

        let a = LoadAnalysis(sessionRPE: trainings, ratings: ratings, now: now, calendar: calendar)
        #expect(a.metric == .sessionRPE)
        #expect(a.weeklyLoads == [0, 0, 540, 720]) // 6 × 90, 8 × 90
        #expect(a.acuteByType == [.match: 720])
        #expect(a.historyDays == 14) // unbewertet (Tag 20) oder 0 min (Tag 27) würden die Historie verlängern
        #expect(a.chronic == 630)
        #expect(a.status == .normal)
        #expect(LoadAnalysis(sessionRPE: trainings, ratings: [:], now: now, calendar: calendar).historyDays == 0)

        let heartRate = LoadAnalysis(trainings, now: now, calendar: calendar)
        #expect(heartRate.metric == .heartRate)
        #expect(heartRate.weeklyLoads == [0, 300, 250, 0]) // bewertet, aber ohne HF → nicht in der HF-Analyse
        #expect(heartRate.historyDays == 21)
    }
}

/// LoadEntry ist die Brücke von einer Einheit zu genau EINER Messgröße – seit 5.6 über `ActivitySession.load(_:)`,
/// mit Quelle und Einheit (Quelle + Methode = metric).
struct LoadEntryTests {
    private static let date = Date(timeIntervalSinceReferenceDate: 815_000_000)

    private func training(minutes: Double = 90, load: Double? = nil, type: SessionType = .training) -> Training {
        Training(id: UUID(), date: Self.date, duration: minutes * 60, distance: 8000, energy: 700, averageHR: nil, maxHR: nil,
                 session: SessionMetadata(type: type, load: load))
    }

    private func session(_ training: Training, rpe: Int? = nil) -> ActivitySession {
        var session = ActivitySession(training: training, rating: nil)
        // Direkt gesetzt statt über TrainingFeedback: so lässt sich auch eine ungültige RPE (0, 11) prüfen.
        session.rating = rpe.map { ActivitySession.Rating(rpe: $0, source: .watch) }
        return session
    }

    @Test func trimpTakesDateTypeAndLoadOfTheTraining() {
        let match = training(load: 287.5, type: .match)
        #expect(session(match).load(.heartRate)
            == LoadEntry(date: Self.date, load: 287.5, type: .match, metric: .heartRate, source: .playerPulse, sessionID: match.id))
    }

    /// Gemessene 0 ist ein Eintrag (zählt für die Historie), fehlende Messung keiner.
    @Test func trimpIsNilOnlyWithoutMeasurement() {
        #expect(session(training(load: 0)).load(.heartRate)?.load == 0)
        #expect(session(training(load: nil)).load(.heartRate) == nil)
    }

    /// Foster: RPE × Minuten, z. B. 8 × 90 = 720.
    @Test func sessionRPEIsRatingTimesDurationInMinutes() {
        let friendly = training(type: .friendly)
        #expect(session(friendly, rpe: 8).load(.sessionRPE)
            == LoadEntry(date: Self.date, load: 720, type: .friendly, metric: .sessionRPE, source: .playerPulse, sessionID: friendly.id))
        #expect(session(training(minutes: 45.5), rpe: 6).load(.sessionRPE)?.load == 273)
    }

    /// Spiel ohne Uhr: Minuten = eingegebene Dauer inkl. Aufwärmen (60), nicht die Einsatzminuten (90) → 8 × 60 (E6).
    /// Früher `LoadEntry.sessionRPE(_:rpe:minutes:)`; seit 5.6 ist die Dauer der Einheit selbst die eingegebene Dauer.
    @Test func explicitMinutesOverrideTheDuration() {
        let match = MatchRecord(date: Self.date, type: .match, minutesPlayed: 90, sessionMinutes: 60, rpe: 8)
        #expect(ActivitySession(match: match).load(.sessionRPE)
            == LoadEntry(date: Self.date, load: 480, type: .match, metric: .sessionRPE, source: .manual, sessionID: match.id))
    }

    @Test func sessionRPEAcceptsExactlyRatingsOneToTen() {
        #expect(session(training(), rpe: 1).load(.sessionRPE)?.load == 90)
        #expect(session(training(), rpe: 10).load(.sessionRPE)?.load == 900)
        for rpe in [nil, 0, 11, -1] as [Int?] {
            #expect(session(training(), rpe: rpe).load(.sessionRPE) == nil, "\(String(describing: rpe))")
        }
    }

    /// Ohne plausible Dauer (5 min … 6 h wie E23) keine Belastung – weder Session-RPE noch Minuten (nie 0, kein Absturz
    /// bei NaN/∞). Die Grenzen selbst gelten noch.
    @Test func sessionRPEWithoutPositiveMinutesIsNil() {
        let range = HistoricalWorkout.durationRange
        for minutes in [0, -5, .nan, .infinity, range.lowerBound / 60 - 0.1, range.upperBound / 60 + 0.1, 24 * 60 + 1] as [Double] {
            let unusable = session(training(minutes: minutes), rpe: 8)
            #expect(unusable.minutes == nil, "\(minutes)")
            #expect(unusable.load(.sessionRPE) == nil, "\(minutes)")
            #expect(unusable.load(.minutes) == nil, "\(minutes)")
        }
        for minutes in [range.lowerBound / 60, range.upperBound / 60] {
            #expect(session(training(minutes: minutes), rpe: 8).load(.sessionRPE)?.load == 8 * minutes)
            #expect(session(training(minutes: minutes)).load(.minutes)?.load == minutes)
        }
    }
}
