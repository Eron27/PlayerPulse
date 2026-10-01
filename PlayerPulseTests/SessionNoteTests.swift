import Foundation
import Testing
@testable import PlayerPulse

// Phase 9.9 (E43): eigene Angaben zu einer Einheit – ergänzen, nie Health-Werte überschreiben. Gespeichert in sessionNotes.json.

private let start = Date(timeIntervalSinceReferenceDate: 815_000_000)

private func training(_ type: SessionType = .training, minutes: Double = 60) -> Training {
    Training(id: UUID(), date: start, duration: minutes * 60, distance: 0, energy: 0, averageHR: nil, maxHR: nil,
             session: SessionMetadata(type: type, load: nil))
}

private func appleWatchFootball() -> ActivitySession {
    ActivitySession(workout: HistoricalWorkout(start: start, duration: 3600, sport: .football, activityName: "Fußball", source: .appleWatch)!,
                    rating: nil)
}

private func note(_ id: UUID = UUID(), kind: SessionNote.Kind?) -> SessionNote {
    SessionNote(sessionID: id, kind: kind)
}

// MARK: - Bereinigen

struct SessionNoteSanitizeTests {
    @Test func tagRawValuesAreStable() {
        #expect(SessionTag.allCases.map(\.rawValue) == ["technique", "tactics", "endurance", "recovery", "individual", "team"])
        #expect(SessionNote.Kind.allCases.map(\.rawValue) == ["teamTraining", "individual"])
    }

    /// Nur Leerzeichen/Zeilenumbrüche → keine Notiz; Text wird getrimmt.
    @Test func blankNoteBecomesNil() {
        #expect(SessionNote(sessionID: UUID(), note: "  \n\t ").sanitized().note == nil)
        #expect(SessionNote(sessionID: UUID(), note: "").sanitized().note == nil)
        #expect(SessionNote(sessionID: UUID(), note: "  Passspiel \n").sanitized().note == "Passspiel")
    }

    /// Notiz auf `maxNoteLength` Zeichen begrenzt; genau die Grenze bleibt vollständig.
    @Test func noteIsLimited() {
        let limit = SessionNote.maxNoteLength
        let long = String(repeating: "ä", count: limit + 500)
        #expect(SessionNote(sessionID: UUID(), note: long).sanitized().note?.count == limit)
        let exact = String(repeating: "x", count: limit)
        #expect(SessionNote(sessionID: UUID(), note: exact).sanitized().note == exact)
    }

    /// Nur Kürzel aus `MatchRecord.positions` (exakt), alles andere fällt weg.
    @Test func unknownPositionIsDropped() {
        for code in MatchRecord.positions {
            #expect(SessionNote(sessionID: UUID(), position: code).sanitized().position == code)
        }
        for code in ["XX", "st", "", " ST", "Stürmer"] {
            #expect(SessionNote(sessionID: UUID(), position: code).sanitized().position == nil, "\(code)")
        }
    }

    /// Tags je einmal, in fester Reihenfolge (unabhängig von der Tipp-Reihenfolge).
    @Test func tagsAreUniqueInCaseOrder() {
        let note = SessionNote(sessionID: UUID(), tags: [.team, .technique, .team, .recovery, .technique]).sanitized()
        #expect(note.tags == [.technique, .recovery, .team])
    }

    @Test func sanitizedIsIdempotentAndKeepsKind() {
        let note = SessionNote(sessionID: UUID(), note: " a ", position: "ZM", tags: [.tactics, .tactics], kind: .individual)
        #expect(note.sanitized().sanitized() == note.sanitized())
        #expect(note.sanitized().kind == .individual)
    }

    /// Leer = nichts Eigenes angegeben → der Store löscht den Eintrag.
    @Test func isEmpty() {
        #expect(SessionNote(sessionID: UUID()).isEmpty)
        #expect(SessionNote(sessionID: UUID(), note: "   ").sanitized().isEmpty)
        #expect(SessionNote(sessionID: UUID(), position: "XX").sanitized().isEmpty)
        #expect(!SessionNote(sessionID: UUID(), note: "x").isEmpty)
        #expect(!SessionNote(sessionID: UUID(), position: "TW").isEmpty)
        #expect(!SessionNote(sessionID: UUID(), tags: [.recovery]).isEmpty)
        #expect(!SessionNote(sessionID: UUID(), kind: .teamTraining).isEmpty)
    }
}

// MARK: - Tolerantes Lesen

struct SessionNoteDecodingTests {
    private let id = UUID()

    private func decode(_ json: String) throws -> SessionNote {
        try JSONDecoder().decode(SessionNote.self, from: Data(json.utf8))
    }

    @Test func roundTrip() throws {
        let note = SessionNote(sessionID: id, note: "Abschluss", position: "ST", tags: [.technique, .team], kind: .individual,
                               updatedAt: Date(timeIntervalSinceReferenceDate: 815_000_123.5))
        #expect(try JSONDecoder().decode(SessionNote.self, from: JSONEncoder().encode(note)) == note)
    }

    /// Nur die ID: alles andere fehlt → leer, `updatedAt` = distantPast (nie „jetzt erfunden“).
    @Test func missingFieldsAreDefaults() throws {
        let note = try decode(#"{"sessionID":"\#(id.uuidString)"}"#)
        #expect(note.sessionID == id)
        #expect(note.isEmpty)
        #expect(note.updatedAt == .distantPast)
    }

    /// Neuere Version: unbekannte Tags/Art/Felder fallen weg, der Rest bleibt.
    @Test func unknownValuesAreDropped() throws {
        let note = try decode(#"{"sessionID":"\#(id.uuidString)","note":"x","tags":["technique","zukunft","team"],"kind":"warmup","mood":3}"#)
        #expect(note.note == "x")
        #expect(note.tags == [.technique, .team])
        #expect(note.kind == nil)
    }

    /// Falsche Typen einzelner Felder: Feld fehlt, Eintrag bleibt.
    @Test func wrongFieldTypesAreTolerated() throws {
        let note = try decode(#"{"sessionID":"\#(id.uuidString)","note":5,"tags":"technique","position":["ST"],"updatedAt":"gestern"}"#)
        #expect(note.isEmpty)
        #expect(note.updatedAt == .distantPast)
    }

    /// Ohne gültige ID kein Eintrag – der Schlüssel ist die einzige Verbindung zur Einheit.
    @Test func missingIDThrows() {
        #expect(throws: (any Error).self) { try decode(#"{"note":"x"}"#) }
        #expect(throws: (any Error).self) { try decode(#"{"sessionID":"keine-uuid","note":"x"}"#) }
    }
}

// MARK: - Art anwenden

struct SessionNoteApplyingTests {
    /// Nur Mannschaftstraining ↔ Individuell; jede andere Art bleibt, wie aufgezeichnet.
    @Test(arguments: ActivitySession.Kind.allCases)
    func onlyTrainingKindsChange(kind: ActivitySession.Kind) {
        var session = ActivitySession(training: training(), rating: nil)
        session.kind = kind
        for target in SessionNote.Kind.allCases {
            let applied = session.applying(note(session.id, kind: target))
            switch kind {
            case .teamTraining, .individual: #expect(applied.kind == target.activityKind, "\(kind) → \(target)")
            case .match, .friendly, .run, .other, .warmup: #expect(applied == session, "\(kind) bleibt")
            }
        }
    }

    @Test func noNoteOrNoKindChangesNothing() {
        let session = ActivitySession(training: training(), rating: nil)
        #expect(session.applying(nil) == session)
        #expect(session.applying(SessionNote(sessionID: session.id, note: "x", tags: [.team])) == session)
        #expect(session.applying(note(session.id, kind: .teamTraining)) == session) // schon Mannschaftstraining
    }

    /// PlayerPulse-Titel ist die Trainingsart → passt sich an; fremde Titel (Workout-App) bleiben.
    @Test func titleOnlyForPlayerPulse() {
        let own = ActivitySession(training: training(.training), rating: nil).applying(note(kind: .individual))
        #expect(own.kind == .individual)
        #expect(own.title == SessionType.individual.title)
        let back = ActivitySession(training: training(.individual), rating: nil).applying(note(kind: .teamTraining))
        #expect(back.title == SessionType.training.title)

        let foreign = appleWatchFootball()
        let applied = foreign.applying(note(foreign.id, kind: .individual))
        #expect(applied.kind == .individual)
        #expect(applied.title == foreign.title)
    }

    /// Health-Werte bleiben unberührt – nur Art (und ggf. Titel).
    @Test func measuredValuesStay() {
        let recorded = Training(id: UUID(), date: start, duration: 5400, distance: 8000, energy: 700, averageHR: 150,
                                maxHR: 190, session: SessionMetadata(type: .training, load: 250))
        let session = ActivitySession(training: recorded, rating: .rating(recorded.id, 6))
        let applied = session.applying(note(session.id, kind: .individual))
        #expect(applied.start == session.start && applied.duration == session.duration && applied.distance == session.distance)
        #expect(applied.heartRate == session.heartRate && applied.rating == session.rating && applied.energy == session.energy)
        #expect(applied.workoutID == session.workoutID && applied.id == session.id)
    }

    /// merge wendet die Angaben an: Art und Aufteilung der Belastung (LoadEntry.type) folgen, Spiele bleiben Spiele.
    @Test func mergeAppliesNotes() throws {
        let own = training(.training)
        let match = MatchRecord(date: start.addingTimeInterval(86_400 * 3), sessionMinutes: 90, rpe: 7)
        let notes = [own.id: note(own.id, kind: .individual), match.id: note(match.id, kind: .teamTraining)]
        let sessions = ActivitySession.merge(trainings: [own], workouts: [], matches: [match], ratings: [:], notes: notes)
        let session = try #require(sessions.first { $0.id == own.id })
        #expect(session.kind == .individual)
        #expect(session.load(.minutes)?.type == .individual)
        #expect(sessions.first { $0.id == match.id }?.kind == .match)
        // Ohne Notizen unverändert.
        #expect(ActivitySession.merge(trainings: [own], workouts: [], matches: [], ratings: [:]).first?.kind == .teamTraining)
    }
}

// MARK: - Store (sessionNotes.json)

@MainActor
final class SessionNoteStoreTests {
    private let directory = FileManager.default.temporaryDirectory.appending(path: "SessionNoteStoreTests-\(UUID().uuidString)")
    private var fileURL: URL { directory.appending(path: "sessionNotes.json") }

    deinit {
        try? FileManager.default.removeItem(at: directory)
    }

    private func relaunch() -> [UUID: SessionNote] {
        SessionNoteStore(fileURL: fileURL).notes
    }

    private func write(_ json: String) throws -> Data {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let bytes = Data(json.utf8)
        try bytes.write(to: fileURL)
        return bytes
    }

    private func backups() throws -> [URL] {
        try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent.hasPrefix("sessionNotes.corrupt-") }
    }

    @Test func missingFileMeansNoNotes() {
        let store = SessionNoteStore(fileURL: fileURL)
        #expect(store.notes.isEmpty)
        store.flush()
        #expect(!FileManager.default.fileExists(atPath: fileURL.path))
    }

    /// Gespeichert wird bereinigt, mit neuem Zeitstempel – im Speicher und nach dem Neustart gleich.
    @Test func saveStoresSanitizedAndSurvivesRelaunch() throws {
        let store = SessionNoteStore(fileURL: fileURL)
        let id = UUID()
        store.save(SessionNote(sessionID: id, note: " Torschuss ", position: "XX", tags: [.team, .technique], kind: .individual,
                               updatedAt: .distantPast))
        let saved = try #require(store.notes[id])
        #expect(saved.note == "Torschuss" && saved.position == nil && saved.tags == [.technique, .team] && saved.kind == .individual)
        #expect(saved.updatedAt > .distantPast)
        #expect(relaunch()[id] == saved)
    }

    /// Leere Angaben löschen den Eintrag – auch nach dem Neustart weg; andere Einträge bleiben.
    @Test func emptyNoteDeletes() {
        let store = SessionNoteStore(fileURL: fileURL)
        let keep = UUID(), drop = UUID()
        store.save(SessionNote(sessionID: keep, note: "bleibt"))
        store.save(SessionNote(sessionID: drop, tags: [.recovery]))
        store.save(SessionNote(sessionID: drop, note: "  "))
        #expect(store.notes[drop] == nil)
        #expect(relaunch()[drop] == nil)
        #expect(relaunch()[keep]?.note == "bleibt")
    }

    /// Gelöscht, während die Datei gesperrt war: Nach dem Entsperren (flush) kommt der Eintrag nicht aus der Datei zurück.
    @Test func deletedWhileLockedStaysDeleted() throws {
        let id = UUID(), other = UUID()
        let first = SessionNoteStore(fileURL: fileURL)
        first.save(SessionNote(sessionID: id, note: "alt"))
        first.save(SessionNote(sessionID: other, note: "andere"))
        func setPermissions(_ permissions: Int) throws {
            try FileManager.default.setAttributes([.posixPermissions: permissions], ofItemAtPath: fileURL.path)
        }
        try setPermissions(0o000)
        defer { try? setPermissions(0o644) }

        let store = SessionNoteStore(fileURL: fileURL)
        #expect(store.notes.isEmpty)
        store.save(SessionNote(sessionID: id))
        try setPermissions(0o644)
        #expect(relaunch()[id]?.note == "alt") // gesperrt: nichts überschrieben

        store.flush()
        #expect(store.notes[id] == nil)
        #expect(store.notes[other]?.note == "andere") // Datei unter den Speicher gemischt
        #expect(relaunch()[id] == nil)
        #expect(relaunch()[other]?.note == "andere")
    }

    /// Datei einer neueren Version / von Hand: unbekannte Felder und kaputte Einträge fallen weg, nichts beiseitegelegt.
    @Test func toleratesUnknownFieldsAndBadEntries() throws {
        let id = UUID()
        _ = try write(#"[{"sessionID":"\#(id.uuidString)","note":"x","tags":["zukunft","tactics"],"rating":{"a":1}},{"note":"ohne ID"},7]"#)
        let notes = relaunch()
        #expect(notes.count == 1)
        #expect(notes[id]?.note == "x")
        #expect(notes[id]?.tags == [.tactics])
        #expect(try backups().isEmpty)
    }

    /// Kaputtes JSON → leer, beiseitegelegt; neue Angaben werden wieder gespeichert.
    @Test func corruptFileIsMovedAside() throws {
        let bytes = try write(#"[{"sessionID":"#)
        let store = SessionNoteStore(fileURL: fileURL)
        #expect(store.notes.isEmpty)
        #expect(try backups().map { try Data(contentsOf: $0) } == [bytes])
        let id = UUID()
        store.save(SessionNote(sessionID: id, note: "neu"))
        #expect(relaunch()[id]?.note == "neu")
    }
}

// MARK: - RPE aus dem Formular

/// `SessionEditForm.rate` schreibt in die geteilten Stores der App – jeder Test nutzt eigene IDs und räumt danach auf.
@MainActor
struct SessionEditFormRateTests {
    /// Spiel ohne Uhr: RPE gehört in den Spiel-Datensatz, nicht in den FeedbackStore.
    @Test func matchWithoutWatchRatesMatchRecord() throws {
        let match = MatchRecord(date: start, sessionMinutes: 90)
        MatchStore.shared.save(match)
        defer { MatchStore.shared.delete(match.id) }
        let session = ActivitySession(match: match)

        SessionEditForm.rate(session, 7)
        #expect(MatchStore.shared.matches[match.id]?.rpe == 7)
        #expect(FeedbackStore.shared.feedback[session.id] == nil)
    }

    /// Workout (mit Uhr): iPhone-Bewertung im FeedbackStore, Quelle .phone, Art der Einheit.
    @Test func workoutRatesFeedbackFromPhone() throws {
        let session = ActivitySession(training: training(.individual), rating: nil)
        defer { FeedbackStore.shared.delete(session.id) }

        SessionEditForm.rate(session, 6)
        let feedback = try #require(FeedbackStore.shared.feedback[session.id])
        #expect(feedback.rpe == 6)
        #expect(feedback.source == .phone)
        #expect(feedback.type == .individual)
    }

    /// Ungültige RPE wird nirgends gespeichert.
    @Test func invalidRPEIsIgnored() {
        let session = ActivitySession(training: training(), rating: nil)
        defer { FeedbackStore.shared.delete(session.id) }
        SessionEditForm.rate(session, 11)
        SessionEditForm.rate(session, 0)
        #expect(FeedbackStore.shared.feedback[session.id] == nil)
    }
}
