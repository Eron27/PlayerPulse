import Foundation
import Testing
@testable import PlayerPulse

// Phase 9.9 (E43): Übersicht anpassen – Reihenfolge, ein-/ausblenden, Standard. Gespeichert in dashboard.json.
// Phase 10 (E44): neue erste Karte „Heute für dich“ (insights). Die Tests prüfen die Regel („neue Karte an ihrer
// Standardposition“) statt fester Indizes; `phase99` = die Karten, die eine Datei aus Phase 9.9 kennen kann.

/// Karten bis Phase 9.9 in Standardreihenfolge – alles außer der in Phase 10 ergänzten Karte.
private let phase99 = DashboardCard.allCases.filter { $0 != .insights }

struct DashboardLayoutTests {
    /// Rohwerte stehen in dashboard.json: nie umbenennen. „insights“ kam in Phase 10 neu hinzu und steht im Standard vorn.
    @Test func cardRawValuesAreStable() {
        #expect(phase99.map(\.rawValue)
                == ["readiness", "wellness", "load", "week", "lastSession", "feedback", "performance", "tests", "sprints", "baseline"])
        #expect(DashboardCard.allCases.map(\.rawValue) == ["insights"] + phase99.map(\.rawValue))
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
        #expect(layout.order.filter { $0 != .insights }
                == [.baseline, .sprints, .readiness, .wellness, .load, .week, .lastSession, .feedback, .performance, .tests])
        #expect(layout.order.first == .insights) // ohne Vorgänger im Standard → ganz vorn
    }

    /// Neue Karten einer späteren Version (hier: Datei kennt nur die ersten 8 aus Phase 9.9) landen an ihrer Standardposition
    /// und sind sichtbar.
    @Test func newCardsAppearAtStandardPositionAndVisible() {
        let old = DashboardLayout(order: Array(phase99.prefix(8)).reversed(), hidden: [.week]).sanitized()
        // Vorgänger von sprints im Standard ist tests (in der umgedrehten Liste vorn) → direkt dahinter, baseline hinter sprints;
        // insights hat keinen Vorgänger → ganz vorn.
        #expect(old.order == [.insights, .tests, .sprints, .baseline, .performance, .feedback, .lastSession, .week, .load, .wellness, .readiness])
        #expect(old.visible.contains(.sprints) && old.visible.contains(.baseline) && old.visible.contains(.insights))
        #expect(old.hidden == [.week])
    }

    /// Phase 10: „Heute für dich“ ist im Standard die erste sichtbare Karte.
    @Test func insightsIsFirstInStandard() {
        #expect(DashboardLayout.standard.order.first == .insights)
        #expect(DashboardLayout.standard.visible.first == .insights)
    }

    /// Alter Stand (Phase 9.9) in Standard- oder eigener Reihenfolge: insights vorn ergänzt, sonst alles unverändert.
    @Test func phase99LayoutsGetInsightsInFront() {
        let orders: [[DashboardCard]] = [phase99, phase99.reversed(), [.baseline, .load, .readiness]]
        for order in orders {
            let layout = DashboardLayout(order: order, hidden: [.week, .tests]).sanitized()
            #expect(layout.order.first == .insights)
            #expect(layout.order.filter(order.contains) == order) // eigene Reihenfolge bleibt
            #expect(layout.order.count == DashboardCard.allCases.count)
            #expect(layout.visible.first == .insights)
            #expect(layout.hidden == [.week, .tests])
        }
    }

    /// Bewusst ausgeblendet bleibt ausgeblendet – auch an erster Stelle.
    @Test func hiddenInsightsStayHidden() {
        let layout = DashboardLayout(order: DashboardCard.allCases, hidden: [.insights]).sanitized()
        #expect(layout.order.first == .insights)
        #expect(layout.visible.first == .readiness)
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
        #expect(layout.order.filter { $0 != .insights }
                == [.baseline, .readiness, .wellness, .load, .week, .lastSession, .feedback, .performance, .tests, .sprints])
        #expect(layout.order.first == .insights)
    }

    /// Echte dashboard.json aus Phase 9.9 (ohne „insights“): Karte vorn ergänzt und sichtbar, eigene Auswahl bleibt.
    @Test func phase99FileWithoutInsights() throws {
        let layout = try decode(#"{"order":["readiness","wellness","load","week","lastSession","feedback","performance","tests","sprints","baseline"],"hidden":["week","feedback"]}"#)
        #expect(layout.order == [.insights] + phase99)
        #expect(layout.hidden == [.week, .feedback])
        #expect(layout.visible.first == .insights)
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

    /// Alte dashboard.json (Phase 9.9) beim Start: insights vorn, Datei unverändert und nicht beiseitegelegt.
    @Test func phase99FileGetsInsightsOnRelaunch() throws {
        let bytes = try write(#"{"order":["baseline","sprints","readiness"],"hidden":["week"]}"#)
        let layout = relaunch()
        #expect(layout.visible.first == .insights)
        #expect(Array(layout.order.prefix(4)) == [.insights, .baseline, .sprints, .readiness])
        #expect(layout.hidden == [.week])
        #expect(try Data(contentsOf: fileURL) == bytes) // erst beim nächsten Speichern geschrieben
        #expect(try backups().isEmpty)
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

// MARK: - Abschnitte der Heute-Seite (Phase 12.2, E51)

/// Gespeichert bleibt die Kartenliste – Abschnitte werden abgeleitet. Alte Dateien bleiben gültig.
struct DashboardSectionTests {
    /// Jede Karte gehört zu genau einem Abschnitt; die Zuordnung aus der Migration.
    @Test func everyCardMapsToItsSection() {
        #expect(DashboardSection.today.cards == [.insights, .readiness, .wellness])
        #expect(DashboardSection.week.cards == [.load, .week, .feedback])
        #expect(DashboardSection.performance.cards == [.performance, .tests, .sprints])
        #expect(DashboardSection.recent.cards == [.lastSession])
        #expect(DashboardSection.trends.cards == [.baseline])
        #expect(DashboardSection.allCases.flatMap(\.cards).count == DashboardCard.allCases.count)
    }

    /// Standard: Diese Woche · Leistung · Zuletzt · Trends, alle sichtbar (Woche über die Belastung, obwohl Kalenderwoche aus).
    @Test func standardShowsAllSectionsInOrder() {
        #expect(DashboardLayout.standard.sectionOrder == [.week, .performance, .recent, .trends])
        #expect(DashboardLayout.standard.visibleSections == [.week, .performance, .recent, .trends])
    }

    /// Echte Datei aus Phase 9.9 mit eigener Reihenfolge und ausgeblendeten Karten → Abschnitte folgen der ersten Karte.
    @Test func oldCustomFileMapsToSections() throws {
        let json = #"{"order":["baseline","lastSession","sprints","readiness","load","week","feedback","performance","tests","wellness"],"hidden":["week","feedback","load"]}"#
        let layout = try JSONDecoder().decode(DashboardLayout.self, from: Data(json.utf8))
        #expect(layout.sectionOrder == [.trends, .recent, .performance, .week])
        // Woche: alle drei Karten aus → Abschnitt aus; nichts gelöscht.
        #expect(layout.visibleSections == [.trends, .recent, .performance])
        #expect(layout.hidden == [.week, .feedback, .load])
        #expect(layout.order.count == DashboardCard.allCases.count)
    }

    /// Eine einzelne sichtbare Karte hält den Abschnitt sichtbar (z. B. nur „Sprints“ an).
    @Test func oneVisibleCardKeepsSectionVisible() {
        let layout = DashboardLayout(order: DashboardCard.allCases, hidden: [.performance, .tests])
        #expect(layout.isVisible(.performance))
    }

    /// „Heute“ ist Pflicht – auch wenn alte Dateien Bereitschaft/Insights ausgeblendet haben.
    @Test func todayAlwaysVisibleAndNotHideable() {
        let layout = DashboardLayout(order: DashboardCard.allCases, hidden: [.insights, .readiness, .wellness])
        #expect(layout.isVisible(.today))
        #expect(layout.setting(.today, visible: false) == layout)
        #expect(!layout.sectionOrder.contains(.today))
    }

    @Test func hidingAndShowingASectionTogglesAllItsCards() {
        let hiddenWeek = DashboardLayout.standard.setting(.week, visible: false)
        #expect(hiddenWeek.hidden.isSuperset(of: [.load, .week, .feedback]))
        #expect(!hiddenWeek.isVisible(.week))
        let shown = hiddenWeek.setting(.week, visible: true)
        #expect(shown.isVisible(.week) && shown.hidden.isDisjoint(with: [.load, .week, .feedback]))
    }

    /// Verschieben schreibt die Kartenliste blockweise neu – Heute vorn, Kartenreihenfolge innerhalb bleibt, nichts geht verloren.
    @Test func movingSectionsRewritesCardBlocks() {
        let moved = DashboardLayout.standard.movingSections(fromOffsets: [3], toOffset: 0) // Trends nach vorn
        #expect(moved.sectionOrder == [.trends, .week, .performance, .recent])
        #expect(moved.order == [.insights, .readiness, .wellness, .baseline, .load, .week, .feedback, .performance, .tests, .sprints, .lastSession])
        #expect(moved.hidden == DashboardLayout.standard.hidden)
        // Rundreise über die Datei: dieselben Abschnitte.
        let data = try? JSONEncoder().encode(moved)
        let reread = data.flatMap { try? JSONDecoder().decode(DashboardLayout.self, from: $0) }
        #expect(reread?.sectionOrder == moved.sectionOrder)
    }
}

struct DashboardSectionDefaultOrderTests {
    /// Unveränderte alte Standardliste (Datei aus Phase 9.9/10): neue Standardfolge, obwohl „Letzte Einheit“ dort vor
    /// „Performance“ steht. Eigene Reihenfolgen werden wie gespeichert abgeleitet.
    @Test func untouchedStandardFileGetsNewDefaultOrder() throws {
        let json = #"{"order":["insights","readiness","wellness","load","week","lastSession","feedback","performance","tests","sprints","baseline"],"hidden":["week"]}"#
        let layout = try JSONDecoder().decode(DashboardLayout.self, from: Data(json.utf8))
        #expect(layout == .standard)
        #expect(layout.sectionOrder == [.week, .performance, .recent, .trends])
        // Eigene Liste (Normalwert vor Letzter Einheit vor Performance) → so abgeleitet, fehlende Karten an Standardposition.
        let custom = DashboardLayout(order: [.baseline, .lastSession, .performance], hidden: []).sanitized()
        #expect(custom.order != DashboardCard.allCases)
        #expect(custom.sectionOrder == [.week, .trends, .recent, .performance])
    }
}
