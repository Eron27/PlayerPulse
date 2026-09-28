import Foundation
import Testing
@testable import PlayerPulse

/// Phase 3.8 – das Datenfundament. Jede Einheit wird hier so gebaut wie im TrainingStore:
/// aus rohen HealthKit-Metadaten (NSString/NSNumber) über SessionMetadata(healthKit:).
struct FoundationTests {
    private typealias Key = PlayerPulseMetadata

    private static var calendar: Calendar {
        var calendar = Calendar(identifier: .iso8601)
        calendar.timeZone = TimeZone(identifier: "Europe/Berlin")!
        return calendar
    }

    /// Mittwoch 28.10.2026 12:00 MEZ – wie in LoadAnalysisTests.
    private static var now: Date {
        calendar.date(from: DateComponents(year: 2026, month: 10, day: 28, hour: 12))!
    }

    /// Wie aus HealthKit gelesen: Werte als NSString/NSNumber.
    private static func healthKit(_ metadata: [String: Any]) throws -> [String: Any] {
        let data = try PropertyListSerialization.data(fromPropertyList: metadata, format: .binary, options: 0)
        return try #require(try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
    }

    private static func training(daysAgo: Int = 0, minutes: Double = 90, metadata: [String: Any]?) -> Training {
        let date = calendar.date(byAdding: .day, value: -daysAgo, to: calendar.date(bySettingHour: 10, minute: 0, second: 0, of: now)!)!
        return Training(id: UUID(), date: date, duration: minutes * 60, distance: 8000, energy: 700, averageHR: nil, maxHR: nil,
                        session: SessionMetadata(healthKit: metadata))
    }

    private static func measured(_ load: Double, daysAgo: Int = 0, type: SessionType = .training) -> Training {
        training(daysAgo: daysAgo, metadata: [Key.sessionType: type.rawValue, Key.load: NSNumber(value: load)])
    }

    // MARK: 1. Alte Trainingsdaten bleiben kompatibel

    /// Phase 1–3: nur Titel und Belastung, keine Art. Die Belastung zählt weiter – auch eine damals gemessene 0.
    @Test func phase1to3WorkoutsKeepTheirLoad() throws {
        let old = Self.training(metadata: try Self.healthKit(["PlayerPulseTitle": "Dienstagstraining", "PlayerPulseLoad": 312.0]))
        #expect(old.type == .training)
        #expect(old.load == 312)
        #expect(LoadAnalysis([old], now: Self.now, calendar: Self.calendar).acute == 312)

        let oldZero = Self.training(daysAgo: 13, metadata: try Self.healthKit(["PlayerPulseTitle": "Regeneration", "PlayerPulseLoad": 0]))
        #expect(oldZero.load == 0)
        #expect(LoadAnalysis([oldZero], now: Self.now, calendar: Self.calendar).historyDays == 14)
    }

    /// Phase 3.5: Art + Belastung, dazu evtl. die entfernten Schlüssel und Apples eigene. Fremdes wird ignoriert,
    /// nicht mitgeschleppt – und bricht nichts.
    @Test func phase35WorkoutsWithRemovedAndForeignKeysStillDecode() throws {
        let metadata = try Self.healthKit([
            Key.sessionType: "match", Key.load: 287.5,
            "PlayerPulseOpponent": "FC Musterstadt", "PlayerPulsePosition": "Linksverteidiger", "PlayerPulseNotes": "Knie zwickt",
            "HKTimeZone": "Europe/Berlin", "HKIndoorWorkout": false, "HKExternalUUID": "abc-123",
        ])
        let session = SessionMetadata(healthKit: metadata)
        #expect(session == SessionMetadata(type: .match, load: 287.5))
        #expect(Set(session.healthKitMetadata.keys) == [Key.sessionType, Key.load])
    }

    // MARK: 2. Neue Trainingsarten lassen sich ergänzen
    // Rohwerte und Reihenfolge der bestehenden Arten: SessionMetadataTests.sessionTypesAreStableAndLabelled.

    /// Eine Art aus einer neueren App-Version wird hier Training – die Belastung geht dabei nicht verloren.
    @Test func unknownTypeFromNewerVersionKeepsItsLoad() throws {
        let future = Self.training(metadata: try Self.healthKit([Key.sessionType: "tournament", Key.load: 200]))
        #expect(future.type == .training)
        #expect(ActivitySession(training: future, rating: nil).kind == .teamTraining)
        #expect(ActivitySession(training: future, rating: nil).load(.heartRate)
            == LoadEntry(date: future.date, load: 200, type: .training, metric: .heartRate, source: .playerPulse, sessionID: future.id))
        #expect(LoadAnalysis([future], now: Self.now, calendar: Self.calendar).acuteByType == [.training: 200])
    }

    /// Läuft über allCases: Eine neu angehängte Art ist automatisch mitgeprüft.
    @Test func everyTypeKeepsItsOwnShareInBothMetrics() {
        let trainings = SessionType.allCases.enumerated().map { index, type in Self.measured(Double(1 << index), type: type) }
        let analysis = LoadAnalysis(trainings, now: Self.now, calendar: Self.calendar)
        for (index, type) in SessionType.allCases.enumerated() {
            #expect(analysis.acuteByType[type] == Double(1 << index), "\(type)")
        }
        #expect(analysis.acuteByType.values.reduce(0, +) == analysis.acute)

        for training in trainings {
            let session = ActivitySession(training: training, rating: .rating(training.id, 5, date: training.date, type: training.type))
            #expect(session.load(.heartRate)?.type == training.type)
            #expect(session.load(.sessionRPE)?.type == training.type)
            #expect(session.load(.minutes)?.type == training.type)
        }
    }

    // MARK: 3. Fehlende Metadaten verursachen keinen Fehler

    @Test func missingMetadataMeansTrainingWithoutLoad() {
        for metadata in [nil, [:]] as [[String: Any]?] {
            let training = Self.training(metadata: metadata)
            #expect(training.type == .training)
            #expect(training.load == nil)
            let session = ActivitySession(training: training, rating: nil)
            #expect(session.load(.heartRate) == nil)
            #expect(session.heartRate?.load == nil)
            #expect(session.kind == .teamTraining)
        }
    }

    /// Nur Einheiten ohne HF-Messung: dieselbe Analyse wie ganz ohne Einheiten – kein Status, keine Historie.
    @Test func analysisOfTrainingsWithoutLoadIsEmpty() {
        let unmeasured = stride(from: 0, through: 30, by: 2).map { Self.training(daysAgo: $0, metadata: [Key.sessionType: "match"]) }
        let a = LoadAnalysis(unmeasured, now: Self.now, calendar: Self.calendar)
        #expect(a.dailyLoads == Array(repeating: 0, count: 28))
        #expect(a.acuteByType.isEmpty)
        #expect(a.historyDays == 0)
        #expect(a.baselineWeeks == 0)
        #expect(a.ratio == nil)
        #expect(a.change == nil)
        #expect(a.status == nil)
        #expect(a.explanation == LoadAnalysis([], now: Self.now, calendar: Self.calendar).explanation)
    }

    /// „Diese Woche“ zählt Minuten JEDER Einheit – ohne PlayerPulse-Metadaten, ohne HF, aus jeder Quelle.
    /// Seit 5.6 kommt die PlayerPulse-Einheit (wie in der App) live als Training, die anderen aus der Historie.
    @Test func weekSummaryCountsMinutesOfEveryWorkout() {
        let today = Self.calendar.date(bySettingHour: 10, minute: 0, second: 0, of: Self.now)!
        let own = Training(id: UUID(), date: today, duration: 45 * 60, distance: 0, energy: 0, averageHR: nil, maxHR: nil,
                           session: SessionMetadata(healthKit: nil))
        let workouts = ([.appleWatch, .other] as [HistoricalWorkout.Source]).enumerated().map { index, source in
            HistoricalWorkout(start: today.addingTimeInterval(-Double(index + 1) * 86_400), duration: 45 * 60,
                              sport: .running, activityName: "x", source: source)!
        }
        let sessions = merged([own], history: workouts)
        #expect(sessions.map(\.source) == [.otherApp, .appleWatch, .playerPulse])
        let week = WeekSummary(sessions: sessions, now: Self.now, calendar: Self.calendar)
        #expect(week.sessions == 3)
        #expect(week.duration == 3 * 45 * 60)
        #expect(week.days.map(\.minutes) == [45, 45, 45, 0, 0, 0, 0]) // Mo 26.10. … So 01.11., heute = Mi
    }

    /// „–“ heißt nicht gemessen, „0“ heißt gemessen und leicht.
    @Test func displayDistinguishesNotMeasuredFromZero() {
        #expect(Format.load(nil) == "–")
        #expect(Format.load(0) == "0")
        #expect(Format.load(312.4) == "312")
    }

    // MARK: 4. Externe Workouts ohne PlayerPulse-Daten

    /// Ohne HF-Belastung zählt das Workout in der HF-Analyse gar nicht: weder als 0 noch als Beginn der Historie.
    /// Als 0 gezählt ergäbe es hier 21 Tage Historie und den Status „Hohe Belastung“.
    @Test func externalWorkoutIsLeftOutOfHeartRateAnalysis() {
        let external = Self.training(daysAgo: 20, metadata: ["HKExternalUUID": "abc-123"])
        #expect(external.load == nil)

        let a = LoadAnalysis([external, Self.measured(100)], now: Self.now, calendar: Self.calendar)
        #expect(a.dailyLoads.reduce(0, +) == 100)
        #expect(a.historyDays == 1)
        #expect(a.baselineWeeks == 0)
        #expect(a.status == nil)
    }

    /// Bewertbar ist es trotzdem: Session-RPE braucht nur Bewertung und Dauer. Beide Analysen bleiben getrennt.
    @Test func externalWorkoutCanStillGetSessionRPE() {
        let external = Self.training(daysAgo: 1, minutes: 60, metadata: [:])
        let watch = Self.measured(250)
        let ratings = [external.id: 7, watch.id: 8]

        let sessions = [external, watch].map { ActivitySession(training: $0, rating: .rating($0.id, ratings[$0.id]!, date: $0.date)) }
        #expect(sessions[0].load(.sessionRPE)
            == LoadEntry(date: external.date, load: 420, type: .training, metric: .sessionRPE, source: .playerPulse, sessionID: external.id))

        let rpe = LoadAnalysis(sessions: sessions, metric: .sessionRPE, now: Self.now, calendar: Self.calendar)
        #expect(rpe.acute == 420 + 720)
        #expect(rpe.historyDays == 2)

        let heartRate = LoadAnalysis([external, watch], now: Self.now, calendar: Self.calendar)
        #expect(heartRate.acute == 250)
        #expect(heartRate.historyDays == 1)
    }
}
