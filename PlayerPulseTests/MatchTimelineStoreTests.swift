import Foundation
import Testing
@testable import PlayerPulse

// Phase 5.7 (E30): Match-Timelines im eigenen Speicher (`timelines.json`) und ihre Verbindung zur Einheit im merge.
// Alte Daten ohne Timeline bleiben unverändert; eine Timeline ist nur Kontext und ändert nie die Belastung.

private let kickoff = Date(timeIntervalSinceReferenceDate: 815_000_000)

private func at(_ minutes: Double) -> Date {
    kickoff.addingTimeInterval(minutes * 60)
}

private func timeline(for id: UUID, updatedAfter minutes: Double = 120, end: Double? = 105) -> MatchTimeline {
    var events: [MatchTimeline.Event] = [
        .init(date: at(0), kind: .matchStart, source: .watch),
        .init(date: at(45), kind: .firstHalfEnd, source: .watch),
        .init(date: at(60), kind: .secondHalfStart, source: .watch),
    ]
    if let end { events.append(.init(date: at(end), kind: .matchEnd, source: .watch)) }
    return MatchTimeline(activitySessionID: id, events: events, updatedAt: at(minutes))
}

private func training(id: UUID = UUID(), start: Date = at(-30), minutes: Double = 150, type: SessionType = .match,
                      load: Double? = 320) -> Training {
    Training(id: id, date: start, duration: minutes * 60, distance: 9_000, energy: 900, averageHR: 150, maxHR: 185,
             session: SessionMetadata(type: type, load: load))
}

/// Timeline an einer Einheit wegnehmen – der Rest muss mit dem merge ohne Timelines übereinstimmen.
private func withoutTimeline(_ sessions: [ActivitySession]) -> [ActivitySession] {
    sessions.map { var session = $0; session.timeline = nil; return session }
}

// MARK: - merge

struct MatchTimelineSessionTests {
    /// Daten ohne Timeline (alle Einheiten vor Phase 5.7): merge ohne den neuen Parameter liefert keine Timeline.
    @Test func oldDataHasNoTimeline() {
        let match = MatchRecord(date: at(24 * 60), sessionMinutes: 100, rpe: 7)
        let sessions = merged([training(), training(start: at(-3 * 24 * 60), type: .training)],
                              ratings: [:], matches: [match])
        #expect(sessions.count == 3)
        #expect(sessions.allSatisfy { $0.timeline == nil && !$0.timelineAvailable })
    }

    /// Kernregel: Timelines ändern an keiner Einheit etwas außer `timeline` – Belastung, Dauer, Art, Verknüpfung bleiben gleich.
    @Test func timelineNeverChangesLoadOrAnythingElse() {
        let watchMatch = training(), linkedMatchWorkout = training(start: at(3 * 24 * 60)), hiddenMatch = training(start: at(-2 * 24 * 60))
        let practice = training(start: at(-5 * 24 * 60), minutes: 90, type: .training, load: 150)
        let foreign = HistoricalWorkout(start: at(-7 * 24 * 60), duration: 100 * 60, sport: .football, activityName: "Fußball", source: .other)!
        let manual = MatchRecord(date: at(6 * 24 * 60), sessionMinutes: 105, rpe: 8)
        let linked = MatchRecord(date: at(3 * 24 * 60 + 30), opponent: "FC Test", sessionMinutes: 100, rpe: 6, workoutID: linkedMatchWorkout.id)
        let ratings = [watchMatch.id: TrainingFeedback.rating(watchMatch.id, 8), practice.id: .rating(practice.id, 5)]
        let trainings = [watchMatch, linkedMatchWorkout, hiddenMatch, practice]
        let ids = trainings.map(\.id) + [foreign.id, manual.id, linked.id, UUID()]
        let timelines = Dictionary(uniqueKeysWithValues: ids.map { ($0, timeline(for: $0)) })

        let without = ActivitySession.merge(trainings: trainings, workouts: [foreign], matches: [manual, linked], ratings: ratings,
                                            hidden: [hiddenMatch.id])
        let with = ActivitySession.merge(trainings: trainings, workouts: [foreign], matches: [manual, linked], ratings: ratings,
                                         hidden: [hiddenMatch.id], timelines: timelines)
        #expect(withoutTimeline(with) == without)
        #expect(with.map(\.loads) == without.map(\.loads))
        #expect(with.map(\.duration) == without.map(\.duration))
        #expect(with.allSatisfy { $0.timeline != nil })
    }

    /// Watch-Spiel: Timeline hängt per Workout-UUID an genau dieser Einheit.
    @Test func timelineAttachesToItsWorkout() {
        let match = training(), other = training(start: at(-24 * 60))
        let sessions = ActivitySession.merge(trainings: [match, other], workouts: [], matches: [], ratings: [:],
                                             timelines: [match.id: timeline(for: match.id)])
        #expect(sessions.first { $0.id == match.id }?.timeline?.activitySessionID == match.id)
        #expect(sessions.first { $0.id == match.id }?.timelineAvailable == true)
        #expect(sessions.first { $0.id == other.id }?.timeline == nil)
    }

    /// Watch-Aufzeichnung + Spiel-Formular = eine Einheit (E29): Die Timeline der Aufzeichnung bleibt an ihr.
    @Test func linkedMatchKeepsWatchTimeline() throws {
        let workout = training()
        let record = MatchRecord(date: at(0), opponent: "FC Test", sessionMinutes: 150, rpe: 7, workoutID: workout.id)
        let sessions = ActivitySession.merge(trainings: [workout], workouts: [], matches: [record], ratings: [:],
                                             timelines: [workout.id: timeline(for: workout.id)])
        let session = try #require(sessions.only)
        #expect(session.matchID == record.id)
        #expect(session.timeline?.activitySessionID == workout.id)
        #expect(session.timelineAvailable)
    }

    /// Spiel ohne Uhr: Timeline per Spiel-Datensatz-ID (activitySessionID = MatchRecord-ID).
    @Test func manualMatchTimeline() throws {
        let record = MatchRecord(date: at(0), sessionMinutes: 100, rpe: 7)
        let sessions = ActivitySession.merge(trainings: [], workouts: [], matches: [record], ratings: [:],
                                             timelines: [record.id: timeline(for: record.id)])
        #expect(try #require(sessions.only).timelineAvailable)
    }

    /// E29: Daten pro Einheit hängen an workoutID/matchID, nie an session.id – die wechselt, wenn eine Aufzeichnung (hier eine
    /// fremde Fußball-Aufzeichnung über die Fensterregel) das Spiel übernimmt. Eine Timeline zum Spiel-Datensatz darf dann
    /// nicht verschwinden.
    @Test func matchRecordTimelineFollowsTakeover() throws {
        let record = MatchRecord(date: at(0), sessionMinutes: 100, rpe: 7)
        let recording = HistoricalWorkout(start: at(-20), duration: 120 * 60, sport: .football, activityName: "Fußball", source: .other)!
        let sessions = ActivitySession.merge(trainings: [], workouts: [recording], matches: [record], ratings: [:],
                                             timelines: [record.id: timeline(for: record.id)])
        let session = try #require(sessions.only)
        #expect(session.id == recording.id && session.matchID == record.id)
        #expect(session.timeline?.activitySessionID == record.id)
        #expect(session.timelineAvailable)
    }

    /// Aufzeichnung und Spiel-Datensatz haben je eine Timeline: Die der Aufzeichnung (Watch, gemessen) gilt.
    @Test func recordingTimelineWinsOverMatchRecordTimeline() throws {
        let workout = training()
        let record = MatchRecord(date: at(0), sessionMinutes: 100, rpe: 7, workoutID: workout.id)
        let sessions = ActivitySession.merge(trainings: [workout], workouts: [], matches: [record], ratings: [:],
                                             timelines: [record.id: timeline(for: record.id), workout.id: timeline(for: workout.id)])
        #expect(try #require(sessions.only).timeline?.activitySessionID == workout.id)
    }

    /// Ausgeblendet: Die Einheit fällt weg – ihre Timeline erscheint nirgends (auch nicht am verknüpften Spiel).
    @Test func hiddenSessionShowsNoTimeline() throws {
        let workout = training()
        let record = MatchRecord(date: at(0), sessionMinutes: 100, rpe: 7, workoutID: workout.id)
        let sessions = ActivitySession.merge(trainings: [workout], workouts: [], matches: [record], ratings: [:],
                                             hidden: [workout.id], timelines: [workout.id: timeline(for: workout.id)])
        let session = try #require(sessions.only)
        #expect(session.id == record.id)
        #expect(session.timeline == nil && !session.timelineAvailable)
    }

    /// Timeline ohne gültige Zeitpunkte (kein Anpfiff) hängt an, gilt aber nicht als verfügbar.
    @Test func timelineWithoutValidEventsIsNotAvailable() throws {
        let workout = training()
        let noKickoff = MatchTimeline(activitySessionID: workout.id, events: [.init(date: at(45), kind: .firstHalfEnd, source: .watch)])
        for candidate in [noKickoff, MatchTimeline(activitySessionID: workout.id, events: [])] {
            let session = try #require(ActivitySession.merge(trainings: [workout], workouts: [], matches: [], ratings: [:],
                                                             timelines: [workout.id: candidate]).only)
            #expect(session.timeline == candidate)
            #expect(!session.timelineAvailable)
        }
    }
}

private extension Array {
    var only: Element? { count == 1 ? first : nil }
}

// MARK: - Speicher

/// Jeder Test bekommt ein eigenes, noch nicht angelegtes Verzeichnis – wie Application Support beim ersten Start.
@MainActor
final class MatchTimelineStoreTests {
    private let directory = FileManager.default.temporaryDirectory.appending(path: "MatchTimelineStoreTests-\(UUID().uuidString)")
    private var fileURL: URL { directory.appending(path: "timelines.json") }

    deinit {
        try? FileManager.default.removeItem(at: directory)
    }

    private func relaunch() -> [UUID: MatchTimeline] {
        MatchTimelineStore(fileURL: fileURL).timelines
    }

    private func setPermissions(_ permissions: Int) throws {
        try FileManager.default.setAttributes([.posixPermissions: permissions], ofItemAtPath: fileURL.path)
    }

    @Test func missingFileMeansEmpty() {
        #expect(MatchTimelineStore(fileURL: fileURL).timelines.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: fileURL.path))
    }

    /// Schlüssel = ID der Einheit; eine neue Instanz (= App-Neustart) sieht dieselben Daten.
    @Test func savedTimelineSurvivesRelaunch() {
        let store = MatchTimelineStore(fileURL: fileURL)
        let a = timeline(for: UUID()), b = timeline(for: UUID(), end: nil)
        #expect(store.save(a))
        #expect(store.save(b))
        #expect(store.timelines == [a.activitySessionID: a, b.activitySessionID: b])
        #expect(relaunch() == store.timelines)
    }

    /// Konfliktregel wie E10: neuere Fassung gewinnt; identische (doppelte Zustellung) und ältere werden verworfen.
    @Test func newerVersionWins() {
        let id = UUID()
        let first = timeline(for: id, updatedAfter: 110, end: nil)
        let corrected = timeline(for: id, updatedAfter: 130)
        let store = MatchTimelineStore(fileURL: fileURL)
        #expect(store.save(first))
        #expect(!store.save(first))
        #expect(store.save(corrected))
        #expect(!store.save(corrected))
        #expect(!store.save(first)) // verspätete ältere Fassung
        #expect(store.timelines == [id: corrected])
        #expect(relaunch() == [id: corrected])
    }

    @Test func deleteRemovesOnlyThatTimeline() {
        let store = MatchTimelineStore(fileURL: fileURL)
        let keep = timeline(for: UUID()), remove = timeline(for: UUID())
        store.save(keep)
        store.save(remove)
        store.delete(remove.activitySessionID)
        store.delete(UUID())
        #expect(store.timelines == [keep.activitySessionID: keep])
        #expect(relaunch() == [keep.activitySessionID: keep])
    }

    /// Kaputte Datei → leer starten, beiseitelegen (nicht überschreiben); danach entsteht eine neue gültige Datei.
    @Test func corruptFileIsMovedAside() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let bytes = Data("[{\"id\":".utf8)
        try bytes.write(to: fileURL)
        let store = MatchTimelineStore(fileURL: fileURL)
        #expect(store.timelines.isEmpty)
        let saved = timeline(for: UUID())
        store.save(saved)
        #expect(relaunch() == [saved.activitySessionID: saved])
        let backups = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent.hasPrefix("timelines.corrupt-") }
        #expect(try backups.map { try Data(contentsOf: $0) } == [bytes])
    }

    /// Ein kaputtes Einzelereignis macht die Datei nicht kaputt: Rest der Timeline bleibt, nichts wird beiseitegelegt.
    @Test func brokenEventInFileKeepsTimeline() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let session = UUID(), start = UUID()
        try Data(#"""
        [{"id":"\#(UUID())","activitySessionID":"\#(session)","updatedAt":815000000,"events":[
          {"id":"\#(start)","date":815000000,"kind":"matchStart","source":"watch"},{"id":"kaputt","date":1,"kind":"pause"}]}]
        """#.utf8).write(to: fileURL)
        #expect(relaunch()[session]?.events.map(\.id) == [start])
        #expect(try FileManager.default.contentsOfDirectory(atPath: directory.path) == ["timelines.json"])
    }

    /// Unlesbar → nie überschreiben; wieder lesbar → beim nächsten Speichern zusammenführen, nichts verlieren.
    @Test func unreadableFileIsNeverOverwritten() throws {
        let stored = timeline(for: UUID())
        MatchTimelineStore(fileURL: fileURL).save(stored)
        let bytes = try Data(contentsOf: fileURL)

        try setPermissions(0o000)
        defer { try? setPermissions(0o644) }
        let store = MatchTimelineStore(fileURL: fileURL)
        #expect(store.timelines.isEmpty)
        let whileLocked = timeline(for: UUID())
        store.save(whileLocked)
        #expect(store.timelines == [whileLocked.activitySessionID: whileLocked])
        try setPermissions(0o644)
        #expect(try Data(contentsOf: fileURL) == bytes)

        let afterUnlock = timeline(for: UUID())
        store.save(afterUnlock)
        let expected = [stored.activitySessionID: stored, whileLocked.activitySessionID: whileLocked,
                        afterUnlock.activitySessionID: afterUnlock]
        #expect(store.timelines == expected)
        #expect(relaunch() == expected)
    }

    /// Beim Öffnen der App (flush) wird zusammengeführt – mit Konfliktregel: Die neuere Fassung in der Datei verdrängt eine
    /// ältere, die während der Sperre ankam (verspätete Zustellung).
    @Test func flushMergesLockedFileByConflictRule() throws {
        let id = UUID(), other = UUID()
        let stored = timeline(for: id, updatedAfter: 200)
        MatchTimelineStore(fileURL: fileURL).save(stored)

        try setPermissions(0o000)
        defer { try? setPermissions(0o644) }
        let store = MatchTimelineStore(fileURL: fileURL)
        store.save(timeline(for: id, updatedAfter: 150, end: nil)) // älter als die Datei
        let whileLocked = timeline(for: other)
        store.save(whileLocked)
        store.flush() // noch gesperrt: nichts schreiben
        try setPermissions(0o644)
        #expect(relaunch() == [id: stored])

        store.flush()
        let expected = [id: stored, other: whileLocked]
        #expect(store.timelines == expected)
        #expect(relaunch() == expected)
    }
}
