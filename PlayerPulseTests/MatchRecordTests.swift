import Foundation
import Testing
@testable import PlayerPulse

// Wie RecoveryTests: Mittwoch 28.10.2026 12:00 MEZ, drei Tage nach der Zeitumstellung. „Tag d“ = d Tage vor heute.
// Bereiche kommen aus den Konstanten des Typs – die fachliche Prüfung darf sie noch verschieben.

private let berlin: Calendar = {
    var calendar = Calendar(identifier: .iso8601)
    calendar.timeZone = TimeZone(identifier: "Europe/Berlin")!
    return calendar
}()

private let now = berlin.date(from: DateComponents(year: 2026, month: 10, day: 28, hour: 12))!

private func day(_ daysAgo: Int, _ hour: Int = 15) -> Date {
    berlin.date(bySettingHour: hour, minute: 0, second: 0, of: berlin.date(byAdding: .day, value: -daysAgo, to: now)!)!
}

private func analysis(_ matches: [MatchRecord], trainings: [Training] = [], ratings: [UUID: TrainingFeedback] = [:]) -> LoadAnalysis {
    LoadAnalysis(sessionRPE: trainings, ratings: ratings, matches: matches, now: now, calendar: berlin)
}

private extension MatchRecord {
    /// Früher `MatchRecord.sessionRPE`; seit 5.6 die Session-RPE der Einheit „Spiel ohne Uhr“ (E29).
    var sessionRPE: LoadEntry? { ActivitySession(match: self).load(.sessionRPE) }
}

// MARK: - Datensatz

struct MatchRecordTests {
    @Test func resultFollowsFinalScore() {
        func result(_ team: Int?, _ conceded: Int?) -> MatchRecord.Result? {
            MatchRecord(date: day(0), teamGoals: team, goalsConceded: conceded).result
        }
        #expect(result(2, 1) == .win)
        #expect(result(1, 1) == .draw)
        #expect(result(0, 0) == .draw)
        #expect(result(0, 3) == .loss)
        #expect(result(nil, 1) == nil)
        #expect(result(2, nil) == nil)
        #expect(result(nil, nil) == nil)
        #expect([MatchRecord.Result.win, .draw, .loss].map(\.title) == ["Sieg", "Unentschieden", "Niederlage"])
    }

    /// Grenzen der Bereiche gelten, eins daneben wird nil – nie geklemmt. Texte getrimmt, leer → nil.
    @Test func sanitizedDropsOutOfRangeValuesAndTrimsText() {
        let id = UUID(), workout = UUID()
        let lower = MatchRecord(id: id, date: day(0), type: .friendly, opponent: "  FC Test \n", position: "   ",
                                minutesPlayed: MatchRecord.minutesRange.lowerBound, sessionMinutes: MatchRecord.sessionMinutesRange.lowerBound,
                                role: .bench, goals: MatchRecord.playerStatRange.lowerBound, assists: MatchRecord.playerStatRange.lowerBound,
                                teamGoals: MatchRecord.scoreRange.lowerBound, goalsConceded: MatchRecord.scoreRange.lowerBound,
                                rpe: TrainingFeedback.rpeRange.lowerBound, notes: "\tgut gespielt ", workoutID: workout).sanitized
        #expect(lower.id == id && lower.date == day(0) && lower.role == .bench && lower.workoutID == workout && lower.type == .friendly)
        #expect(lower.opponent == "FC Test")
        #expect(lower.position == nil)
        #expect(lower.notes == "gut gespielt")
        #expect(lower.minutesPlayed == MatchRecord.minutesRange.lowerBound)
        #expect(lower.sessionMinutes == MatchRecord.sessionMinutesRange.lowerBound)
        #expect([lower.goals, lower.assists] == [MatchRecord.playerStatRange.lowerBound, MatchRecord.playerStatRange.lowerBound])
        #expect([lower.teamGoals, lower.goalsConceded] == [MatchRecord.scoreRange.lowerBound, MatchRecord.scoreRange.lowerBound])
        #expect(lower.rpe == TrainingFeedback.rpeRange.lowerBound)

        let upper = MatchRecord(date: day(0), minutesPlayed: MatchRecord.minutesRange.upperBound,
                                sessionMinutes: MatchRecord.sessionMinutesRange.upperBound, goals: MatchRecord.playerStatRange.upperBound,
                                assists: MatchRecord.playerStatRange.upperBound, teamGoals: MatchRecord.scoreRange.upperBound,
                                goalsConceded: MatchRecord.scoreRange.upperBound, rpe: TrainingFeedback.rpeRange.upperBound)
        #expect(upper.sanitized == upper)

        for delta in [-1, 1] {
            func outside(_ range: ClosedRange<Int>) -> Int { delta < 0 ? range.lowerBound - 1 : range.upperBound + 1 }
            let invalid = MatchRecord(date: day(0), minutesPlayed: outside(MatchRecord.minutesRange),
                                      sessionMinutes: outside(MatchRecord.sessionMinutesRange), goals: outside(MatchRecord.playerStatRange),
                                      assists: outside(MatchRecord.playerStatRange), teamGoals: outside(MatchRecord.scoreRange),
                                      goalsConceded: outside(MatchRecord.scoreRange), rpe: outside(TrainingFeedback.rpeRange)).sanitized
            #expect(invalid == MatchRecord(id: invalid.id, date: day(0)), "\(delta)")
        }
    }

    /// Nur Spiel und Testspiel; nil bleibt nil (= Spiel).
    @Test func sanitizedTypeIsMatchOrFriendly() {
        #expect(MatchRecord(date: day(0), type: .match).sanitized.type == .match)
        #expect(MatchRecord(date: day(0), type: .friendly).sanitized.type == .friendly)
        #expect(MatchRecord(date: day(0), type: .training).sanitized.type == nil)
        #expect(MatchRecord(date: day(0), type: .individual).sanitized.type == nil)
        #expect(MatchRecord(date: day(0)).sanitized.type == nil)
    }

    /// Session-RPE = RPE × Dauer inkl. Aufwärmen, Datum = Anstoß, Art Spiel (bzw. Testspiel).
    @Test func sessionRPEIsRatingTimesSessionMinutes() throws {
        let match = MatchRecord(date: day(2), minutesPlayed: 90, sessionMinutes: 110, rpe: 8)
        let entry = try #require(match.sessionRPE)
        #expect(entry == LoadEntry(date: day(2), load: 880, type: .match, metric: .sessionRPE, source: .manual, sessionID: match.id))
        #expect(MatchRecord(date: day(2), type: .friendly, sessionMinutes: 100, rpe: 6).sessionRPE?.type == .friendly)
        #expect(MatchRecord(date: day(2), type: .training, sessionMinutes: 100, rpe: 6).sessionRPE?.type == .match)
    }

    /// Einsatzminuten sind Matchanalyse, nicht Belastung: gleiche Dauer → gleiche Last, egal wie lange gespielt.
    @Test func minutesPlayedDoNotChangeLoad() throws {
        let full = try #require(MatchRecord(date: day(0), minutesPlayed: 90, sessionMinutes: 100, rpe: 7).sessionRPE)
        let sub = try #require(MatchRecord(date: day(0), minutesPlayed: 15, sessionMinutes: 100, rpe: 7).sessionRPE)
        let unused = try #require(MatchRecord(date: day(0), minutesPlayed: 0, sessionMinutes: 100, rpe: 7).sessionRPE)
        #expect(full.load == sub.load && sub.load == unused.load)
        let longer = try #require(MatchRecord(date: day(0), sessionMinutes: 120, rpe: 7).sessionRPE)
        #expect(longer.load == full.load * 1.2)
    }

    /// Fehlende oder ungültige Angaben → keine Belastung (Lücke, nie 0) – ohne Absturz.
    @Test func missingOrInvalidFieldsGiveNoLoad() {
        let invalid: [MatchRecord] = [
            MatchRecord(date: day(0)),
            MatchRecord(date: day(0), minutesPlayed: 90, rpe: 7), // ohne Dauer: keine Ersatzrechnung aus Einsatzminuten
            MatchRecord(date: day(0), sessionMinutes: 100),
            MatchRecord(date: day(0), sessionMinutes: 100, rpe: 0),
            MatchRecord(date: day(0), sessionMinutes: 100, rpe: 11),
            MatchRecord(date: day(0), sessionMinutes: 0, rpe: 7),
            MatchRecord(date: day(0), sessionMinutes: -30, rpe: 7),
            MatchRecord(date: day(0), sessionMinutes: MatchRecord.sessionMinutesRange.upperBound + 1, rpe: 7),
            MatchRecord(date: day(0), sessionMinutes: Int.max, rpe: Int.max),
        ]
        for match in invalid {
            #expect(match.sessionRPE == nil, "\(match)")
            #expect(match.result == nil)
        }
    }

    /// Mit Watch aufgezeichnet (workoutID) → Belastung kommt vom Workout (Dauer 60 min, eigene RPE 6), der Datensatz liefert
    /// keine eigene Einheit. Seit 5.6 im merge; die Spiel-RPE zählt nur, wenn die Aufzeichnung unbewertet ist.
    @Test func linkedMatchHasNoOwnLoad() throws {
        let watch = Training(id: UUID(), date: day(0, 14), duration: 60 * 60, distance: 0, energy: 0, averageHR: nil, maxHR: nil,
                             session: SessionMetadata(type: .match, load: nil))
        let match = MatchRecord(date: day(0), sessionMinutes: 100, rpe: 8, workoutID: watch.id)
        let rated = merged([watch], ratings: [watch.id: .rating(watch.id, 6, date: watch.date)], matches: [match])
        #expect(rated.map(\.id) == [watch.id])
        #expect(rated.compactMap { $0.load(.sessionRPE)?.load } == [Double(6 * 60)])
        let unrated = merged([watch], matches: [match])
        #expect(unrated.compactMap { $0.load(.sessionRPE)?.load } == [Double(8 * 60)])
    }

    /// Was gespeichert wird (sanitized), ergibt dieselbe Belastung wie die Eingabe.
    @Test func loadIsSameBeforeAndAfterSanitizing() {
        let records = [
            MatchRecord(date: day(0), sessionMinutes: 100, rpe: 7),
            MatchRecord(date: day(0), minutesPlayed: 400, sessionMinutes: 100, rpe: 7),
            MatchRecord(date: day(0), minutesPlayed: 90, sessionMinutes: 400, rpe: 7),
            MatchRecord(date: day(0), type: .training, sessionMinutes: 100, rpe: 12),
        ]
        for record in records {
            #expect(record.sessionRPE == record.sanitized.sessionRPE, "\(record)")
        }
    }

    // MARK: Datei-Format

    /// Nur id und Anstoß sind Pflicht; kaputte Einzelfelder werden nil, unbekannte ignoriert.
    @Test func decodingIsTolerant() throws {
        let id = UUID()
        let json = #"""
        {"id":"\#(id.uuidString)","date":815000000,"type":"futsal","role":"keeper","goals":"zwei","rpe":7,"opponent":"FC Test","weather":"Regen"}
        """#
        let match = try JSONDecoder().decode(MatchRecord.self, from: Data(json.utf8))
        #expect(match.id == id)
        #expect(match.date == Date(timeIntervalSinceReferenceDate: 815_000_000))
        #expect(match.type == nil)
        #expect(match.role == nil)
        #expect(match.goals == nil)
        #expect(match.rpe == 7)
        #expect(match.opponent == "FC Test")
        #expect(match.workoutID == nil)
    }

    @Test func decodingNeedsIdAndDate() {
        #expect(throws: (any Error).self) { try JSONDecoder().decode(MatchRecord.self, from: Data(#"{"date":815000000}"#.utf8)) }
        #expect(throws: (any Error).self) { try JSONDecoder().decode(MatchRecord.self, from: Data(#"{"id":"\#(UUID().uuidString)"}"#.utf8)) }
    }

    @Test func encodingRoundTrips() throws {
        let match = MatchRecord(date: day(1), type: .friendly, opponent: "FC Test", position: "ZM", minutesPlayed: 75, sessionMinutes: 100,
                                role: .starter, goals: 1, assists: 2, teamGoals: 3, goalsConceded: 1, rpe: 8, notes: "Notiz",
                                workoutID: UUID())
        #expect(try JSONDecoder().decode(MatchRecord.self, from: JSONEncoder().encode(match)) == match)
    }
}

// MARK: - Belastungsanalyse

struct MatchLoadAnalysisTests {
    /// Spiel ohne Uhr: RPE × Dauer am Tag des Anstoßes, als Spiel.
    @Test func manualMatchEntersSessionRPE() {
        let a = analysis([MatchRecord(date: day(0), sessionMinutes: 100, rpe: 8)])
        #expect(a.metric == .sessionRPE)
        #expect(a.dailyLoads.last == 800)
        #expect(a.acute == 800)
        #expect(a.acuteByType == [.match: 800])
    }

    /// Verknüpft (workoutID) → nicht doppelt: nur das bewertete Workout zählt.
    @Test func linkedMatchIsNotCountedTwice() throws {
        let workout = Training(id: UUID(), date: day(0), duration: 100 * 60, distance: 0, energy: 0, averageHR: nil, maxHR: nil,
                               session: SessionMetadata(type: .match, load: nil))
        let ratings = [workout.id: try #require(TrainingFeedback(workoutID: workout.id, rpe: 8, date: workout.date, type: .match))]
        let linked = MatchRecord(date: day(0), sessionMinutes: 100, rpe: 8, workoutID: workout.id)
        #expect(analysis([linked], trainings: [workout], ratings: ratings).dailyLoads == analysis([], trainings: [workout], ratings: ratings).dailyLoads)
        #expect(analysis([linked], trainings: [workout], ratings: ratings).acute == 800)
        // Aufzeichnung fehlt (gelöscht, noch nicht synchronisiert): seit 5.6 zählt das Spiel dann selbst (Fensterregel/eigenständig).
        #expect(analysis([linked]).acute == 800)
    }

    /// Zwei Spiele am selben Tag (z. B. Turnier) sind zwei Datensätze – beide zählen.
    @Test func severalMatchesSameDayAddUp() {
        let a = analysis([MatchRecord(date: day(3, 10), sessionMinutes: 60, rpe: 7), MatchRecord(date: day(3, 16), sessionMinutes: 60, rpe: 8)])
        #expect(a.dailyLoads[LoadAnalysis.days - 1 - 3] == 420 + 480)
        #expect(a.dailyLoads.reduce(0, +) == 900)
    }

    /// Unvollständige Spiele fehlen – kein Absturz, keine 0-Einträge in der Historie.
    @Test func incompleteMatchesAreGaps() {
        let a = analysis([MatchRecord(date: day(20)), MatchRecord(date: day(0), minutesPlayed: 90, rpe: 7)])
        #expect(a.dailyLoads.allSatisfy { $0 == 0 })
        #expect(a.historyDays == 0)
        #expect(a.status == nil)
    }

    /// Fenster wie bei Trainings: Tag 27 zählt, Tag 28 und künftige Anstöße nicht.
    @Test func windowAndFutureKickoff() {
        #expect(analysis([MatchRecord(date: day(27), sessionMinutes: 100, rpe: 5)]).dailyLoads.first == 500)
        #expect(analysis([MatchRecord(date: day(28), sessionMinutes: 100, rpe: 5)]).dailyLoads.allSatisfy { $0 == 0 })
        #expect(analysis([MatchRecord(date: day(-1), sessionMinutes: 100, rpe: 5)]).dailyLoads.allSatisfy { $0 == 0 })
    }

    /// Die HF-Analyse kennt keine Spiele ohne Uhr (keine HF) – Messgrößen werden nie gemischt.
    @Test func heartRateAnalysisIgnoresMatches() {
        let entries = [MatchRecord(date: day(0), sessionMinutes: 100, rpe: 8).sessionRPE!]
        #expect(LoadAnalysis(entries: entries, metric: .heartRate, now: now, calendar: berlin).dailyLoads.allSatisfy { $0 == 0 })
    }
}

// MARK: - Speicher

/// Jeder Test bekommt ein eigenes, noch nicht angelegtes Verzeichnis – wie Application Support beim ersten Start.
@MainActor
final class MatchStoreTests {
    private let directory = FileManager.default.temporaryDirectory.appending(path: "MatchStoreTests-\(UUID().uuidString)")
    private var fileURL: URL { directory.appending(path: "matches.json") }

    deinit {
        try? FileManager.default.removeItem(at: directory) // löscht auch eine auf 000 gesetzte Datei (Ordner bleibt schreibbar)
    }

    private func relaunch() -> [UUID: MatchRecord] {
        MatchStore(fileURL: fileURL).matches
    }

    private func setPermissions(_ permissions: Int) throws {
        try FileManager.default.setAttributes([.posixPermissions: permissions], ofItemAtPath: fileURL.path)
    }

    @Test func missingFileMeansEmpty() {
        #expect(MatchStore(fileURL: fileURL).matches.isEmpty)
    }

    /// Gespeichert wird die bereinigte Fassung; eine neue Instanz (= App-Neustart) sieht dieselben Daten.
    @Test func savedMatchIsSanitizedAndSurvivesRelaunch() {
        let store = MatchStore(fileURL: fileURL)
        let raw = MatchRecord(date: day(1), opponent: "  FC Test ", minutesPlayed: 200, sessionMinutes: 100, rpe: 8)
        store.save(raw)
        #expect(store.matches == [raw.id: raw.sanitized])
        #expect(store.matches[raw.id]?.opponent == "FC Test")
        #expect(store.matches[raw.id]?.minutesPlayed == nil)
        #expect(relaunch() == [raw.id: raw.sanitized])
    }

    /// Gleiche id → aktualisieren statt verdoppeln.
    @Test func saveIsUpsert() {
        let store = MatchStore(fileURL: fileURL)
        var match = MatchRecord(date: day(1), rpe: 6)
        store.save(match)
        match.rpe = 9
        match.teamGoals = 2
        match.goalsConceded = 0
        store.save(match)
        #expect(store.matches.count == 1)
        #expect(store.matches[match.id]?.rpe == 9)
        #expect(relaunch()[match.id]?.result == .win)
    }

    /// Zwei Spiele am selben Tag bleiben zwei Datensätze.
    @Test func severalMatchesSameDayAreSeparate() {
        let store = MatchStore(fileURL: fileURL)
        let first = MatchRecord(date: day(0, 10)), second = MatchRecord(date: day(0, 16))
        store.save(first)
        store.save(second)
        #expect(relaunch() == [first.id: first, second.id: second])
    }

    @Test func deleteRemovesOnlyThatMatch() {
        let store = MatchStore(fileURL: fileURL)
        let keep = MatchRecord(date: day(2)), remove = MatchRecord(date: day(1))
        store.save(keep)
        store.save(remove)
        store.delete(remove.id)
        store.delete(UUID()) // unbekannt: nichts passiert
        #expect(store.matches == [keep.id: keep])
        #expect(relaunch() == [keep.id: keep])
    }

    /// Kaputte Datei → leer starten, beiseitelegen; danach entsteht eine neue gültige Datei.
    @Test func corruptFileIsMovedAside() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let bytes = Data("[{\"id\":".utf8)
        try bytes.write(to: fileURL)
        let store = MatchStore(fileURL: fileURL)
        #expect(store.matches.isEmpty)
        let match = MatchRecord(date: day(0))
        store.save(match)
        #expect(relaunch() == [match.id: match])
        let backups = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent.hasPrefix("matches.corrupt-") }
        #expect(try backups.map { try Data(contentsOf: $0) } == [bytes])
    }

    /// Unlesbar → nie überschreiben; lesbar wieder → zusammenführen statt verdrängen.
    @Test func unreadableFileIsNeverOverwritten() throws {
        let stored = MatchRecord(date: day(3), rpe: 7)
        MatchStore(fileURL: fileURL).save(stored)
        let bytes = try Data(contentsOf: fileURL)

        try setPermissions(0o000)
        let store = MatchStore(fileURL: fileURL)
        #expect(store.matches.isEmpty)
        let whileLocked = MatchRecord(date: day(1), rpe: 5)
        store.save(whileLocked)
        #expect(store.matches == [whileLocked.id: whileLocked])
        try setPermissions(0o644)
        #expect(try Data(contentsOf: fileURL) == bytes)

        let afterUnlock = MatchRecord(date: day(0))
        store.save(afterUnlock)
        let expected = [stored.id: stored, whileLocked.id: whileLocked, afterUnlock.id: afterUnlock]
        #expect(store.matches == expected)
        #expect(relaunch() == expected)
    }
}
