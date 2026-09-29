import Foundation
import Testing
@testable import PlayerPulse

// Phase 6 (E32): `profile.json` über JSONFile (E22). Fehlt → kein Profil (alte Nutzer, alles wie bisher), unlesbar → nie
// überschreiben, kaputt → beiseitelegen. Gespeichert wird die bereinigte Fassung mit neuem Zeitstempel.

/// Jeder Test bekommt ein eigenes, noch nicht angelegtes Verzeichnis – wie Application Support beim ersten Start.
@MainActor
final class ProfileStoreTests {
    private let directory = FileManager.default.temporaryDirectory.appending(path: "ProfileStoreTests-\(UUID().uuidString)")
    private var fileURL: URL { directory.appending(path: "profile.json") }

    deinit {
        try? FileManager.default.removeItem(at: directory)
    }

    private func relaunch() -> PlayerProfile? {
        ProfileStore(fileURL: fileURL).profile
    }

    private func setPermissions(_ permissions: Int) throws {
        try FileManager.default.setAttributes([.posixPermissions: permissions], ofItemAtPath: fileURL.path)
    }

    private func write(_ profile: PlayerProfile) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try JSONEncoder().encode(profile).write(to: fileURL)
    }

    private func files() throws -> Set<String> {
        Set(try FileManager.default.contentsOfDirectory(atPath: directory.path))
    }

    private let profile = PlayerProfile(name: "Eron", heightCm: 182, positions: ["ZM"], preferredPosition: "ZM", strongFoot: .right,
                                        trainingFocus: ["speed"], maxHR: 196, restingHRBaseline: 52, vo2maxBaseline: 51.5)

    // MARK: Alte Daten ohne Profil

    /// Keine Datei (alle Nutzer vor Phase 6): kein Profil, und es entsteht auch keine Datei.
    @Test func missingFileMeansNoProfile() {
        let store = ProfileStore(fileURL: fileURL)
        #expect(store.profile == nil)
        store.flush()
        #expect(store.profile == nil)
        #expect(!FileManager.default.fileExists(atPath: fileURL.path))
    }

    // MARK: Erstellen, ändern

    /// Gespeichert wird die bereinigte Fassung mit neuem updatedAt – im Speicher und nach dem Neustart.
    @Test func saveStoresSanitizedProfileWithNewTimestamp() throws {
        var input = profile
        input.name = "  Eron \n"
        input.team = "   "
        input.heightCm = 500
        input.positions = [" ZM", "ZM", ""]
        input.updatedAt = .distantPast
        let store = ProfileStore(fileURL: fileURL)
        let before = Date.now
        store.save(input)
        let after = Date.now

        let saved = try #require(store.profile)
        #expect(saved.name == "Eron" && saved.team == nil && saved.heightCm == nil && saved.positions == ["ZM"])
        #expect(saved.updatedAt >= before && saved.updatedAt <= after)
        var expected = input.sanitized()
        expected.updatedAt = saved.updatedAt
        #expect(saved == expected)
        #expect(relaunch() == saved)
    }

    /// Profil ändern: erneut speichern ersetzt die alte Fassung, auch nach dem Neustart.
    @Test func editedProfileReplacesOldOne() throws {
        let store = ProfileStore(fileURL: fileURL)
        store.save(profile)
        let first = try #require(store.profile)
        var edited = first
        edited.team = "SV Neu"
        edited.maxHR = nil
        edited.positions = ["ST", "ZM"]
        store.save(edited)

        let second = try #require(store.profile)
        #expect(second.team == "SV Neu" && second.maxHR == nil && second.positions == ["ST", "ZM"])
        #expect(second.updatedAt >= first.updatedAt)
        #expect(relaunch() == second)
    }

    /// Leeres Profil speichern bleibt leer – fehlende Werte werden nie zu 0.
    @Test func emptyProfileStaysEmptyOnDisk() throws {
        let store = ProfileStore(fileURL: fileURL)
        store.save(PlayerProfile(name: " ", heightCm: 0, weightKg: 0, maxHR: 0, restingHRBaseline: 0, vo2maxBaseline: 0))
        let reloaded = try #require(relaunch())
        #expect(reloaded.isEmpty)
        #expect(reloaded.heightCm == nil && reloaded.weightKg == nil && reloaded.maxHR == nil)
        #expect(reloaded.restingHRBaseline == nil && reloaded.vo2maxBaseline == nil)
    }

    // MARK: Datei-Robustheit

    /// Kaputte Datei → kein Profil, beiseitelegen (Bytes erhalten), danach entsteht eine neue gültige Datei.
    @Test func corruptFileIsMovedAside() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let bytes = Data(#"{"name":"Er"#.utf8)
        try bytes.write(to: fileURL)
        let store = ProfileStore(fileURL: fileURL)
        #expect(store.profile == nil)
        store.save(profile)
        #expect(relaunch()?.name == "Eron")
        let backups = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent.hasPrefix("profile.corrupt-") }
        #expect(try backups.map { try Data(contentsOf: $0) } == [bytes])
    }

    /// Ein kaputtes Einzelfeld macht die Datei nicht kaputt: Rest bleibt, nichts wird beiseitegelegt.
    @Test func brokenFieldKeepsProfile() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try Data(#"{"name":"Eron","heightCm":"groß","strongFoot":"weak","trainingFocus":["mobility"],"performanceValues":[{"id":1}]}"#.utf8)
            .write(to: fileURL)
        let loaded = try #require(relaunch())
        #expect(loaded.name == "Eron" && loaded.heightCm == nil && loaded.strongFoot == nil)
        #expect(loaded.trainingFocus == ["mobility"] && loaded.performanceValues.isEmpty)
        #expect(loaded.updatedAt == .distantPast)
        #expect(try files() == ["profile.json"])
    }

    /// Unlesbar → nie überschreiben; wieder lesbar → die neuere (eben gespeicherte) Fassung wird geschrieben.
    @Test func unreadableFileIsNeverOverwritten() throws {
        ProfileStore(fileURL: fileURL).save(profile)
        let bytes = try Data(contentsOf: fileURL)

        try setPermissions(0o000)
        defer { try? setPermissions(0o644) }
        let store = ProfileStore(fileURL: fileURL)
        #expect(store.profile == nil)
        var whileLocked = profile
        whileLocked.team = "Während der Sperre"
        store.save(whileLocked)
        #expect(store.profile?.team == "Während der Sperre")
        store.flush() // noch gesperrt: nichts schreiben
        try setPermissions(0o644)
        #expect(try Data(contentsOf: fileURL) == bytes)

        store.flush()
        #expect(store.profile?.team == "Während der Sperre")
        #expect(relaunch() == store.profile)
    }

    /// Beim Nachladen gewinnt die neuere Fassung: Ist die Datei neuer als das, was während der Sperre im Speicher stand,
    /// übernimmt der Speicher die Datei (und nicht umgekehrt).
    @Test func flushKeepsNewerFileVersion() throws {
        var newer = profile
        newer.team = "Neuer in der Datei"
        newer.updatedAt = .now.addingTimeInterval(3600)
        try write(newer)

        try setPermissions(0o000)
        defer { try? setPermissions(0o644) }
        let store = ProfileStore(fileURL: fileURL)
        store.save(profile) // älter als die Datei
        try setPermissions(0o644)

        store.flush()
        #expect(store.profile == newer)
        #expect(relaunch() == newer)
    }

    /// Ausdrückliches Speichern gewinnt immer – auch gegen eine Datei mit (durch Uhrumstellung) jüngerem Zeitstempel.
    @Test func explicitSaveAfterUnlockWins() throws {
        var future = profile
        future.team = "Zukunft"
        future.updatedAt = .now.addingTimeInterval(3600)
        try write(future)

        try setPermissions(0o000)
        defer { try? setPermissions(0o644) }
        let store = ProfileStore(fileURL: fileURL)
        #expect(store.profile == nil)
        try setPermissions(0o644)

        var edit = profile
        edit.team = "Eingetragen"
        store.save(edit)
        #expect(store.profile?.team == "Eingetragen")
        #expect(relaunch()?.team == "Eingetragen")
    }

    /// Ohne ungespeicherte Änderungen schreibt flush nichts (die Datei bleibt byte-gleich).
    @Test func flushWithoutChangesWritesNothing() throws {
        var stored = profile
        stored.updatedAt = Date(timeIntervalSinceReferenceDate: 800_000_000)
        try write(stored)
        let bytes = try Data(contentsOf: fileURL)
        let store = ProfileStore(fileURL: fileURL)
        #expect(store.profile == stored)
        store.flush()
        #expect(try Data(contentsOf: fileURL) == bytes)
    }

    /// Andere Speicher im selben Verzeichnis bleiben unberührt – beim Speichern und beim Beiseitelegen einer kaputten Datei.
    @Test func otherStoresAreUntouched() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let others = ["feedback.json", "matches.json", "hidden.json", "wellness.json", "timelines.json"]
        let contents = Dictionary(uniqueKeysWithValues: others.map { ($0, Data("[\"\($0)\"]".utf8)) })
        for (name, data) in contents { try data.write(to: directory.appending(path: name)) }
        try Data("kaputt".utf8).write(to: fileURL)

        let store = ProfileStore(fileURL: fileURL)
        store.save(profile)
        store.flush()
        _ = relaunch()

        for (name, data) in contents { #expect(try Data(contentsOf: directory.appending(path: name)) == data) }
        let names = try files()
        #expect(names.isSuperset(of: Set(others).union(["profile.json"])))
        #expect(names.count == others.count + 2) // + profile.json + genau ein profile.corrupt-…
        #expect(names.contains { $0.hasPrefix("profile.corrupt-") })
    }

    /// Ein nicht-endlicher Leistungswert (NaN/∞) ließe JSONEncoder scheitern und das GANZE Profil nie speichern –
    /// `sanitized` verwirft ihn.
    @Test func nonFinitePerformanceValueDoesNotBlockSaving() {
        let store = ProfileStore(fileURL: fileURL)
        store.save(PlayerProfile(name: "Eron", performanceValues: [.init(id: UUID(), kind: "sprint30m", value: .nan, date: .now)]))
        #expect(relaunch()?.name == "Eron")
    }

    /// Alte Nutzer: andere Speicher vorhanden, profile.json nicht → kein Profil.
    @Test func existingDataWithoutProfileFile() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try Data("[]".utf8).write(to: directory.appending(path: "matches.json"))
        #expect(ProfileStore(fileURL: fileURL).profile == nil)
        #expect(try files() == ["matches.json"])
    }
}
