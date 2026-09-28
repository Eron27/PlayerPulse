import Foundation
import Testing
@testable import PlayerPulse

// Phase 5.6 (E29): ActivitySession wird nie gespeichert – die gespeicherten Formate bleiben, wie sie sind. Diese Tests lesen
// Dateien und Health-Metadaten so, wie frühere App-Versionen sie geschrieben haben, über die echten Stores und prüfen, dass jedes
// Feld in der Einheit ankommt: keine Migration nötig, nichts geht verloren.

/// 815 000 000 s nach 2001-01-01 – so kodiert JSONEncoder Datumswerte (Standard: Sekunden seit Referenzdatum).
private let kickoff = Date(timeIntervalSinceReferenceDate: 815_000_000)

/// Jeder Test bekommt ein eigenes, noch nicht angelegtes Verzeichnis – wie Application Support beim ersten Start.
@MainActor
final class StoredFormatMigrationTests {
    private let directory = FileManager.default.temporaryDirectory.appending(path: "MigrationTests-\(UUID().uuidString)")

    deinit {
        try? FileManager.default.removeItem(at: directory)
    }

    private func file(_ name: String, _ json: String) throws -> URL {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appending(path: name)
        try Data(json.utf8).write(to: url)
        return url
    }

    private func training(id: UUID = UUID(), start: Date = kickoff, minutes: Double = 90, type: SessionType = .training,
                          load: Double? = nil) -> Training {
        Training(id: id, date: start, duration: minutes * 60, distance: 0, energy: 0, averageHR: nil, maxHR: nil,
                 session: SessionMetadata(type: type, load: load))
    }

    /// feedback.json aus Phase 3.6 (ohne `ratedAt`/`source`), dazu ein Eintrag mit unbekannter Art und unbekanntem Feld aus einer
    /// neueren Version: Jede Bewertung landet an ihrer Einheit – als Watch-Bewertung, mit Session-RPE aus der Dauer.
    @Test func phase36FeedbackRatesSessions() throws {
        let own = UUID(), foreign = UUID()
        let url = try file("feedback.json", #"""
        [{"workoutID":"\#(own)","rpe":7,"date":815000000,"type":"match"},
         {"workoutID":"\#(foreign)","rpe":4,"date":815086400,"type":"tournament","mood":"gut"}]
        """#)
        let ratings = FeedbackStore(fileURL: url).feedback
        #expect(ratings.count == 2)

        let workout = HistoricalWorkout(id: foreign, start: kickoff.addingTimeInterval(86_400), duration: 60 * 60, sport: .football,
                                        activityName: "Fußball", source: .appleWatch)!
        let sessions = merged([training(id: own, type: .match)], ratings: ratings, history: [workout])
        #expect(sessions.map(\.id) == [own, foreign])
        #expect(sessions.map(\.rating) == [ActivitySession.Rating(rpe: 7, source: .watch), ActivitySession.Rating(rpe: 4, source: .watch)])
        #expect(sessions.compactMap { $0.load(.sessionRPE)?.load } == [Double(7 * 90), Double(4 * 60)])
    }

    /// matches.json aus Phase 4.5: vollständiger Eintrag, minimaler Eintrag (nur id + Anstoß), Eintrag mit kaputtem Einzelfeld und
    /// unbekannten Feldern. Jedes gespeicherte Feld kommt in der Einheit an; Fehlendes/Kaputtes bleibt nil, nie 0.
    @Test func phase45MatchesKeepEveryField() throws {
        let full = UUID(), minimal = UUID(), broken = UUID()
        let url = try file("matches.json", #"""
        [{"id":"\#(full)","date":815000000,"type":"friendly","opponent":"FC Test","position":"ZM","minutesPlayed":75,
          "sessionMinutes":110,"role":"starter","goals":1,"assists":2,"teamGoals":3,"goalsConceded":1,"rpe":7,"notes":"Knie ok"},
         {"id":"\#(minimal)","date":815086400},
         {"id":"\#(broken)","date":815172800,"goals":"zwei","role":"keeper","rpe":6,"sessionMinutes":90,"weather":"Regen","surface":"Kunstrasen"}]
        """#)
        let stored = MatchStore(fileURL: url).matches
        #expect(stored.count == 3)

        let sessions = merged(matches: Array(stored.values))
        #expect(sessions.map(\.id) == [full, minimal, broken])
        #expect(sessions.allSatisfy { $0.source == .manual && $0.matchID == $0.id && $0.workoutID == nil })

        let game = sessions[0]
        #expect(game.start == kickoff && game.kind == .friendly && game.duration == 110 * 60)
        #expect(game.rating == ActivitySession.Rating(rpe: 7, source: .phone))
        let details = try #require(game.football)
        #expect(details.kickoff == kickoff)
        #expect(details.opponent == "FC Test" && details.position == "ZM" && details.notes == "Knie ok")
        #expect(details.minutesPlayed == 75 && details.role == .starter && details.goals == 1 && details.assists == 2)
        #expect(details.teamGoals == 3 && details.goalsConceded == 1 && details.result == .win)
        #expect(game.load(.sessionRPE)?.load == Double(7 * 110))

        let bare = sessions[1]
        #expect(bare.kind == .match && bare.duration == nil && bare.rating == nil && bare.loads.isEmpty)
        #expect(bare.football == ActivitySession.FootballDetails(MatchRecord(id: minimal, date: kickoff.addingTimeInterval(86_400))))

        let tolerant = sessions[2]
        #expect(tolerant.football?.goals == nil && tolerant.football?.role == nil) // kaputt → nil, nicht 0
        #expect(tolerant.load(.sessionRPE)?.load == Double(6 * 90))
    }

    /// Verknüpfter Eintrag (`workoutID`, Phase 4.5): der Spielkontext landet an der Aufzeichnung, das Spiel zählt nicht doppelt.
    @Test func phase45LinkedMatchEnrichesItsRecording() throws {
        let workout = UUID(), match = UUID()
        let url = try file("matches.json", #"""
        [{"id":"\#(match)","date":815000000,"opponent":"SV Nord","teamGoals":0,"goalsConceded":2,"rpe":9,"workoutID":"\#(workout)"}]
        """#)
        let recording = training(id: workout, start: kickoff.addingTimeInterval(-3600), minutes: 150, type: .match, load: 310)
        let sessions = merged([recording], matches: Array(MatchStore(fileURL: url).matches.values))
        #expect(sessions.map(\.id) == [workout])
        let session = try #require(sessions.first)
        #expect(session.matchID == match && session.football?.opponent == "SV Nord" && session.football?.result == .loss)
        #expect(session.heartRate?.load == 310 && session.duration == 150 * 60) // Messwerte der Aufzeichnung bleiben
        #expect(session.rating == ActivitySession.Rating(rpe: 9, source: .phone)) // unbewertete Aufzeichnung: RPE aus dem Formular
    }

    /// hidden.json (Phase 5.5, sortierte UUID-Strings): ausgeblendete Einheiten fallen im merge weg, alle anderen bleiben.
    @Test func phase55HiddenFileStillHides() throws {
        let hiddenRun = UUID(), hiddenOwn = UUID()
        let url = try file("hidden.json", #"["\#(hiddenRun)","\#(hiddenOwn)"]"#)
        let hidden = HiddenWorkouts(fileURL: url).hidden
        #expect(hidden == [hiddenRun, hiddenOwn])

        let visibleRun = HistoricalWorkout(start: kickoff, duration: 1800, sport: .running, activityName: "Laufen", source: .other)!
        let run = HistoricalWorkout(id: hiddenRun, start: kickoff.addingTimeInterval(3600), duration: 1800, sport: .running,
                                    activityName: "Laufen", source: .other)!
        let visibleOwn = training(start: kickoff.addingTimeInterval(7200))
        let sessions = merged([training(id: hiddenOwn), visibleOwn], history: [visibleRun, run], hidden: hidden)
        #expect(sessions.map(\.id) == [visibleRun.id, visibleOwn.id])
    }
}

/// Health-Metadaten früherer Versionen (unveränderlich in Apple Health): gelesen wie im TrainingStore aus NSString/NSNumber.
struct HealthMetadataMigrationTests {
    private typealias Key = PlayerPulseMetadata

    private func healthKit(_ metadata: [String: Any]) throws -> [String: Any] {
        let data = try PropertyListSerialization.data(fromPropertyList: metadata, format: .binary, options: 0)
        return try #require(try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
    }

    private func session(_ metadata: [String: Any]?) -> ActivitySession {
        let training = Training(id: UUID(), date: kickoff, duration: 90 * 60, distance: 8000, energy: 700, averageHR: 150, maxHR: 185,
                                session: SessionMetadata(healthKit: metadata))
        return ActivitySession(training: training, rating: nil)
    }

    /// Vor Phase 3.5: nur Titel und Belastung, keine Art → Mannschaftstraining; die HF-Belastung (auch eine gemessene 0) bleibt,
    /// Quelle PlayerPulse (löschbar), alle Messwerte kommen an.
    @Test func pre35WorkoutBecomesTeamTrainingWithLoad() throws {
        let metadata = try healthKit(["PlayerPulseTitle": "Dienstagstraining", "PlayerPulseLoad": 312.0])
        #expect(Key.isPlayerPulse(metadata))
        let old = session(metadata)
        #expect(old.source == .playerPulse && old.source.canDelete)
        #expect(old.kind == .teamTraining && old.title == SessionType.training.title)
        #expect(old.heartRate == ActivitySession.HeartRate(average: 150, max: 185, load: 312))
        #expect(old.distance == 8000 && old.energy == 700 && old.minutes == 90)
        #expect(old.loads.map(\.metric) == [.heartRate, .minutes] && old.load(.heartRate)?.load == 312)

        let zero = session(try healthKit(["PlayerPulseTitle": "Regeneration", "PlayerPulseLoad": 0]))
        #expect(zero.heartRate?.load == 0 && zero.load(.heartRate)?.load == 0)
    }

    /// Phase 3.5+: Art + Belastung; entfernte PlayerPulse-Schlüssel und Apples eigene werden ignoriert. Unbekannte Art aus einer
    /// neueren Version → Mannschaftstraining, Belastung bleibt.
    @Test func laterMetadataKeepsKindAndLoad() throws {
        let match = session(try healthKit([Key.sessionType: "match", Key.load: 287.5, "PlayerPulseOpponent": "FC Musterstadt",
                                           "HKIndoorWorkout": false]))
        #expect(match.kind == .match && match.heartRate?.load == 287.5)
        let future = session(try healthKit([Key.sessionType: "tournament", Key.load: 200]))
        #expect(future.kind == .teamTraining && future.load(.heartRate)?.load == 200)
        let individual = session(try healthKit([Key.sessionType: "individual"]))
        #expect(individual.kind == .individual && individual.heartRate?.load == nil && individual.load(.heartRate) == nil)
    }

    /// Dasselbe PlayerPulse-Workout kommt live als Training UND aus der Health-Historie – die Einheit gibt es einmal, mit den
    /// Daten des Trainings (Art, HF-Belastung), nicht als „Fußball“ aus der Historie.
    @Test func playerPulseWorkoutFromHistoryIsNotDoubled() throws {
        let metadata = try healthKit(["PlayerPulseLoad": 312.0])
        let training = Training(id: UUID(), date: kickoff, duration: 90 * 60, distance: 0, energy: 0, averageHR: nil, maxHR: nil,
                                session: SessionMetadata(healthKit: metadata))
        let copy = HistoricalWorkout(id: training.id, start: kickoff, duration: 90 * 60, sport: .football, activityName: "Fußball",
                                     source: Key.isPlayerPulse(metadata) ? .playerPulse : .other)!
        let sessions = merged([training], history: [copy])
        #expect(sessions.count == 1)
        #expect(sessions.first?.source == .playerPulse && sessions.first?.heartRate?.load == 312)
    }
}
