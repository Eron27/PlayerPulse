import Foundation
import Testing
#if canImport(UIKit)
import UIKit
#endif
@testable import PlayerPulse

/// SessionMetadata ist der Vertrag mit Apple Health: Was hier geschrieben wird, liegt dauerhaft in den Health-Daten.
struct SessionMetadataTests {
    private typealias Key = PlayerPulseMetadata

    private static let full = SessionMetadata(
        type: .match, load: 287.5, opponent: "FC Musterstadt", position: "Linksverteidiger", notes: "Knie zwickt\nnach 60 min", rpe: 8
    )

    /// Wie aus HealthKit: Werte kommen als NSString/NSNumber zurück, nicht als Swift-Typen.
    private func stored(_ metadata: [String: Any]) throws -> [String: Any] {
        let data = try PropertyListSerialization.data(fromPropertyList: metadata, format: .binary, options: 0)
        return try #require(try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
    }

    /// Umbenennen macht alle vorhandenen Einträge unlesbar.
    @Test func metadataKeysNeverChange() {
        #expect(Key.load == "PlayerPulseLoad")
        #expect(Key.sessionType == "PlayerPulseSessionType")
        #expect(Key.opponent == "PlayerPulseOpponent")
        #expect(Key.position == "PlayerPulsePosition")
        #expect(Key.notes == "PlayerPulseNotes")
        #expect(Key.rpe == "PlayerPulseRPE")
    }

    /// Rohwerte stehen in Apple Health: nur anhängen, nie umbenennen.
    @Test func sessionTypesAreStableAndLabelled() {
        #expect(SessionType.allCases.map(\.rawValue) == ["training", "match", "friendly", "individual"])
        #expect(SessionType.allCases.map(\.title) == ["Training", "Spiel", "Testspiel", "Individuelles Training"])
        for type in SessionType.allCases {
            #expect(type.id == type.rawValue)
            #if canImport(UIKit)
            #expect(UIImage(systemName: type.symbol) != nil, "SF Symbol \(type.symbol)")
            #endif
        }
    }

    /// Phase 1–3 schrieb nur Titel und Belastung; alle Einheiten damals waren Trainings.
    @Test func readsWorkoutsFromPhase1to3AsTraining() {
        let old: [String: Any] = ["PlayerPulseTitle": "Dienstagstraining", "PlayerPulseLoad": NSNumber(value: 312.0)]
        #expect(SessionMetadata(healthKit: old) == SessionMetadata(type: .training, load: 312, opponent: nil, position: nil, notes: nil, rpe: nil))
        #expect(SessionMetadata(healthKit: nil) == SessionMetadata(type: .training, load: 0, opponent: nil, position: nil, notes: nil, rpe: nil))
        #expect(SessionMetadata(healthKit: [:]) == SessionMetadata(healthKit: nil))
    }

    /// Nur exakte Rohwerte zählen. Eine unbekannte Art (z. B. von einer neueren Watch-Version) wird Training, nicht verworfen.
    @Test func unknownOrMalformedTypeFallsBackToTraining() {
        let values: [Any] = ["tournament", "Match", "", NSNumber(value: 1)]
        for value in values {
            let decoded = SessionMetadata(healthKit: [Key.sessionType: value, Key.load: NSNumber(value: 50.0)])
            #expect(decoded.type == .training, "\(value)")
            #expect(decoded.load == 50, "\(value)")
        }
    }

    /// HealthKit liefert NSNumber, je nach Speicherweg als Ganz- oder Kommazahl.
    @Test func loadAcceptsAnyHealthKitNumber() {
        #expect(SessionMetadata(healthKit: [Key.load: NSNumber(value: 312)]).load == 312)
        #expect(SessionMetadata(healthKit: [Key.load: NSNumber(value: 312.5)]).load == 312.5)
        #expect(SessionMetadata(healthKit: [Key.load: "312"]).load == 0)
        // Fremde oder kaputte Werte dürfen die Anzeige nicht zum Absturz bringen (Int(NaN) / Int(1e300) trappen).
        for broken in [Double.nan, .infinity, -.infinity, 1e300, -5] {
            #expect(SessionMetadata(healthKit: [Key.load: NSNumber(value: broken)]).load == 0, "gelesen \(broken)")
        }
    }

    @Test func rpeIsOnlyValidFromOneToTen() {
        let read: [(value: Any, rpe: Int?)] = [
            (NSNumber(value: 1), 1), (NSNumber(value: 10), 10), (NSNumber(value: 7.0), 7),
            (NSNumber(value: 0), nil), (NSNumber(value: 11), nil), (NSNumber(value: -3), nil), (NSNumber(value: 7.5), nil), ("7", nil),
        ]
        for (value, rpe) in read {
            #expect(SessionMetadata(healthKit: [Key.rpe: value]).rpe == rpe, "gelesen \(value)")
        }

        let written: [(rpe: Int, stored: Int?)] = [(0, nil), (1, 1), (10, 10), (11, nil)]
        for (rpe, stored) in written {
            #expect(SessionMetadata(rpe: rpe).healthKitMetadata[Key.rpe] as? Int == stored, "geschrieben \(rpe)")
        }
    }

    /// Ränder werden abgeschnitten, Zeilenumbrüche im Text bleiben; leer heißt „keine Angabe“ – in beide Richtungen.
    @Test func textIsTrimmedAndBlankMeansNone() {
        let decoded = SessionMetadata(healthKit: [
            Key.opponent: "  FC Musterstadt \n",
            Key.position: " \n\t ",
            Key.notes: "Knie zwickt\nnach 60 min",
        ])
        #expect(decoded.opponent == "FC Musterstadt")
        #expect(decoded.position == nil)
        #expect(decoded.notes == "Knie zwickt\nnach 60 min")
        #expect(SessionMetadata(healthKit: [Key.notes: ""]).notes == nil)
        #expect(SessionMetadata(healthKit: [Key.notes: NSNumber(value: 5)]).notes == nil)

        let encoded = SessionMetadata(opponent: "  FC Musterstadt \n", position: "   ", notes: "").healthKitMetadata
        #expect(encoded[Key.opponent] as? String == "FC Musterstadt")
        #expect(encoded[Key.position] == nil)
        #expect(encoded[Key.notes] == nil)
    }

    /// Das iPhone findet Workouts nur über den Belastungs-Schlüssel: Er muss immer geschrieben werden, auch bei 0.
    @Test func minimalEncodingWritesOnlyTypeAndLoad() {
        let metadata = SessionMetadata().healthKitMetadata
        #expect(Set(metadata.keys) == [Key.sessionType, Key.load])
        #expect(metadata[Key.sessionType] as? String == "training")
        #expect(metadata[Key.load] as? Double == 0)
    }

    @Test func everyTypeSurvivesRoundTrip() throws {
        for type in SessionType.allCases {
            let session = SessionMetadata(type: type, load: 123)
            #expect(SessionMetadata(healthKit: session.healthKitMetadata) == session)
            #expect(try SessionMetadata(healthKit: stored(session.healthKitMetadata)) == session)
        }
    }

    /// HealthKit nimmt nur NSString/NSNumber (sonst Fehler beim Speichern auf der Watch) – also nur String, Int, Double.
    @Test func allFieldsSurviveRoundTripAsHealthKitValues() throws {
        let encoded = Self.full.healthKitMetadata
        #expect(encoded.count == 6)
        for (key, value) in encoded {
            let valueType = type(of: value)
            #expect(valueType == String.self || valueType == Int.self || valueType == Double.self, "\(key): \(valueType)")
        }
        #expect(SessionMetadata(healthKit: encoded) == Self.full)
        #expect(try SessionMetadata(healthKit: stored(encoded)) == Self.full)
    }
}
