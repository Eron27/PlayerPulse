import Foundation
import Testing
@testable import PlayerPulse

// Phase 9.9 (E43): Übersicht anpassen – Reihenfolge, ein-/ausblenden, Standard. Gespeichert in dashboard.json.

struct DashboardLayoutTests {
    /// Rohwerte stehen in dashboard.json: nur anhängen, nie umbenennen.
    @Test func cardRawValuesAreStable() {
        #expect(DashboardCard.allCases.map(\.rawValue)
                == ["readiness", "wellness", "load", "week", "lastSession", "feedback", "performance", "tests", "sprints", "baseline"])
        #expect(Set(DashboardCard.allCases.map(\.title)).count == DashboardCard.allCases.count)
    }

    /// Standard: alle Karten in fester Reihenfolge, nur die Kalenderwoche aus.
    @Test func standardShowsEveryCardButWeek() {
        #expect(DashboardLayout.standard.order == DashboardCard.allCases)
        #expect(DashboardLayout.standard.hidden == [.week])
        #expect(DashboardLayout.standard.visible == DashboardCard.allCases.filter { $0 != .week })
        #expect(DashboardLayout.standard.sanitized() == .standard)
    }

    /// Navigation: Die Übersicht zeigt `visible` – genau die gewählte Reihenfolge ohne Ausgeblendete.
    @Test func visibleIsOrderWithoutHidden() {
        let layout = DashboardLayout(order: [.baseline, .readiness, .week, .load, .wellness, .lastSession, .feedback, .performance, .tests, .sprints],
                                     hidden: [.readiness, .tests])
        #expect(layout.visible == [.baseline, .week, .load, .wellness, .lastSession, .feedback, .performance, .sprints])
    }

    /// Alles ausgeblendet: leere Übersicht, aber keine Karte verloren.
    @Test func everythingHiddenKeepsOrder() {
        let layout = DashboardLayout(order: DashboardCard.allCases, hidden: Set(DashboardCard.allCases)).sanitized()
        #expect(layout.visible.isEmpty)
        #expect(layout.order == DashboardCard.allCases)
    }

    /// Doppelte Karten: das erste Vorkommen zählt, jede Karte genau einmal.
    @Test func duplicatesKeepFirstOccurrence() {
        let layout = DashboardLayout(order: [.load, .readiness, .load, .readiness] + DashboardCard.allCases, hidden: []).sanitized()
        #expect(layout.order.prefix(2) == [.load, .readiness])
        #expect(layout.order.count == DashboardCard.allCases.count)
        #expect(Set(layout.order) == Set(DashboardCard.allCases))
    }

    /// Fehlende Karte vorne im Standard → ganz vorne.
    @Test func missingFirstCardGoesToFront() {
        let layout = DashboardLayout(order: Array(DashboardCard.allCases.dropFirst()), hidden: []).sanitized()
        #expect(layout.order == DashboardCard.allCases)
    }

    /// Fehlende Karte hinter die letzte vorhandene Karte, die im Standard davor steht – auch bei eigener Reihenfolge.
    @Test func missingCardGoesBehindItsStandardPredecessor() {
        let custom: [DashboardCard] = [.baseline, .sprints, .readiness, .load, .week, .lastSession, .feedback, .performance, .tests]
        let layout = DashboardLayout(order: custom, hidden: []).sanitized()
        #expect(layout.order == [.baseline, .sprints, .readiness, .wellness, .load, .week, .lastSession, .feedback, .performance, .tests])
    }

    /// Neue Karten einer späteren Version (hier: Datei kennt nur die ersten 8) landen an ihrer Standardposition und sind sichtbar.
    @Test func newCardsAppearAtStandardPositionAndVisible() {
        let old = DashboardLayout(order: Array(DashboardCard.allCases.prefix(8)).reversed(), hidden: [.week]).sanitized()
        // Vorgänger von sprints im Standard ist tests (in der umgedrehten Liste vorn) → direkt dahinter, baseline hinter sprints.
        #expect(old.order == [.tests, .sprints, .baseline, .performance, .feedback, .lastSession, .week, .load, .wellness, .readiness])
        #expect(old.visible.contains(.sprints) && old.visible.contains(.baseline))
        #expect(old.hidden == [.week])
    }

    /// Leere Reihenfolge → Standardreihenfolge (nie eine leere Übersicht).
    @Test func emptyOrderBecomesStandardOrder() {
        #expect(DashboardLayout(order: [], hidden: [.wellness]).sanitized() == DashboardLayout(order: DashboardCard.allCases, hidden: [.wellness]))
    }

    @Test func sanitizedIsIdempotent() {
        let layouts = [DashboardLayout.standard,
                       DashboardLayout(order: [.load, .load, .baseline], hidden: [.load]),
                       DashboardLayout(order: [], hidden: [])]
        for layout in layouts {
            #expect(layout.sanitized().sanitized() == layout.sanitized())
        }
    }
}

// MARK: - Codable (tolerant)

struct DashboardLayoutCodableTests {
    private func decode(_ json: String) throws -> DashboardLayout {
        try JSONDecoder().decode(DashboardLayout.self, from: Data(json.utf8))
    }

    @Test func roundTripKeepsOrderAndHidden() throws {
        let layout = DashboardLayout(order: DashboardCard.allCases.reversed(), hidden: [.load, .tests])
        let data = try JSONEncoder().encode(layout)
        #expect(try JSONDecoder().decode(DashboardLayout.self, from: data) == layout)
        let object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: [String]])
        #expect(object["hidden"] == ["load", "tests"]) // sortiert → stabile Datei
        #expect(object["order"] == DashboardCard.allCases.reversed().map(\.rawValue))
    }

    /// Nur Reihenfolge (z. B. von Hand gekürzt): Reihenfolge gilt, fehlende Karten an Standardposition.
    @Test func onlyOrderKey() throws {
        let layout = try decode(#"{"order":["baseline","readiness"]}"#)
        #expect(layout.order == [.baseline, .readiness, .wellness, .load, .week, .lastSession, .feedback, .performance, .tests, .sprints])
    }

    /// Nur ausgeblendete Karten: Standardreihenfolge, die genannten Karten aus.
    @Test func onlyHiddenKey() throws {
        let layout = try decode(#"{"hidden":["wellness"]}"#)
        #expect(layout.order == DashboardCard.allCases)
        #expect(layout.hidden == [.wellness])
    }

    /// Karten einer neueren Version: unbekannt → fallen weg, Rest bleibt.
    @Test func unknownCardsAreDropped() throws {
        let layout = try decode(#"{"order":["load","zukunft","readiness"],"hidden":["zukunft","week"],"extra":1}"#)
        #expect(layout.order.filter { [.load, .readiness].contains($0) } == [.load, .readiness]) // eigene Reihenfolge bleibt
        #expect(Set(layout.order) == Set(DashboardCard.allCases))
        #expect(layout.order.count == DashboardCard.allCases.count)
        #expect(layout.hidden == [.week])
    }

    /// Falscher Typ eines Schlüssels: tolerant wie fehlend, nie ein Absturz.
    @Test func wrongValueTypesAreTolerated() throws {
        let layout = try decode(#"{"order":"readiness","hidden":7}"#)
        #expect(layout.order == DashboardCard.allCases)
        #expect(layout.hidden == DashboardLayout.standard.hidden) // unlesbar = fehlend → Standard
    }

    /// Fehlt „hidden“, gilt der Standard (Kalenderwoche aus); eine gespeicherte leere Liste bleibt leer.
    @Test func missingHiddenUsesStandard() throws {
        #expect(try decode(#"{"order":["load"]}"#).hidden == DashboardLayout.standard.hidden)
        #expect(try decode(#"{}"#).hidden == DashboardLayout.standard.hidden)
        #expect(try decode(#"{"hidden":[]}"#).hidden.isEmpty)
    }

    /// Kein Objekt → Fehler (die Datei gilt dann als kaputt und wird beiseitegelegt).
    @Test func wrongShapeThrows() {
        #expect(throws: (any Error).self) { try decode("[]") }
        #expect(throws: (any Error).self) { try decode("") }
    }
}

// MARK: - Store (dashboard.json)

@MainActor
final class DashboardLayoutStoreTests {
    private let directory = FileManager.default.temporaryDirectory.appending(path: "DashboardLayoutStoreTests-\(UUID().uuidString)")
    private var fileURL: URL { directory.appending(path: "dashboard.json") }

    deinit {
        try? FileManager.default.removeItem(at: directory)
    }

    private func relaunch() -> DashboardLayout {
        DashboardLayoutStore(fileURL: fileURL).layout
    }

    private func write(_ json: String) throws -> Data {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let bytes = Data(json.utf8)
        try bytes.write(to: fileURL)
        return bytes
    }

    private func backups() throws -> [URL] {
        try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent.hasPrefix("dashboard.corrupt-") }
    }

    /// Keine Datei (alle Nutzer vor 9.9): Standard, keine Datei angelegt.
    @Test func missingFileMeansStandard() {
        let store = DashboardLayoutStore(fileURL: fileURL)
        #expect(store.layout == .standard)
        store.flush()
        #expect(!FileManager.default.fileExists(atPath: fileURL.path))
    }

    /// Reihenfolge ändern (wie `onMove`) übersteht den Neustart.
    @Test func reorderSurvivesRelaunch() {
        let store = DashboardLayoutStore(fileURL: fileURL)
        var layout = store.layout
        layout.order.insert(layout.order.removeLast(), at: 0) // Normalwert nach oben (wie onMove)
        store.save(layout)
        #expect(store.layout.order.first == .baseline)
        #expect(relaunch() == store.layout)
        #expect(relaunch().visible.first == .baseline)
    }

    /// Ein-/ausblenden übersteht den Neustart; die Daten der Karte bleiben (nur Anzeige).
    @Test func hideAndShowSurviveRelaunch() {
        let store = DashboardLayoutStore(fileURL: fileURL)
        var layout = store.layout
        layout.hidden.insert(.readiness)
        layout.hidden.remove(.week)
        store.save(layout)
        #expect(relaunch().hidden == [.readiness])
        #expect(!relaunch().visible.contains(.readiness))
        #expect(relaunch().visible.contains(.week))
        #expect(relaunch().order == DashboardCard.allCases)
    }

    /// „Standard wiederherstellen“ ist ein normaler, gespeicherter Stand.
    @Test func restoreStandardSurvivesRelaunch() {
        let store = DashboardLayoutStore(fileURL: fileURL)
        store.save(DashboardLayout(order: DashboardCard.allCases.reversed(), hidden: [.load]))
        #expect(relaunch() != .standard)
        store.save(.standard)
        #expect(store.layout == .standard)
        #expect(relaunch() == .standard)
    }

    /// Gespeichert wird bereinigt: Duplikate weg, fehlende Karten ergänzt.
    @Test func saveStoresSanitized() {
        let store = DashboardLayoutStore(fileURL: fileURL)
        store.save(DashboardLayout(order: [.sprints, .readiness, .sprints], hidden: []))
        #expect(store.layout.order.filter { $0 == .sprints || $0 == .readiness } == [.sprints, .readiness])
        #expect(store.layout.order.count == DashboardCard.allCases.count)
        #expect(relaunch() == store.layout)
    }

    /// Kaputtes JSON → Standard, Bytes beiseitegelegt; danach entsteht eine neue gültige Datei.
    @Test func corruptFileIsMovedAside() throws {
        let bytes = try write(#"{"order":["load""#)
        let store = DashboardLayoutStore(fileURL: fileURL)
        #expect(store.layout == .standard)
        #expect(try backups().map { try Data(contentsOf: $0) } == [bytes])
        store.save(DashboardLayout(order: DashboardCard.allCases.reversed(), hidden: []))
        #expect(relaunch().order == DashboardCard.allCases.reversed())
    }

    /// Leere Datei (abgebrochenes Schreiben) zählt als kaputt – Standard, beiseitegelegt.
    @Test func emptyFileIsMovedAside() throws {
        _ = try write("")
        #expect(relaunch() == .standard)
        #expect(try backups().count == 1)
    }

    /// Unbekannte Karte in der Datei: tolerant gelesen, nichts beiseitegelegt.
    @Test func unknownCardInFileIsTolerated() throws {
        _ = try write(#"{"order":["zukunft","baseline","sprints"],"hidden":["week"]}"#)
        #expect(relaunch().order.filter { $0 == .baseline || $0 == .sprints } == [.baseline, .sprints])
        #expect(relaunch().order.count == DashboardCard.allCases.count)
        #expect(relaunch().hidden == [.week])
        #expect(try backups().isEmpty)
    }

    /// Unlesbar → nie überschreiben; wieder lesbar → die Änderung des Nutzers wird beim flush geschrieben.
    @Test func unreadableFileIsNeverOverwritten() throws {
        DashboardLayoutStore(fileURL: fileURL).save(DashboardLayout(order: DashboardCard.allCases.reversed(), hidden: []))
        let bytes = try Data(contentsOf: fileURL)
        func setPermissions(_ permissions: Int) throws {
            try FileManager.default.setAttributes([.posixPermissions: permissions], ofItemAtPath: fileURL.path)
        }
        try setPermissions(0o000)
        defer { try? setPermissions(0o644) }

        let store = DashboardLayoutStore(fileURL: fileURL)
        #expect(store.layout == .standard)
        let changed = DashboardLayout(order: DashboardCard.allCases, hidden: [.load])
        store.save(changed)
        #expect(store.layout == changed)
        try setPermissions(0o644)
        #expect(try Data(contentsOf: fileURL) == bytes)

        store.flush()
        #expect(relaunch() == changed)
    }
}
