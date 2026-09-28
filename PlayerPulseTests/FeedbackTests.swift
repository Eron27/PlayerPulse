import Foundation
import Testing
@testable import PlayerPulse

private let referenceDate = Date(timeIntervalSinceReferenceDate: 815_000_000)

private extension TrainingFeedback {
    /// Nur gültige Werte: Ein Test soll am Ergebnis scheitern, nicht am Aufbau.
    /// Ohne `ratedAt` bewertet zum Start der Einheit – so sieht eine Watch-Bewertung aus Phase 3.6 nach dem Laden aus.
    static func make(_ rpe: Int, id: UUID = UUID(), date: Date = referenceDate, type: SessionType = .training,
                     ratedAt: Date? = nil, source: Source = .watch) throws -> TrainingFeedback {
        try #require(TrainingFeedback(workoutID: id, rpe: rpe, date: date, type: type, ratedAt: ratedAt ?? date, source: source))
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
            #expect(TrainingFeedback(workoutID: UUID(), rpe: rpe, date: referenceDate, type: .training, source: .phone) == nil, "\(rpe)")
        }
    }

    /// So bewertet die Watch (WorkoutManager.rate): jetzt, auf der Watch.
    @Test func newFeedbackIsRatedNowOnWatchByDefault() throws {
        let before = Date.now
        let feedback = try #require(TrainingFeedback(workoutID: UUID(), rpe: 6, date: referenceDate, type: .match))
        #expect(feedback.source == .watch)
        #expect((before...Date.now).contains(feedback.ratedAt))
    }

    /// Schlüssel = Property-Namen, Datum als Sekunden seit 2001, Art/Quelle als Rohwert. Umbenennen macht gespeicherte Bewertungen unlesbar.
    @Test func encodesStableJSONFormat() throws {
        let feedback = try TrainingFeedback.make(8, id: Self.id, type: .match, ratedAt: referenceDate.addingTimeInterval(3600), source: .phone)
        let json = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(feedback)) as? [String: Any])
        #expect(Set(json.keys) == ["workoutID", "rpe", "date", "type", "ratedAt", "source"])
        #expect(json["workoutID"] as? String == Self.id.uuidString)
        #expect(json["rpe"] as? Int == 8)
        #expect(json["date"] as? Double == 815_000_000)
        #expect(json["type"] as? String == "match")
        #expect(json["ratedAt"] as? Double == 815_003_600)
        #expect(json["source"] as? String == "phone")

        let watch = try JSONSerialization.jsonObject(with: JSONEncoder().encode(TrainingFeedback.make(8))) as? [String: Any]
        #expect(watch?["source"] as? String == "watch")
    }

    @Test func decodesCurrentJSON() throws {
        let decoded = try decode(#""rpe":1,"type":"match","ratedAt":815003600,"source":"phone""#)
        #expect(try decoded == TrainingFeedback.make(1, id: Self.id, type: .match, ratedAt: referenceDate.addingTimeInterval(3600), source: .phone))
        #expect(try decode(#""rpe":10,"type":"friendly","ratedAt":815000000,"source":"watch""#).rpe == 10)
    }

    /// Phase 3.6 (Datei und Watch-Übertragung) kannte weder ratedAt noch source: bewertet zum Start der Einheit, auf der Watch.
    @Test func decodesPhase36JSONAsWatchRatingAtSessionStart() throws {
        let old = try decode(#""rpe":8,"type":"friendly""#)
        #expect(try old == TrainingFeedback.make(8, id: Self.id, type: .friendly))
        #expect(old.ratedAt == referenceDate)
        #expect(old.source == .watch)
    }

    /// Unbekannte Quelle (z. B. künftiges iPad) → Watch; die Bewertung selbst und ihr Zeitpunkt bleiben erhalten.
    @Test func unknownOrMissingSourceFallsBackToWatch() throws {
        for source in ["", #","source":"tablet""#, #","source":"Phone""#, #","source":"""#, #","source":null"#, #","source":5"#] {
            let decoded = try decode(#""rpe":8,"type":"match","ratedAt":815003600"# + source)
            #expect(decoded.source == .watch, "\(source)")
            #expect(decoded.rpe == 8, "\(source)")
            #expect(decoded.ratedAt == referenceDate.addingTimeInterval(3600), "\(source)")
        }
    }

    /// Die Invariante 1–10 gilt auch für Daten von außen (Datei, Watch).
    @Test func decodingRejectsInvalidOrMissingRPE() {
        for rpe in ["0", "11", "-1"] {
            #expect(throws: (any Error).self, "rpe \(rpe)") { try decode(#""rpe":\#(rpe),"type":"match""#) }
        }
        #expect(throws: (any Error).self) { try decode(#""type":"match""#) }
    }

    /// Ohne gültige Workout-ID lässt sich eine Bewertung keinem Training zuordnen → abgelehnt, nie mit erfundener ID übernommen.
    @Test func decodingRejectsMissingOrInvalidWorkoutID() {
        for id in ["", #""workoutID":"kaputt","#, #""workoutID":null,"#, #""workoutID":7,"#] {
            let json = #"{\#(id)"rpe":8,"date":815000000,"type":"match","ratedAt":815000000,"source":"phone"}"#
            #expect(throws: (any Error).self, "\(id)") { try JSONDecoder().decode(TrainingFeedback.self, from: Data(json.utf8)) }
        }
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
    /// ratedAt = jetzt (mit Sekundenbruchteilen): Die Übertragung muss exakt sein, sonst erkennt das iPhone Duplikate nicht als identisch.
    @Test func userInfoRoundTripsExactlyForEveryTypeAndSource() throws {
        for type in SessionType.allCases {
            for source in [TrainingFeedback.Source.watch, .phone] {
                let feedback = try TrainingFeedback.make(7, type: type, ratedAt: .now, source: source)
                #expect(Array(feedback.userInfo.keys) == ["feedback"])
                let plist = try PropertyListSerialization.data(fromPropertyList: feedback.userInfo, format: .binary, options: 0)
                let transferred = try #require(try PropertyListSerialization.propertyList(from: plist, format: nil) as? [String: Any])
                #expect(TrainingFeedback(userInfo: transferred) == feedback, "\(type) \(source)")
            }
        }
    }

    @Test func userInfoRejectsMissingOrBrokenPayload() throws {
        let valid = try #require(TrainingFeedback.make(7).userInfo["feedback"] as? Data)
        let invalidRPE = Data(#"{"workoutID":"\#(Self.id.uuidString)","rpe":11,"date":815000000,"type":"match"}"#.utf8)
        let noWorkoutID = Data(#"{"rpe":7,"date":815000000,"type":"match","ratedAt":815000000,"source":"watch"}"#.utf8)
        let broken: [[String: Any]] = [
            [:],
            ["Feedback": valid],
            ["feedback": String(decoding: valid, as: UTF8.self)],
            ["feedback": 7],
            ["feedback": Data()],
            ["feedback": Data("kaputt".utf8)],
            ["feedback": invalidRPE],
            ["feedback": noWorkoutID],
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
    /// Änderungsdatum, das ein erneutes Schreiben der Datei sichtbar macht.
    private let backdated = Date(timeIntervalSince1970: 1_000_000_000)

    deinit {
        try? FileManager.default.removeItem(at: directory)
    }

    private func write(_ data: Data) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try data.write(to: fileURL)
    }

    private func setFile(_ attributes: [FileAttributeKey: Any]) throws {
        try FileManager.default.setAttributes(attributes, ofItemAtPath: fileURL.path)
    }

    private func fileModificationDate() throws -> Date? {
        try FileManager.default.attributesOfItem(atPath: fileURL.path)[.modificationDate] as? Date
    }

    private func fileEntryCount() throws -> Int? {
        (try JSONSerialization.jsonObject(with: Data(contentsOf: fileURL)) as? [[String: Any]])?.count
    }

    @Test func missingFileMeansEmpty() {
        #expect(FeedbackStore(fileURL: fileURL).feedback.isEmpty)
    }

    /// Datei = JSON-Array; eine neue Store-Instanz (= App-Neustart) sieht dieselben Daten.
    @Test func savedFeedbackSurvivesRelaunch() throws {
        let first = try TrainingFeedback.make(4, type: .match)
        let second = try TrainingFeedback.make(9, date: referenceDate.addingTimeInterval(86_400), type: .individual,
                                               ratedAt: referenceDate.addingTimeInterval(90_000), source: .phone)
        let store = FeedbackStore(fileURL: fileURL)
        store.save(first)
        store.save(second)

        let expected = [first.workoutID: first, second.workoutID: second]
        #expect(store.feedback == expected)
        #expect(FeedbackStore(fileURL: fileURL).feedback == expected)
        #expect(try fileEntryCount() == 2)
    }

    @Test func readsArrayFileFromEarlierVersion() throws {
        let a = UUID(), b = UUID()
        try write(Data(#"[{"workoutID":"\#(a)","rpe":3,"date":815000000,"type":"match"},{"workoutID":"\#(b)","rpe":9,"date":815086400}]"#.utf8))
        let store = FeedbackStore(fileURL: fileURL)
        #expect(try store.feedback[a] == TrainingFeedback.make(3, id: a, type: .match))
        #expect(try store.feedback[b] == TrainingFeedback.make(9, id: b, date: referenceDate.addingTimeInterval(86_400)))
        #expect(store.feedback[b]?.ratedAt == referenceDate.addingTimeInterval(86_400))
        #expect(store.feedback[b]?.source == .watch)
        #expect(store.feedback.count == 2)
    }

    /// Trainings ohne Bewertung (vor Phase 3.6 oder übersprungen) haben keinen Eintrag – die Historie zeigt „Keine Einschätzung vorhanden“.
    @Test func trainingWithoutFeedbackHasNoEntry() throws {
        let store = FeedbackStore(fileURL: fileURL)
        store.save(try .make(6))
        let old = Training(id: UUID(), date: referenceDate, duration: 5400, distance: 8000, energy: 700, averageHR: 150, maxHR: 180, session: SessionMetadata(load: 300))
        #expect(store.feedback[old.id] == nil)
    }

    @Test func trainingWithFeedbackHasExactlyThatEntry() throws {
        let entry = try TrainingFeedback.make(6)
        let store = FeedbackStore(fileURL: fileURL)
        #expect(store.save(entry))
        #expect(store.feedback == [entry.workoutID: entry])
    }

    /// Nachträglich am iPhone bewertet: Einheit von gestern, Bewertung heute.
    @Test func lateRatingFromPhoneIsStored() throws {
        let entry = try TrainingFeedback.make(7, ratedAt: referenceDate.addingTimeInterval(86_400), source: .phone)
        #expect(FeedbackStore(fileURL: fileURL).save(entry))
        #expect(FeedbackStore(fileURL: fileURL).feedback == [entry.workoutID: entry])
    }

    /// Ausdrückliche Änderung (neuere Bewertung) ersetzt die Watch-Bewertung – ein Eintrag, kein Duplikat.
    @Test func newerRatingReplacesOlderOne() throws {
        let id = UUID()
        let watch = try TrainingFeedback.make(5, id: id)
        let changed = try TrainingFeedback.make(8, id: id, ratedAt: referenceDate.addingTimeInterval(3600), source: .phone)
        let store = FeedbackStore(fileURL: fileURL)
        store.save(watch)
        #expect(store.save(changed))

        #expect(store.feedback == [id: changed])
        #expect(FeedbackStore(fileURL: fileURL).feedback == [id: changed])
        #expect(try fileEntryCount() == 1)
    }

    /// Verspätete Watch-Übertragung nach einer iPhone-Änderung: Die ältere Bewertung darf die Änderung nicht zurückdrehen.
    @Test func staleRatingIsIgnored() throws {
        let id = UUID()
        let changed = try TrainingFeedback.make(8, id: id, ratedAt: referenceDate.addingTimeInterval(3600), source: .phone)
        let lateWatch = try TrainingFeedback.make(5, id: id)
        let store = FeedbackStore(fileURL: fileURL)
        store.save(changed)
        try setFile([.modificationDate: backdated])

        #expect(!store.save(lateWatch))
        #expect(!FeedbackStore(fileURL: fileURL).save(lateWatch)) // auch nach einem Neustart
        #expect(store.feedback == [id: changed])
        #expect(try fileModificationDate() == backdated)
        #expect(FeedbackStore(fileURL: fileURL).feedback == [id: changed])
    }

    /// Regel „gleich alt, aber anders → überschreiben“: Nur echte Duplikate werden verworfen.
    @Test func sameRatedAtWithDifferentRPEOverwrites() throws {
        let id = UUID()
        let first = try TrainingFeedback.make(5, id: id)
        let second = try TrainingFeedback.make(6, id: id)
        let store = FeedbackStore(fileURL: fileURL)
        store.save(first)
        #expect(store.save(second))
        #expect(FeedbackStore(fileURL: fileURL).feedback == [id: second])
    }

    /// Doppelte Übertragung (WatchConnectivity stellt mindestens einmal zu): nichts ändern, Datei nicht neu schreiben.
    @Test func duplicateDeliveryChangesNothing() throws {
        let entry = try TrainingFeedback.make(6, ratedAt: .now)
        let redelivered = try #require(TrainingFeedback(userInfo: entry.userInfo))
        let store = FeedbackStore(fileURL: fileURL)
        #expect(store.save(entry))
        let bytes = try Data(contentsOf: fileURL)
        try setFile([.modificationDate: backdated])

        #expect(!store.save(redelivered))
        #expect(!FeedbackStore(fileURL: fileURL).save(redelivered)) // erneut zugestellt nach Neustart
        #expect(try Data(contentsOf: fileURL) == bytes)
        #expect(try fileModificationDate() == backdated)
        #expect(FeedbackStore(fileURL: fileURL).feedback == [entry.workoutID: entry])
    }

    /// Schlüssel ist die Workout-ID, nicht der Tag: Zwei Einheiten an einem Tag sind zwei Bewertungen.
    @Test func twoTrainingsOnSameDayAreBothKept() throws {
        let morning = try TrainingFeedback.make(3)
        let evening = try TrainingFeedback.make(7, date: referenceDate.addingTimeInterval(8 * 3600))
        let store = FeedbackStore(fileURL: fileURL)
        #expect(store.save(morning))
        #expect(store.save(evening))

        let expected = [morning.workoutID: morning, evening.workoutID: evening]
        #expect(store.feedback == expected)
        #expect(FeedbackStore(fileURL: fileURL).feedback == expected)
    }

    /// Datei vorhanden, aber (noch) nicht lesbar, z. B. vor dem ersten Entsperren: nie überschreiben.
    /// Sobald sie wieder lesbar ist, führt das nächste save Datei und Speicher nach der Konfliktregel zusammen.
    @Test func unreadableFileIsLeftUntouchedAndMergedOnceReadable() throws {
        let later = referenceDate.addingTimeInterval(3600)
        let changedInFile = try TrainingFeedback.make(8, ratedAt: later, source: .phone)
        let onlyInFile = try TrainingFeedback.make(4)
        let olderInFile = try TrainingFeedback.make(3)
        let original = FeedbackStore(fileURL: fileURL)
        for entry in [changedInFile, onlyInFile, olderInFile] { original.save(entry) }
        let bytes = try Data(contentsOf: fileURL)

        try setFile([.posixPermissions: 0o000])
        defer { try? setFile([.posixPermissions: 0o644]) }
        let store = FeedbackStore(fileURL: fileURL)
        #expect(store.feedback.isEmpty)
        let lateWatch = try TrainingFeedback.make(5, id: changedInFile.workoutID)                            // älter als die Datei
        let newerThanFile = try TrainingFeedback.make(9, id: olderInFile.workoutID, ratedAt: later, source: .phone) // neuer als die Datei
        store.save(lateWatch)
        store.save(newerThanFile)
        #expect(store.feedback[newerThanFile.workoutID] == newerThanFile) // die Anzeige zeigt die Eingabe sofort
        try setFile([.posixPermissions: 0o644])
        #expect(try Data(contentsOf: fileURL) == bytes)

        let fresh = try TrainingFeedback.make(6)
        #expect(store.save(fresh))
        let expected = [
            changedInFile.workoutID: changedInFile,
            onlyInFile.workoutID: onlyInFile,
            newerThanFile.workoutID: newerThanFile,
            fresh.workoutID: fresh,
        ]
        #expect(store.feedback == expected)
        #expect(FeedbackStore(fileURL: fileURL).feedback == expected)
    }

    /// Spec „erst wenn lesbar, wird geschrieben“: Was während der Sperre gespeichert wurde, muss beim ersten save nach der
    /// Sperre auf die Platte – auch wenn dieses save selbst nichts ändert (z. B. erneut zugestelltes Duplikat).
    /// Sonst liegt die Bewertung nur im Speicher, obwohl die Watch sie schon als zugestellt abgehakt hat.
    @Test func ratingSavedWhileLockedIsWrittenByNextSaveEvenIfThatIsADuplicate() throws {
        let inFile = try TrainingFeedback.make(4)
        FeedbackStore(fileURL: fileURL).save(inFile)

        try setFile([.posixPermissions: 0o000])
        defer { try? setFile([.posixPermissions: 0o644]) }
        let store = FeedbackStore(fileURL: fileURL)
        let whileLocked = try TrainingFeedback.make(7)
        store.save(whileLocked)
        try setFile([.posixPermissions: 0o644])

        store.save(inFile) // Duplikat – ändert nichts, liest die Datei aber wieder ein
        #expect(FeedbackStore(fileURL: fileURL).feedback == [inFile.workoutID: inFile, whileLocked.workoutID: whileLocked])
    }

    /// Beim Öffnen der App (flush): Was während der Sperre gespeichert wurde, landet zusammengeführt auf der Platte –
    /// aber erst, wenn die Datei wieder lesbar ist.
    @Test func flushWritesRatingsSavedWhileLockedOnceReadable() throws {
        let inFile = try TrainingFeedback.make(4)
        FeedbackStore(fileURL: fileURL).save(inFile)
        let bytes = try Data(contentsOf: fileURL)

        try setFile([.posixPermissions: 0o000])
        defer { try? setFile([.posixPermissions: 0o644]) }
        let store = FeedbackStore(fileURL: fileURL)
        let whileLocked = try TrainingFeedback.make(7)
        store.save(whileLocked)
        store.flush() // noch gesperrt
        try setFile([.posixPermissions: 0o644])
        #expect(try Data(contentsOf: fileURL) == bytes)

        store.flush()
        let expected = [inFile.workoutID: inFile, whileLocked.workoutID: whileLocked]
        #expect(store.feedback == expected)
        #expect(FeedbackStore(fileURL: fileURL).feedback == expected)
    }

    /// Nichts ausstehend: flush bei jedem Öffnen der App schreibt die Datei nicht neu.
    @Test func flushWithoutUnsavedChangesLeavesFileAlone() throws {
        let store = FeedbackStore(fileURL: fileURL)
        store.save(try .make(6))
        try setFile([.modificationDate: backdated])
        store.flush()
        #expect(try fileModificationDate() == backdated)
    }

    // MARK: Löschen (Phase 5.5, nur als ausdrückliche Nutzeraktion)

    /// Einheit gelöscht → nur ihre Bewertung verschwindet, auch nach einem Neustart; alle anderen bleiben.
    @Test func deleteRemovesOnlyThatRatingAndPersists() throws {
        let removed = try TrainingFeedback.make(8)
        let kept = try TrainingFeedback.make(5, date: referenceDate.addingTimeInterval(86_400))
        let store = FeedbackStore(fileURL: fileURL)
        store.save(removed)
        store.save(kept)

        store.delete(removed.workoutID)
        #expect(store.feedback == [kept.workoutID: kept])
        #expect(FeedbackStore(fileURL: fileURL).feedback == [kept.workoutID: kept])
        #expect(try fileEntryCount() == 1)
    }

    /// Unbekannte ID: nichts ändern, Datei nicht neu schreiben.
    @Test func deletingUnknownRatingLeavesFileAlone() throws {
        let entry = try TrainingFeedback.make(6)
        let store = FeedbackStore(fileURL: fileURL)
        store.save(entry)
        try setFile([.modificationDate: backdated])

        store.delete(UUID())
        #expect(store.feedback == [entry.workoutID: entry])
        #expect(try fileModificationDate() == backdated)
    }

    /// Gestartet, während die Datei gesperrt war (Speicher leer), gelöscht nach dem Entsperren: erst einlesen, dann löschen –
    /// sonst bliebe die Bewertung in der Datei und käme beim nächsten Start zurück. Die übrigen gehen nicht verloren.
    @Test func deleteAfterLockedStartReadsFileFirst() throws {
        let removed = try TrainingFeedback.make(8)
        let kept = try TrainingFeedback.make(5)
        let original = FeedbackStore(fileURL: fileURL)
        original.save(removed)
        original.save(kept)

        try setFile([.posixPermissions: 0o000])
        defer { try? setFile([.posixPermissions: 0o644]) }
        let store = FeedbackStore(fileURL: fileURL)
        #expect(store.feedback.isEmpty)
        try setFile([.posixPermissions: 0o644])

        store.delete(removed.workoutID)
        #expect(store.feedback == [kept.workoutID: kept])
        #expect(FeedbackStore(fileURL: fileURL).feedback == [kept.workoutID: kept])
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

    /// Ein ungültiger Eintrag (RPE außerhalb, fehlende Workout-ID) macht das ganze Array ungültig – kein stilles Verwerfen einzelner Bewertungen.
    @Test func invalidEntryInFileMarksWholeFileCorrupt() throws {
        let valid = #"{"workoutID":"\#(UUID())","rpe":7,"date":815000000,"type":"match"}"#
        for invalid in [#"{"workoutID":"\#(UUID())","rpe":11,"date":815000000,"type":"match"}"#,
                        #"{"rpe":7,"date":815000000,"type":"match","ratedAt":815000000,"source":"phone"}"#] {
            try? FileManager.default.removeItem(at: corruptURL)
            let bytes = Data("[\(valid),\(invalid)]".utf8)
            try write(bytes)
            #expect(FeedbackStore(fileURL: fileURL).feedback.isEmpty, "\(invalid)")
            #expect(try Data(contentsOf: corruptURL) == bytes, "\(invalid)")
        }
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
