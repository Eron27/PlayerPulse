import Foundation
import Testing
import UIKit
@testable import PlayerPulse

// Phase 7.11 (E36): Watch-Anzeige als Seiten/Slots (`WorkoutDisplay`), am iPhone in `workoutDisplay.json` (JSONFile), per
// Application Context zusammen mit HFmax und Bestgeschwindigkeit an die Watch (`WatchSync.context`). Rohwerte stabil,
// tolerant gelesen (unbekannte Felder neuerer Versionen fallen weg), fehlend/kaputt → Standard, nie leer.

private let custom = WorkoutDisplay(pages: [[.sprintCount, .lastSprint], [.heartRate, .duration, .distance]])

// MARK: - Felder

struct WorkoutFieldTests {
    /// Gespeichert und übertragen – Rohwerte nie umbenennen, nur anhängen.
    @Test func rawValuesAreStable() {
        #expect(WorkoutField.allCases.map(\.rawValue) == [
            "duration", "heartRate", "heartRateZone", "distance", "currentSpeed", "topSpeed",
            "lastSprint", "sprintCount", "averageSprintSpeed", "averageSpeed", "energy", "load",
        ])
    }

    /// Nur die drei Live-Sprintwerte sind vorläufig; Titel eindeutig, Symbole existieren (SF Symbols).
    @Test func sprintFlagTitlesAndSymbols() {
        #expect(WorkoutField.allCases.filter(\.isSprint) == [.lastSprint, .sprintCount, .averageSprintSpeed])
        #expect(Set(WorkoutField.allCases.map(\.title)).count == WorkoutField.allCases.count)
        #expect(WorkoutField.allCases.filter { UIImage(systemName: $0.symbol) == nil }.isEmpty)
    }
}

// MARK: - Seiten und Slots

struct WorkoutDisplayTests {
    /// Standard: 3 Seiten à 4, jedes der 12 Felder genau einmal – also nichts mehr frei; schon bereinigt.
    @Test func standardUsesEveryFieldOnce() {
        let standard = WorkoutDisplay.standard
        #expect(standard.pages.count == WorkoutDisplay.maxPages)
        #expect(standard.pages.allSatisfy { $0.count == WorkoutDisplay.maxFieldsPerPage })
        #expect(Set(standard.pages.flatMap { $0 }) == Set(WorkoutField.allCases))
        #expect(standard.unused.isEmpty)
        #expect(standard.sanitized() == standard)
    }

    /// Doppeltes zählt einmal – das erste Vorkommen bleibt, auch über Seiten hinweg; Reihenfolge bleibt.
    @Test func duplicatesKeepFirstOccurrence() {
        let display = WorkoutDisplay(pages: [[.heartRate, .duration, .heartRate], [.duration, .distance], [.heartRate]])
        #expect(display.sanitized().pages == [[.heartRate, .duration], [.distance]])
    }

    /// Höchstens 4 Werte pro Seite (die ersten vier).
    @Test func atMostFourFieldsPerPage() {
        let display = WorkoutDisplay(pages: [[.duration, .heartRate, .heartRateZone, .distance, .energy, .load]])
        #expect(display.sanitized().pages == [[.duration, .heartRate, .heartRateZone, .distance]])
    }

    /// Leere Seiten fallen weg und zählen nicht zu den höchstens 3 Seiten; die vierte Seite fällt weg.
    @Test func emptyPagesDropThenAtMostThreePages() {
        let display = WorkoutDisplay(pages: [[], [.duration], [], [.heartRate], [.distance], [.energy]])
        #expect(display.sanitized().pages == [[.duration], [.heartRate], [.distance]])
    }

    /// Bleibt nichts übrig → Standard, nie eine leere Anzeige.
    @Test func nothingLeftFallsBackToStandard() {
        #expect(WorkoutDisplay(pages: []).sanitized() == .standard)
        #expect(WorkoutDisplay(pages: [[], [], []]).sanitized() == .standard)
    }

    /// Bereinigen ist idempotent (gespeichert = angezeigt = übertragen).
    @Test func sanitizedIsIdempotent() {
        let messy = WorkoutDisplay(pages: [[.load, .load], [], [.duration, .heartRate, .heartRateZone, .distance, .energy], [.topSpeed], [.energy]])
        let once = messy.sanitized()
        #expect(once.sanitized() == once)
        #expect(once.pages == [[.load], [.duration, .heartRate, .heartRateZone, .distance], [.topSpeed]])
    }

    /// „Wert hinzufügen“: alle Felder, die auf keiner Seite stehen – in der festen Reihenfolge der Felder.
    @Test func unusedFieldsInCaseOrder() {
        #expect(custom.unused == [.heartRateZone, .currentSpeed, .topSpeed, .averageSprintSpeed, .averageSpeed, .energy, .load])
        #expect(WorkoutDisplay(pages: []).unused == WorkoutField.allCases)
    }
}

// MARK: - Codable (workoutDisplay.json)

struct WorkoutDisplayCodableTests {
    private func decode(_ json: String) throws -> WorkoutDisplay {
        try JSONDecoder().decode(WorkoutDisplay.self, from: Data(json.utf8))
    }

    /// Format `{"pages": [["duration", …], …]}` mit Rohwerten; Rundreise verlustfrei.
    @Test func encodesRawValuesAndRoundTrips() throws {
        let data = try JSONEncoder().encode(custom)
        let object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(Set(object.keys) == ["pages"])
        #expect(object["pages"] as? [[String]] == [["sprintCount", "lastSprint"], ["heartRate", "duration", "distance"]])
        #expect(try JSONDecoder().decode(WorkoutDisplay.self, from: data) == custom)
    }

    /// Datei einer neueren Version: unbekannte Felder und Zusatzschlüssel fallen weg, der Rest bleibt (bereinigt).
    @Test func unknownFieldsAreDropped() throws {
        let display = try decode(#"{"pages":[["duration","zukunft"],["zukunft"],["distance","duration"]],"version":2}"#)
        #expect(display.pages == [[.duration], [.distance]])
    }

    /// Gelesen wird bereinigt: Doppeltes, zu viele Werte/Seiten.
    @Test func decodingSanitizes() throws {
        let display = try decode(#"{"pages":[["load","load"],["duration","heartRate","heartRateZone","distance","energy"],["topSpeed"],["energy"]]}"#)
        #expect(display.pages == [[.load], [.duration, .heartRate, .heartRateZone, .distance], [.topSpeed]])
    }

    /// Nur Unbekanntes oder leer → Standard.
    @Test func onlyUnknownFallsBackToStandard() throws {
        #expect(try decode(#"{"pages":[["zukunft"],[]]}"#) == .standard)
        #expect(try decode(#"{"pages":[]}"#) == .standard)
    }

    /// Falsche Form ist ein Lesefehler (der Store legt die Datei dann beiseite und zeigt den Standard).
    @Test func wrongShapeThrows() {
        #expect(throws: (any Error).self) { try decode("{}") }
        #expect(throws: (any Error).self) { try decode(#"{"pages":"duration"}"#) }
        #expect(throws: (any Error).self) { try decode(#"{"pages":[[1,2]]}"#) }
    }
}

// MARK: - Application Context (iPhone → Watch)

struct WorkoutDisplayContextTests {
    /// Übertragen wird eine Property List – wie WatchConnectivity und UserDefaults auf der Watch.
    private func throughPropertyList(_ context: [String: Any]) throws -> [String: Any] {
        let data = try PropertyListSerialization.data(fromPropertyList: context, format: .binary, options: 0)
        return try #require(try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
    }

    /// Schlüssel "workoutDisplay" mit [[String]]; Rundreise auch durch die Property List.
    @Test func roundTrip() throws {
        #expect(Set(custom.context.keys) == ["workoutDisplay"])
        #expect(custom.context["workoutDisplay"] as? [[String]] == [["sprintCount", "lastSprint"], ["heartRate", "duration", "distance"]])
        #expect(WorkoutDisplay(context: custom.context) == custom)
        #expect(WorkoutDisplay(context: try throughPropertyList(custom.context)) == custom)
        #expect(WorkoutDisplay(context: WorkoutDisplay.standard.context) == .standard)
    }

    /// Fehlender Schlüssel oder falscher Typ → nil (die Watch behält ihren Stand).
    @Test func missingOrWrongTypeIsNil() {
        #expect(WorkoutDisplay(context: [:]) == nil)
        #expect(WorkoutDisplay(context: ["maxHR": 196.0]) == nil)
        #expect(WorkoutDisplay(context: ["workoutDisplay": "duration"]) == nil)
        #expect(WorkoutDisplay(context: ["workoutDisplay": ["duration", "heartRate"]]) == nil)
        #expect(WorkoutDisplay(context: ["workoutDisplay": [[1, 2]]]) == nil)
    }

    /// Neuere iPhone-Version: unbekannte Felder fallen weg, bereinigt; nur Unbekanntes → Standard (nicht leer).
    @Test func unknownFieldsAndSanitizing() {
        let context: [String: Any] = ["workoutDisplay": [["heartRate", "zukunft", "heartRate"], ["zukunft"], ["load"]]]
        #expect(WorkoutDisplay(context: context)?.pages == [[.heartRate], [.load]])
        #expect(WorkoutDisplay(context: ["workoutDisplay": [["zukunft"]]]) == .standard)
        #expect(WorkoutDisplay(context: ["workoutDisplay": [[String]]()]) == .standard)
    }
}

// MARK: - Store (workoutDisplay.json)

/// Jeder Test bekommt ein eigenes, noch nicht angelegtes Verzeichnis – wie Application Support beim ersten Start.
@MainActor
final class WorkoutDisplayStoreTests {
    private let directory = FileManager.default.temporaryDirectory.appending(path: "WorkoutDisplayStoreTests-\(UUID().uuidString)")
    private var fileURL: URL { directory.appending(path: "workoutDisplay.json") }

    deinit {
        try? FileManager.default.removeItem(at: directory)
    }

    private func relaunch() -> WorkoutDisplay {
        WorkoutDisplayStore(fileURL: fileURL).display
    }

    private func write(_ json: String) throws -> Data {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let bytes = Data(json.utf8)
        try bytes.write(to: fileURL)
        return bytes
    }

    private func backups() throws -> [URL] {
        try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent.hasPrefix("workoutDisplay.corrupt-") }
    }

    /// `save` meldet die Anzeige an `WatchSync` – geprüft, danach den Stand der App wiederhergestellt.
    private func save(_ display: WorkoutDisplay, in store: WorkoutDisplayStore) {
        let synced = WatchSync.display
        store.save(display)
        #expect(WatchSync.display == store.display)
        WatchSync.display = synced
    }

    /// Keine Datei (alle Nutzer vor 7.11): Standard, und es entsteht auch keine Datei.
    @Test func missingFileMeansStandard() {
        let store = WorkoutDisplayStore(fileURL: fileURL)
        #expect(store.display == .standard)
        store.flush()
        #expect(!FileManager.default.fileExists(atPath: fileURL.path))
    }

    /// Gespeichert wird die bereinigte Fassung – im Speicher, auf der Platte und nach dem Neustart.
    @Test func saveStoresSanitizedAndSurvivesRelaunch() {
        let store = WorkoutDisplayStore(fileURL: fileURL)
        save(WorkoutDisplay(pages: [[.sprintCount, .sprintCount, .topSpeed], [], [.load]]), in: store)
        #expect(store.display.pages == [[.sprintCount, .topSpeed], [.load]])
        #expect(relaunch() == store.display)
    }

    /// Erneut speichern ersetzt; „Standard wiederherstellen“ ist ebenfalls ein normaler, gespeicherter Stand.
    @Test func laterSaveReplacesEarlierOne() {
        let store = WorkoutDisplayStore(fileURL: fileURL)
        save(custom, in: store)
        #expect(relaunch() == custom)
        save(.standard, in: store)
        #expect(relaunch() == .standard)
    }

    /// Kaputte Datei → Standard, Bytes beiseitegelegt; danach entsteht eine neue gültige Datei.
    @Test func corruptFileIsMovedAsideAndStandardShown() throws {
        let bytes = try write(#"{"pages":[["duration""#)
        let store = WorkoutDisplayStore(fileURL: fileURL)
        #expect(store.display == .standard)
        #expect(try backups().map { try Data(contentsOf: $0) } == [bytes])
        #expect(!FileManager.default.fileExists(atPath: fileURL.path))
        save(custom, in: store)
        #expect(relaunch() == custom)
    }

    /// Gültiges JSON in falscher Form zählt als kaputt (Standard, beiseitegelegt) – nie eine leere Anzeige.
    @Test func wrongShapeCountsAsCorrupt() throws {
        let bytes = try write(#"{"seiten":[["duration"]]}"#)
        #expect(relaunch() == .standard)
        #expect(try backups().map { try Data(contentsOf: $0) } == [bytes])
    }

    /// Datei einer neueren Version mit unbekannten Feldern: tolerant gelesen, nichts beiseitegelegt.
    @Test func unknownFieldsInFileAreTolerated() throws {
        _ = try write(#"{"pages":[["zukunft","heartRate"],["zukunft"]]}"#)
        #expect(relaunch().pages == [[.heartRate]])
        #expect(try backups().isEmpty)
    }

    /// Unlesbar → nie überschreiben (Standard angezeigt); wieder lesbar → die Änderung des Nutzers wird geschrieben.
    @Test func unreadableFileIsNeverOverwritten() throws {
        save(custom, in: WorkoutDisplayStore(fileURL: fileURL))
        let bytes = try Data(contentsOf: fileURL)
        func setPermissions(_ permissions: Int) throws {
            try FileManager.default.setAttributes([.posixPermissions: permissions], ofItemAtPath: fileURL.path)
        }
        try setPermissions(0o000)
        defer { try? setPermissions(0o644) }

        let store = WorkoutDisplayStore(fileURL: fileURL)
        #expect(store.display == .standard)
        let changed = WorkoutDisplay(pages: [[.load]])
        save(changed, in: store)
        #expect(store.display == changed)
        try setPermissions(0o644)
        #expect(try Data(contentsOf: fileURL) == bytes)

        store.flush()
        #expect(relaunch() == changed)
    }
}

// MARK: - WatchSync: ein gemeinsamer Context

/// Der Application Context ersetzt jeweils den ganzen vorigen – HFmax, Bestgeschwindigkeit und Anzeige müssen also immer
/// zusammen drinstehen und einzeln lesbar bleiben. Die globalen Werte werden danach wiederhergestellt.
@MainActor
struct WatchSyncContextTests {
    private func throughPropertyList(_ context: [String: Any]) throws -> [String: Any] {
        let data = try PropertyListSerialization.data(fromPropertyList: context, format: .binary, options: 0)
        return try #require(try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
    }

    private func withSync(maxHR: Reference<Double>?, sprintBest: Double?, display: WorkoutDisplay,
                          _ body: () throws -> Void) rethrows {
        let before = (WatchSync.maxHR, WatchSync.sprintBest, WatchSync.display)
        defer { (WatchSync.maxHR, WatchSync.sprintBest, WatchSync.display) = before }
        (WatchSync.maxHR, WatchSync.sprintBest, WatchSync.display) = (maxHR, sprintBest, display)
        try body()
    }

    /// Alle drei Teile im selben Dictionary, keiner überschreibt einen anderen, alle nach der Übertragung lesbar.
    @Test func mixedContextKeepsAllThreeParts() throws {
        let reference = Reference(value: 196.0, source: .profile, date: Date(timeIntervalSince1970: 1_790_000_000))
        try withSync(maxHR: reference, sprintBest: 8.6, display: custom) {
            let context = WatchSync.context
            #expect(context.count == MaxHeartRate.context(reference).count + LiveSprints.context(best: 8.6).count + custom.context.count)
            let received = try throughPropertyList(context)
            #expect(MaxHeartRate.reference(context: received) == reference)
            #expect(LiveSprints.best(context: received) == 8.6)
            #expect(WorkoutDisplay(context: received) == custom)
        }
    }

    /// Ohne HFmax und Bestwert: nur die Anzeige – die Watch liest dann keine HFmax und keine Sprintschwelle (nichts geschätzt).
    @Test func missingPartsStayMissing() throws {
        try withSync(maxHR: nil, sprintBest: nil, display: .standard) {
            let received = try throughPropertyList(WatchSync.context)
            #expect(Set(received.keys) == ["workoutDisplay"])
            #expect(MaxHeartRate.reference(context: received) == nil)
            #expect(LiveSprints.best(context: received) == nil)
            #expect(WorkoutDisplay(context: received) == .standard)
        }
    }
}

struct WorkoutDisplayOverflowTests {
    /// Ein 5. Wert einer vollen Seite fällt dort weg, bleibt aber auf einer späteren Seite erhalten.
    @Test func fifthFieldSurvivesOnLaterPage() {
        let display = WorkoutDisplay(pages: [[.duration, .heartRate, .heartRateZone, .distance, .energy], [.energy]]).sanitized()
        #expect(display.pages == [[.duration, .heartRate, .heartRateZone, .distance], [.energy]])
    }
}
