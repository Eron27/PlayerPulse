import Foundation
import Testing
@testable import PlayerPulse

// Phase 7.12 (E37): Spielfelder und Zuordnungen in `pitches.json` über JSONFile – fehlt → leer, unlesbar → nie überschreiben,
// kaputt → beiseitelegen; ein einzelner kaputter Eintrag fällt weg, nie die ganze Datei. Gespeichert wird bereinigt.

private let munich = GeoPoint(latitude: 48.137, longitude: 11.575)

private func pitch(_ name: String, length: Double = 105, width: Double = 68, bearing: Double = 37) -> Pitch {
    Pitch(name: name, center: munich, length: length, width: width, bearing: bearing)
}

/// Jeder Test bekommt ein eigenes, noch nicht angelegtes Verzeichnis – wie Application Support beim ersten Start.
@MainActor
final class PitchStoreTests {
    private let directory = FileManager.default.temporaryDirectory.appending(path: "PitchStoreTests-\(UUID().uuidString)")
    private var fileURL: URL { directory.appending(path: "pitches.json") }

    deinit {
        try? FileManager.default.removeItem(at: directory)
    }

    private func relaunch() -> PitchStore { PitchStore(fileURL: fileURL) }

    private func write(_ json: String) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try Data(json.utf8).write(to: fileURL)
    }

    private func files() throws -> Set<String> {
        Set(try FileManager.default.contentsOfDirectory(atPath: directory.path))
    }

    private func setPermissions(_ permissions: Int) throws {
        try FileManager.default.setAttributes([.posixPermissions: permissions], ofItemAtPath: fileURL.path)
    }

    // MARK: Leer, Speichern, Neustart

    /// Keine Datei: keine Plätze, keine Zuordnungen – und es entsteht auch keine Datei.
    @Test func missingFileMeansEmpty() {
        let store = relaunch()
        #expect(store.pitches.isEmpty && store.assignments.isEmpty)
        #expect(store.pitch(for: UUID()) == nil)
        store.flush()
        #expect(!FileManager.default.fileExists(atPath: fileURL.path))
    }

    /// Gespeichert wird bereinigt, mit neuem Zeitstempel, nach Namen sortiert (natürliche Sortierung) – auch nach dem Neustart.
    @Test func saveSanitizesSortsAndSurvivesRelaunch() throws {
        let store = relaunch()
        var raw = pitch("  Allianz ", length: 500, width: 5, bearing: -90)
        raw.updatedAt = .distantPast
        let before = Date.now
        store.save(pitch("Platz 10"))
        store.save(pitch("platz 2"))
        store.save(raw)
        let after = Date.now

        #expect(store.pitches.map(\.name) == ["Allianz", "platz 2", "Platz 10"])
        let saved = try #require(store.pitches.first)
        #expect(saved.id == raw.id && saved.length == 130 && saved.width == 10 && saved.bearing == 270)
        #expect(store.pitches.allSatisfy { $0.updatedAt >= before && $0.updatedAt <= after })
        #expect(relaunch().pitches == store.pitches)
    }

    /// Unbrauchbare Geometrie wird nicht gespeichert – weder im Speicher noch auf der Platte.
    @Test func invalidGeometryIsNotSaved() {
        let store = relaunch()
        store.save(Pitch(name: "Mond", center: GeoPoint(latitude: 95, longitude: 0), length: 105, width: 68, bearing: 0))
        store.save(pitch("Kaputt", length: .nan))
        #expect(store.pitches.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: fileURL.path))
    }

    /// Gleiche ID = ändern: ersetzt, neu sortiert, Zuordnungen bleiben.
    @Test func editReplacesPitchWithSameID() throws {
        let store = relaunch()
        let a = pitch("A-Platz"), b = pitch("B-Platz")
        let session = UUID()
        store.save(a)
        store.save(b)
        store.assign(session, to: a.id)
        var edited = a
        edited.name = "Z-Platz"
        edited.bearing = 90
        store.save(edited)

        #expect(store.pitches.map(\.name) == ["B-Platz", "Z-Platz"])
        #expect(store.pitch(for: session)?.bearing == 90)
        let reloaded = relaunch()
        #expect(reloaded.pitches == store.pitches)
        #expect(reloaded.pitch(for: session)?.name == "Z-Platz")
    }

    // MARK: Zuordnungen

    /// Zuordnen (mit Angriff 1. Halbzeit), umhängen, mit nil lösen – jeweils dauerhaft.
    @Test func assignReassignAndUnassign() throws {
        let store = relaunch()
        let a = pitch("A"), b = pitch("B")
        let first = UUID(), second = UUID()
        store.save(a)
        store.save(b)
        store.assign(first, to: a.id, attack: .towardB)
        store.assign(second, to: b.id)

        var reloaded = relaunch()
        #expect(reloaded.pitch(for: first) == store.pitches.first { $0.id == a.id })
        #expect(reloaded.pitch(for: first) != nil)
        #expect(reloaded.assignments[first] == PitchAssignment(sessionID: first, pitchID: a.id, attack: .towardB))
        #expect(reloaded.assignments[second] == PitchAssignment(sessionID: second, pitchID: b.id, attack: nil))

        store.assign(first, to: b.id)          // umhängen, Angriff offen
        store.assign(second, to: nil)          // Zuordnung löschen
        reloaded = relaunch()
        #expect(reloaded.assignments == [first: PitchAssignment(sessionID: first, pitchID: b.id, attack: nil)])
        #expect(reloaded.pitch(for: first)?.id == b.id)
        #expect(reloaded.pitch(for: second) == nil)
        #expect(reloaded.pitches.count == 2) // Lösen löscht keinen Platz
    }

    /// Platz löschen entfernt genau seine Zuordnungen – andere Plätze und Einheiten bleiben.
    @Test func deletingPitchRemovesItsAssignments() {
        let store = relaunch()
        let a = pitch("A"), b = pitch("B")
        let s1 = UUID(), s2 = UUID(), s3 = UUID()
        store.save(a)
        store.save(b)
        store.assign(s1, to: a.id, attack: .towardA)
        store.assign(s2, to: a.id)
        store.assign(s3, to: b.id, attack: .towardB)
        store.delete(a.id)

        #expect(store.pitches.map(\.id) == [b.id])
        #expect(Set(store.assignments.keys) == [s3])
        #expect(store.pitch(for: s1) == nil && store.pitch(for: s2) == nil)
        let reloaded = relaunch()
        #expect(reloaded.pitches.map(\.id) == [b.id])
        #expect(reloaded.assignments == [s3: PitchAssignment(sessionID: s3, pitchID: b.id, attack: .towardB)])
    }

    // MARK: Datei-Robustheit

    /// Kaputte Einzeleinträge fallen einzeln weg (Datei bleibt, nichts beiseitegelegt): Platz ohne Mittelpunkt, Platz mit
    /// ungültigem Mittelpunkt, Zuordnung mit kaputter ID, Zuordnung zu unbekanntem bzw. weggefallenem Platz.
    /// Gelesenes wird bereinigt (Maße, Name), toleranter Angriff wird nil.
    @Test func brokenEntriesAreDroppedIndividually() throws {
        let good = UUID(), wide = UUID(), noCenter = UUID(), badCenter = UUID()
        let s1 = UUID(), s2 = UUID(), s3 = UUID(), s4 = UUID()
        try write("""
        {"pitches":[
          {"id":"\(good.uuidString)","center":{"latitude":48.1,"longitude":11.5},"length":100,"width":64,"bearing":37,"attack":"quer"},
          {"id":"\(noCenter.uuidString)","name":"Ohne Mitte","length":100,"width":64,"bearing":0},
          {"id":"\(wide.uuidString)","name":"Breit","center":{"latitude":48.2,"longitude":11.6},"length":500,"width":64,"bearing":-90},
          {"id":"\(badCenter.uuidString)","name":"Mond","center":{"latitude":123,"longitude":11.6},"length":100,"width":64,"bearing":0},
          "kein Platz"
        ],
        "assignments":[
          {"sessionID":"\(s1.uuidString)","pitchID":"\(good.uuidString)","attack":"towardA"},
          {"sessionID":"kaputt","pitchID":"\(good.uuidString)"},
          {"sessionID":"\(s2.uuidString)","pitchID":"\(UUID().uuidString)"},
          {"sessionID":"\(s3.uuidString)","pitchID":"\(noCenter.uuidString)"},
          {"sessionID":"\(s4.uuidString)","pitchID":"\(wide.uuidString)","attack":"seitlich"}
        ]}
        """)
        let store = relaunch()
        #expect(store.pitches.map(\.name) == ["Breit", "Spielfeld"])
        #expect(store.pitches.map(\.id) == [wide, good])
        #expect(store.pitches.first?.length == 130 && store.pitches.first?.bearing == 270)
        #expect(store.pitches.last?.attack == nil)
        #expect(store.assignments == [s1: PitchAssignment(sessionID: s1, pitchID: good, attack: .towardA),
                                      s4: PitchAssignment(sessionID: s4, pitchID: wide, attack: nil)])
        #expect(try files() == ["pitches.json"])
    }

    /// Falsche Typen auf oberster Ebene (Liste statt Objekt in einem Feld) → leer, aber nicht beiseitegelegt.
    @Test func wrongFieldTypesAreEmpty() throws {
        try write(#"{"pitches":5,"assignments":{"a":1},"future":[]}"#)
        let store = relaunch()
        #expect(store.pitches.isEmpty && store.assignments.isEmpty)
        #expect(try files() == ["pitches.json"])
    }

    /// Kaputte Datei → leer, Bytes beiseitegelegt; danach entsteht eine neue gültige Datei.
    @Test func corruptFileIsMovedAside() throws {
        let bytes = Data(#"{"pitches":[{"id":"#.utf8)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try bytes.write(to: fileURL)
        let store = relaunch()
        #expect(store.pitches.isEmpty)
        store.save(pitch("Neu"))
        #expect(relaunch().pitches.map(\.name) == ["Neu"])
        let backups = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent.hasPrefix("pitches.corrupt-") }
        #expect(try backups.map { try Data(contentsOf: $0) } == [bytes])
    }

    /// Unlesbar → während der Sperre nie überschreiben (auch nicht per flush).
    @Test func unreadableFileIsNeverOverwrittenWhileLocked() throws {
        let first = relaunch()
        first.save(pitch("Alt"))
        let bytes = try Data(contentsOf: fileURL)

        try setPermissions(0o000)
        defer { try? setPermissions(0o644) }
        let store = relaunch()
        #expect(store.pitches.isEmpty)
        store.save(pitch("Während der Sperre"))
        store.flush()
        try setPermissions(0o644)
        #expect(try Data(contentsOf: fileURL) == bytes)
    }

    /// Datei beim Start gesperrt, ohne Änderung: flush nach dem Entsperren lädt die gespeicherten Plätze.
    @Test func flushAfterUnlockLoadsFile() throws {
        let first = relaunch()
        let a = pitch("A")
        let session = UUID()
        first.save(a)
        first.assign(session, to: a.id)

        try setPermissions(0o000)
        defer { try? setPermissions(0o644) }
        let store = relaunch()
        #expect(store.pitches.isEmpty)
        try setPermissions(0o644)
        store.flush()
        #expect(store.pitches == first.pitches)
        #expect(store.pitch(for: session)?.id == a.id)
    }

    /// Ohne Änderungen schreibt flush nichts (Datei byte-gleich).
    @Test func flushWithoutChangesWritesNothing() throws {
        relaunch().save(pitch("A"))
        let bytes = try Data(contentsOf: fileURL)
        let store = relaunch()
        store.flush()
        #expect(try Data(contentsOf: fileURL) == bytes)
    }
}

// MARK: - Bekannte Fehler (Prove-It, Stand 7.12 – schlagen fehl, bis behoben)

@MainActor
final class PitchStoreKnownIssueTests {
    private let directory = FileManager.default.temporaryDirectory.appending(path: "PitchStoreKnownIssueTests-\(UUID().uuidString)")
    private var fileURL: URL { directory.appending(path: "pitches.json") }

    deinit {
        try? FileManager.default.removeItem(at: directory)
    }

    private func setPermissions(_ permissions: Int) throws {
        try FileManager.default.setAttributes([.posixPermissions: permissions], ofItemAtPath: fileURL.path)
    }

    /// Datenverlust: War `pitches.json` beim Start unlesbar (leere Liste) und wird dann ein Platz gespeichert, schreibt flush
    /// nach dem Entsperren NUR den Speicherstand – alle vorher gespeicherten Plätze und Zuordnungen sind weg.
    /// (`PitchStore.load`: `guard !unsaved else { return }` verwirft die Datei statt sie unterzumischen.)
    @Test func savingWhileLockedKeepsStoredPitches() throws {
        let first = PitchStore(fileURL: fileURL)
        let a = pitch("A"), b = pitch("B"), c = pitch("C")
        let session = UUID()
        first.save(a)
        first.save(b)
        first.assign(session, to: a.id, attack: .towardB)

        try setPermissions(0o000)
        defer { try? setPermissions(0o644) }
        let store = PitchStore(fileURL: fileURL)
        #expect(store.pitches.isEmpty)
        store.save(c) // Nutzer legt einen neuen Platz an – er hat nichts gelöscht
        try setPermissions(0o644)
        store.flush()

        let reloaded = PitchStore(fileURL: fileURL)
        #expect(Set(reloaded.pitches.map(\.id)) == [a.id, b.id, c.id])
        #expect(reloaded.assignments[session] == PitchAssignment(sessionID: session, pitchID: a.id, attack: .towardB))
    }
}
