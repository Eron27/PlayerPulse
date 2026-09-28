import Foundation
import Testing
@testable import PlayerPulse

private let referenceDate = Date(timeIntervalSinceReferenceDate: 815_000_000)

private extension TrainingFeedback {
    /// Nur gültige Werte: Ein Test soll am Ergebnis scheitern, nicht am Aufbau.
    static func make(_ rpe: Int, id: UUID = UUID(), date: Date = referenceDate, type: SessionType = .training) throws -> TrainingFeedback {
        try #require(TrainingFeedback(workoutID: id, rpe: rpe, date: date, type: type))
    }
}

/// TrainingFeedback ist der Vertrag Watch → iPhone und das Format der Datei: Beides muss über App-Versionen hinweg lesbar bleiben.
struct TrainingFeedbackTests {
    private static let id = UUID(uuidString: "E621E1F8-C36C-495A-93FC-0C247A3E6E5F")!

    /// Wie von einer älteren oder neueren App-Version geschrieben.
    private func decode(_ fields: String) throws -> TrainingFeedback {
        let json = #"{"workoutID":"\#(Self.id.uuidString)","date":815000000,\#(fields)}"#
        return try JSONDecoder().decode(TrainingFeedback.self, from: Data(json.utf8))
    }

    @Test func rpeIsOnlyValidFromOneToTen() {
        #expect(TrainingFeedback.rpeRange == 1...10)
        for rpe in [1, 10] {
            #expect(TrainingFeedback(workoutID: UUID(), rpe: rpe, date: referenceDate, type: .training)?.rpe == rpe, "\(rpe)")
        }
        for rpe in [0, 11, -1] {
            #expect(TrainingFeedback(workoutID: UUID(), rpe: rpe, date: referenceDate, type: .training) == nil, "\(rpe)")
        }
    }

    /// Schlüssel = Property-Namen, Datum als Sekunden seit 2001, Art als Rohwert. Umbenennen macht gespeicherte Bewertungen unlesbar.
    @Test func encodesStableJSONFormat() throws {
        let feedback = try TrainingFeedback.make(8, id: Self.id, type: .match)
        let json = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(feedback)) as? [String: Any])
        #expect(Set(json.keys) == ["workoutID", "rpe", "date", "type"])
        #expect(json["workoutID"] as? String == Self.id.uuidString)
        #expect(json["rpe"] as? Int == 8)
        #expect(json["date"] as? Double == 815_000_000)
        #expect(json["type"] as? String == "match")
    }

    @Test func decodesJSONFromOtherAppVersions() throws {
        #expect(try decode(#""rpe":8,"type":"friendly""#) == TrainingFeedback.make(8, id: Self.id, type: .friendly))
        #expect(try decode(#""rpe":1,"type":"match""#).rpe == 1)
        #expect(try decode(#""rpe":10,"type":"match""#).rpe == 10)
    }

    /// Die Invariante 1–10 gilt auch für Daten von außen (Datei, Watch).
    @Test func decodingRejectsInvalidOrMissingRPE() {
        for rpe in ["0", "11", "-1"] {
            #expect(throws: (any Error).self, "rpe \(rpe)") { try decode(#""rpe":\#(rpe),"type":"match""#) }
        }
        #expect(throws: (any Error).self) { try decode(#""type":"match""#) }
    }

    /// Eine unbekannte Art (z. B. von einer neueren Watch-Version) wird Training – die Bewertung selbst bleibt erhalten.
    @Test func unknownOrMissingTypeFallsBackToTraining() throws {
        for type in ["", #","type":"tournament""#, #","type":"Match""#, #","type":"""#, #","type":null"#, #","type":5"#] {
            let decoded = try decode(#""rpe":8"# + type)
            #expect(decoded.type == .training, "\(type)")
            #expect(decoded.rpe == 8, "\(type)")
        }
    }

    /// Über WatchConnectivity gehen nur Property-List-Typen. Watch und iPhone können unterschiedliche App-Versionen haben → Schlüssel fix.
    @Test func userInfoRoundTripsEveryType() throws {
        for type in SessionType.allCases {
            let feedback = try TrainingFeedback.make(7, type: type)
            #expect(Array(feedback.userInfo.keys) == ["feedback"])
            let plist = try PropertyListSerialization.data(fromPropertyList: feedback.userInfo, format: .binary, options: 0)
            let transferred = try #require(try PropertyListSerialization.propertyList(from: plist, format: nil) as? [String: Any])
            #expect(TrainingFeedback(userInfo: transferred) == feedback, "\(type)")
        }
    }

    @Test func userInfoRejectsMissingOrBrokenPayload() throws {
        let valid = try #require(TrainingFeedback.make(7).userInfo["feedback"] as? Data)
        let invalidRPE = Data(#"{"workoutID":"\#(Self.id.uuidString)","rpe":11,"date":815000000,"type":"match"}"#.utf8)
        let broken: [[String: Any]] = [
            [:],
            ["Feedback": valid],
            ["feedback": String(decoding: valid, as: UTF8.self)],
            ["feedback": 7],
            ["feedback": Data()],
            ["feedback": Data("kaputt".utf8)],
            ["feedback": invalidRPE],
        ]
        for userInfo in broken {
            #expect(TrainingFeedback(userInfo: userInfo) == nil, "\(userInfo)")
        }
    }
}

/// Jeder Test bekommt ein eigenes, noch nicht angelegtes Verzeichnis – wie Application Support beim ersten Start.
@MainActor
final class FeedbackStoreTests {
    private let directory = FileManager.default.temporaryDirectory.appending(path: "FeedbackStoreTests-\(UUID().uuidString)")
    private var fileURL: URL { directory.appending(path: "feedback.json") }
    private var corruptURL: URL { directory.appending(path: "feedback.corrupt.json") }
    private let corruptBytes = Data(#"[{"workoutID":"kaputt"#.utf8)

    deinit {
        try? FileManager.default.removeItem(at: directory)
    }

    private func write(_ data: Data) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try data.write(to: fileURL)
    }

    @Test func missingFileMeansEmpty() {
        #expect(FeedbackStore(fileURL: fileURL).feedback.isEmpty)
    }

    /// Datei = JSON-Array; eine neue Store-Instanz (= App-Neustart) sieht dieselben Daten.
    @Test func savedFeedbackSurvivesRelaunch() throws {
        let first = try TrainingFeedback.make(4, type: .match)
        let second = try TrainingFeedback.make(9, date: referenceDate.addingTimeInterval(86_400), type: .individual)
        let store = FeedbackStore(fileURL: fileURL)
        store.save(first)
        store.save(second)

        let expected = [first.workoutID: first, second.workoutID: second]
        #expect(store.feedback == expected)
        #expect(FeedbackStore(fileURL: fileURL).feedback == expected)
        let file = try JSONSerialization.jsonObject(with: Data(contentsOf: fileURL)) as? [[String: Any]]
        #expect(file?.count == 2)
    }

    @Test func readsArrayFileFromEarlierVersion() throws {
        let a = UUID(), b = UUID()
        try write(Data(#"[{"workoutID":"\#(a)","rpe":3,"date":815000000,"type":"match"},{"workoutID":"\#(b)","rpe":9,"date":815086400}]"#.utf8))
        let store = FeedbackStore(fileURL: fileURL)
        #expect(try store.feedback[a] == TrainingFeedback.make(3, id: a, type: .match))
        #expect(try store.feedback[b] == TrainingFeedback.make(9, id: b, date: referenceDate.addingTimeInterval(86_400)))
        #expect(store.feedback.count == 2)
    }

    @Test func reratingSameWorkoutOverwrites() throws {
        let id = UUID()
        let store = FeedbackStore(fileURL: fileURL)
        store.save(try .make(5, id: id))
        store.save(try .make(8, id: id))

        #expect(store.feedback.count == 1)
        #expect(store.feedback[id]?.rpe == 8)
        let reloaded = FeedbackStore(fileURL: fileURL)
        #expect(reloaded.feedback.count == 1)
        #expect(reloaded.feedback[id]?.rpe == 8)
    }

    /// Schlüssel ist die Workout-ID, nicht der Tag: Zwei Einheiten an einem Tag sind zwei Bewertungen.
    @Test func twoTrainingsOnSameDayAreBothKept() throws {
        let morning = try TrainingFeedback.make(3)
        let evening = try TrainingFeedback.make(7, date: referenceDate.addingTimeInterval(8 * 3600))
        let store = FeedbackStore(fileURL: fileURL)
        store.save(morning)
        store.save(evening)

        let expected = [morning.workoutID: morning, evening.workoutID: evening]
        #expect(store.feedback == expected)
        #expect(FeedbackStore(fileURL: fileURL).feedback == expected)
    }

    /// Trainings ohne Bewertung (vor Phase 3.6 oder übersprungen) haben keinen Eintrag – die Historie zeigt dann nichts an.
    @Test func trainingWithoutFeedbackHasNoEntry() throws {
        let store = FeedbackStore(fileURL: fileURL)
        store.save(try .make(6))
        let old = Training(id: UUID(), date: referenceDate, duration: 5400, distance: 8000, energy: 700, averageHR: 150, maxHR: 180, session: SessionMetadata(load: 300))
        #expect(store.feedback[old.id] == nil)
    }

    /// Kaputte Datei wird nicht überschrieben, sondern beiseitegelegt – Daten bleiben für eine spätere Rettung erhalten.
    @Test func corruptFileIsMovedAsideAndStoreStartsEmpty() throws {
        try write(corruptBytes)
        let store = FeedbackStore(fileURL: fileURL)
        #expect(store.feedback.isEmpty)
        #expect(try Data(contentsOf: corruptURL) == corruptBytes)
    }

    @Test func savingAfterCorruptStartKeepsCorruptCopy() throws {
        try write(corruptBytes)
        let entry = try TrainingFeedback.make(5)
        FeedbackStore(fileURL: fileURL).save(entry)

        #expect(try Data(contentsOf: corruptURL) == corruptBytes)
        #expect(FeedbackStore(fileURL: fileURL).feedback == [entry.workoutID: entry])
    }

    /// Eine zweite kaputte Datei darf die erste Sicherung nicht verdrängen.
    @Test func secondCorruptFileKeepsEarlierBackup() throws {
        try write(corruptBytes)
        _ = FeedbackStore(fileURL: fileURL)
        let second = Data("kaputt 2".utf8)
        try write(second)
        #expect(FeedbackStore(fileURL: fileURL).feedback.isEmpty)

        #expect(try Data(contentsOf: corruptURL) == corruptBytes)
        let backups = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent != fileURL.lastPathComponent }
            .map { try Data(contentsOf: $0) }
        #expect(backups.contains(second))
    }

    /// Ein ungültiger Eintrag macht das ganze Array ungültig – kein stilles Verwerfen einzelner Bewertungen.
    @Test func invalidRPEInFileMarksWholeFileCorrupt() throws {
        let bytes = Data(#"[{"workoutID":"\#(UUID())","rpe":7,"date":815000000,"type":"match"},{"workoutID":"\#(UUID())","rpe":11,"date":815000000,"type":"match"}]"#.utf8)
        try write(bytes)
        #expect(FeedbackStore(fileURL: fileURL).feedback.isEmpty)
        #expect(try Data(contentsOf: corruptURL) == bytes)
    }
}

/// Fenster wie LoadAnalysis: Tag 0 (heute) bis 27 in Kalendertagen, Europe/Berlin.
struct FeedbackSummaryTests {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .iso8601)
        calendar.timeZone = TimeZone(identifier: "Europe/Berlin")!
        return calendar
    }

    /// Mittwoch 28.10.2026 12:00 MEZ, drei Tage nach der Zeitumstellung. Tag 27 = Do 01.10., Tag 28 = Mi 30.09. (MESZ).
    private var now: Date {
        calendar.date(from: DateComponents(year: 2026, month: 10, day: 28, hour: 12))!
    }

    private func feedback(daysAgo: Int, hour: Int = 10, rpe: Int) throws -> TrainingFeedback {
        let day = calendar.date(byAdding: .day, value: -daysAgo, to: now)!
        return try .make(rpe, date: calendar.date(bySettingHour: hour, minute: 0, second: 0, of: day)!)
    }

    @Test func noFeedbackHasNoAverage() {
        let summary = FeedbackSummary([], now: now, calendar: calendar)
        #expect(summary.recent.isEmpty)
        #expect(summary.average == nil)
    }

    /// Kalendertage statt 24-h-Blöcke: Tag 28 um 23 Uhr liegt nur 27,6 × 24 h zurück und fällt trotzdem heraus.
    @Test func windowIncludesDays0To27AndExcludesDay28AndFuture() throws {
        let today = try feedback(daysAgo: 0, rpe: 2)
        let day27 = try feedback(daysAgo: 27, hour: 0, rpe: 4)
        let day28 = try feedback(daysAgo: 28, hour: 23, rpe: 9)
        let tomorrow = try feedback(daysAgo: -1, rpe: 10)

        let summary = FeedbackSummary([tomorrow, today, day28, day27], now: now, calendar: calendar)
        #expect(summary.recent == [day27, today])
    }

    @Test func recentIsSortedOldestFirst() throws {
        let entries = [
            try feedback(daysAgo: 3, hour: 18, rpe: 5),
            try feedback(daysAgo: 20, rpe: 6),
            try feedback(daysAgo: 0, rpe: 7),
            try feedback(daysAgo: 3, hour: 8, rpe: 8),
        ]
        let summary = FeedbackSummary(entries, now: now, calendar: calendar)
        #expect(summary.recent.map(\.rpe) == [6, 8, 5, 7])
    }

    @Test func averageCoversOnlyRecent() throws {
        let entries = [
            try feedback(daysAgo: 1, rpe: 2),
            try feedback(daysAgo: 5, rpe: 5),
            try feedback(daysAgo: 30, rpe: 10),
            try feedback(daysAgo: -2, rpe: 10),
        ]
        #expect(FeedbackSummary(entries, now: now, calendar: calendar).average == 3.5)
    }

    /// Mehrere Einheiten an einem Tag zählen einzeln – kein Zusammenfassen pro Tag.
    @Test func severalRatingsOnSameDayAllCount() throws {
        let entries = [
            try feedback(daysAgo: 2, hour: 9, rpe: 3),
            try feedback(daysAgo: 2, hour: 14, rpe: 6),
            try feedback(daysAgo: 2, hour: 19, rpe: 10),
        ]
        let summary = FeedbackSummary(entries, now: now, calendar: calendar)
        #expect(summary.recent.count == 3)
        #expect(summary.average == 19.0 / 3)
    }
}
