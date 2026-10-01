import Foundation
import Testing
@testable import PlayerPulse

// Phase 9.9: Watch-Anzeige am iPhone bearbeiten – jede Operation liefert einen bereinigten Stand, nie leer, nie Verlust.

private let sparse = WorkoutDisplay(pages: [[.duration, .heartRate], [.topSpeed]])

/// Gültig wie gespeichert: 1…3 Seiten, je 1…4 Werte, jeder Wert höchstens einmal.
private func expectValid(_ display: WorkoutDisplay, _ comment: Comment? = nil, sourceLocation: SourceLocation = #_sourceLocation) {
    let fields = display.pages.flatMap { $0 }
    #expect((1...WorkoutDisplay.maxPages).contains(display.pages.count), comment, sourceLocation: sourceLocation)
    #expect(display.pages.allSatisfy { (1...WorkoutDisplay.maxFieldsPerPage).contains($0.count) }, comment, sourceLocation: sourceLocation)
    #expect(Set(fields).count == fields.count, comment, sourceLocation: sourceLocation)
    #expect(display.sanitized() == display, comment, sourceLocation: sourceLocation)
}

private func fields(_ display: WorkoutDisplay) -> Set<WorkoutField> {
    Set(display.pages.flatMap { $0 })
}

struct WorkoutDisplayLookupTests {
    @Test func pageOfField() {
        #expect(WorkoutDisplay.standard.page(of: .duration) == 0)
        #expect(WorkoutDisplay.standard.page(of: .sprintCount) == 1)
        #expect(WorkoutDisplay.standard.page(of: .averageSprintSpeed) == 2)
        #expect(sparse.page(of: .energy) == nil)
    }

    @Test func isFull() {
        #expect((0..<3).allSatisfy(WorkoutDisplay.standard.isFull))
        #expect(!sparse.isFull(0) && !sparse.isFull(1))
        #expect(!sparse.isFull(2) && !sparse.isFull(-1)) // unbekannte Seite ist nicht „voll“, aber auch kein Ziel
    }
}

struct WorkoutDisplayMovingTests {
    /// Wert ans Ende der Zielseite; Quelle verliert ihn.
    @Test func movesToEndOfTargetPage() {
        let moved = sparse.moving(.heartRate, toPage: 1)
        #expect(moved.pages == [[.duration], [.topSpeed, .heartRate]])
        expectValid(moved)
    }

    /// Volle Zielseite → unverändert (nie still verlieren, nie > 4).
    @Test func fullTargetPageChangesNothing() {
        #expect(WorkoutDisplay.standard.moving(.duration, toPage: 1) == .standard)
        let fullFirst = WorkoutDisplay(pages: [[.duration, .heartRate, .heartRateZone, .distance], [.topSpeed]])
        #expect(fullFirst.moving(.topSpeed, toPage: 0) == fullFirst)
    }

    /// Gleiche Seite, unbekannte Seite oder Wert, der nirgends steht → unverändert.
    @Test func invalidMovesChangeNothing() {
        #expect(sparse.moving(.duration, toPage: 0) == sparse)
        for page in [-1, 2, 3, 99] { #expect(sparse.moving(.duration, toPage: page) == sparse, "Seite \(page)") }
        #expect(sparse.moving(.energy, toPage: 1) == sparse)
    }

    /// Letzter Wert einer Seite verschoben → die leere Seite verschwindet, der Wert bleibt erhalten.
    @Test func movingLastFieldRemovesEmptyPageButKeepsField() {
        let moved = sparse.moving(.topSpeed, toPage: 0)
        #expect(moved.pages == [[.duration, .heartRate, .topSpeed]])
        #expect(fields(moved) == fields(sparse))
    }

    /// Alle Kombinationen: immer gültig, nie ein Wert verloren oder dazuerfunden.
    @Test(arguments: [WorkoutDisplay.standard, sparse, WorkoutDisplay(pages: [[.load]])])
    func everyMoveKeepsAllFields(display: WorkoutDisplay) {
        for field in WorkoutField.allCases {
            for page in -1...WorkoutDisplay.maxPages {
                let moved = display.moving(field, toPage: page)
                expectValid(moved, "\(field) → \(page)")
                #expect(fields(moved) == fields(display), "\(field) → \(page)")
            }
        }
    }
}

struct WorkoutDisplayPageTests {
    /// Startseite tauschen: Seite 2 wird Startseite, Rest rückt nach.
    @Test func movingPageToFront() {
        let moved = WorkoutDisplay.standard.movingPage(from: 2, to: 0)
        #expect(moved.pages == [WorkoutDisplay.standard.pages[2], WorkoutDisplay.standard.pages[0], WorkoutDisplay.standard.pages[1]])
        expectValid(moved)
        #expect(WorkoutDisplay.standard.movingPage(from: 0, to: 2).pages.last == WorkoutDisplay.standard.pages[0])
    }

    @Test func invalidPageMovesChangeNothing() {
        for (from, to) in [(0, 0), (1, 1), (-1, 0), (0, 3), (3, 0), (5, 5)] {
            #expect(WorkoutDisplay.standard.movingPage(from: from, to: to) == .standard, "\(from) → \(to)")
        }
    }

    /// Seite löschen: ihre Werte werden frei (wieder wählbar).
    @Test func removingPageFreesFields() {
        let removed = WorkoutDisplay.standard.removingPage(1)
        #expect(removed.pages == [WorkoutDisplay.standard.pages[0], WorkoutDisplay.standard.pages[2]])
        #expect(Set(removed.unused) == Set(WorkoutDisplay.standard.pages[1]))
        expectValid(removed)
    }

    /// Die letzte Seite bleibt immer; unbekannte Seite → unverändert.
    @Test func lastPageStays() {
        let single = WorkoutDisplay(pages: [[.duration]])
        #expect(single.removingPage(0) == single)
        #expect(WorkoutDisplay.standard.removingPage(3) == .standard)
        #expect(WorkoutDisplay.standard.removingPage(-1) == .standard)
        #expect(WorkoutDisplay.standard.removingPage(0).removingPage(0).removingPage(0).pages.count == 1)
    }

    /// Neue Seite mit dem ersten freien Wert; höchstens 3 Seiten.
    @Test func addingPage() {
        let added = sparse.addingPage()
        #expect(added.pages.count == 3)
        #expect(added.pages[2] == [sparse.unused[0]])
        expectValid(added)
        #expect(added.addingPage() == added)
        #expect(WorkoutDisplay.standard.addingPage() == .standard)
    }

    /// Gelöscht und neu angelegt: Werte bleiben eindeutig.
    @Test func removeThenAddStaysUnique() {
        var display = WorkoutDisplay.standard
        for _ in 0..<5 {
            display = display.removingPage(0).addingPage().addingPage()
            expectValid(display)
        }
    }
}

/// Bearbeitete Anzeige geht unverändert zur Watch (Context) und auf die Platte (Codable).
struct WorkoutDisplayEditingTransportTests {
    private static let edited = WorkoutDisplay.standard.removingPage(1).moving(.energy, toPage: 0).addingPage().movingPage(from: 2, to: 0)

    @Test func editedSurvivesContextAndCodable() throws {
        expectValid(Self.edited)
        #expect(WorkoutDisplay(context: Self.edited.context) == Self.edited)
        let data = try PropertyListSerialization.data(fromPropertyList: Self.edited.context, format: .binary, options: 0)
        let context = try #require(try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
        #expect(WorkoutDisplay(context: context) == Self.edited)
        #expect(try JSONDecoder().decode(WorkoutDisplay.self, from: JSONEncoder().encode(Self.edited)) == Self.edited)
    }

    /// Alte workoutDisplay.json (vor 9.9, gleiche Form): unverändert lesbar und danach bearbeitbar.
    @Test func oldFileIsEditable() throws {
        let old = #"{"pages":[["duration","heartRate","heartRateZone","distance","topSpeed"],["load"]]}"#
        let display = try JSONDecoder().decode(WorkoutDisplay.self, from: Data(old.utf8))
        #expect(display.pages == [[.duration, .heartRate, .heartRateZone, .distance], [.load]])
        let moved = display.moving(.load, toPage: 0)
        #expect(moved == display) // Startseite voll → nichts verloren
        #expect(display.moving(.duration, toPage: 1).pages == [[.heartRate, .heartRateZone, .distance], [.load, .duration]])
    }
}
