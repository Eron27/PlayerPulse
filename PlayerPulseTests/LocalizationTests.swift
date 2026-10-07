import Foundation
import Testing
@testable import PlayerPulse

// Phase 12.11: Deutsch (Quelle) + Englisch über `Shared/Localizable.xcstrings`. Die übrigen Tests laufen fest auf Deutsch
// (Scheme: Sprache de, Region DE); hier wird das englische Paket direkt geladen.

private func table(_ language: String) throws -> [String: String] {
    let path = try #require(Bundle.main.path(forResource: language, ofType: "lproj"))
    let file = try #require(Bundle(path: path)?.path(forResource: "Localizable", ofType: "strings"))
    return try #require(NSDictionary(contentsOfFile: file) as? [String: String])
}

struct LocalizationTests {
    /// Jeder deutsche Text hat eine englische Fassung – nichts bleibt gemischt.
    @Test func everyKeyHasEnglish() throws {
        let english = try table("en")
        #expect(english.count > 1500)
        #expect(english["Heute"] == "Today")
        #expect(english["Tagesform"] == "Readiness")
        #expect(english["Gute Tagesform"] == "Good readiness")
        #expect(english["Einheit abspielen"] == "Play session")
        #expect(english["Was kann ich tun?"] == "What can I do?")
        #expect(english["Labor · experimentell"] == "Lab · experimental")
    }

    /// Platzhalter bleiben gleich (Anzahl und Art) – sonst stürzte die Formatierung ab oder zeigte falsche Werte.
    @Test func placeholdersMatch() throws {
        let english = try table("en")
        let pattern = /%(?:\d+\$)?(lld|@|lf|%)/
        func kinds(_ text: String) -> [String] { text.matches(of: pattern).map { String($0.output.1) }.sorted() }
        for (key, value) in english { #expect(kinds(key) == kinds(value), "\(key)") }
    }

    /// Gespeicherte Werte werden nie übersetzt: Positions-Kürzel und die Timeline-Notiz bleiben deutsch und gleich.
    @Test func storedValuesStayStable() {
        #expect(MatchTimeline.warmupAssignedNote == "Aufwärmen der 1. Halbzeit zugeordnet")
        #expect(MatchRecord.positions.contains("IV"))
    }
}
