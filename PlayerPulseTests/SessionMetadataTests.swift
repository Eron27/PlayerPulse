import Foundation
import HealthKit
import Testing
#if canImport(UIKit)
import UIKit
#endif
@testable import PlayerPulse

/// SessionMetadata ist der Vertrag mit Apple Health: Was hier geschrieben wird, liegt dauerhaft in den Health-Daten.
struct SessionMetadataTests {
    private typealias Key = PlayerPulseMetadata

    private static let full = SessionMetadata(type: .match, load: 287.5)

    /// Wie aus HealthKit: Werte kommen als NSString/NSNumber zurück, nicht als Swift-Typen.
    private func stored(_ metadata: [String: Any]) throws -> [String: Any] {
        let data = try PropertyListSerialization.data(fromPropertyList: metadata, format: .binary, options: 0)
        return try #require(try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
    }

    /// Umbenennen macht alle vorhandenen Einträge unlesbar.
    @Test func metadataKeysNeverChange() {
        #expect(Key.load == "PlayerPulseLoad")
        #expect(Key.sessionType == "PlayerPulseSessionType")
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
        #expect(SessionMetadata(healthKit: old) == SessionMetadata(type: .training, load: 312))
        #expect(SessionMetadata(healthKit: nil) == SessionMetadata(type: .training, load: nil))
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
    }

    /// Gemessene 0 (HF da, aber kaum Belastung) ist ein Wert, kein „nicht gemessen“ – beide Grenzen gehören dazu.
    @Test func measuredZeroAndUpperBoundAreKept() {
        #expect(SessionMetadata(healthKit: [Key.load: NSNumber(value: 0)]).load == 0)
        #expect(SessionMetadata(healthKit: [Key.load: NSNumber(value: 100_000)]).load == 100_000)
    }

    /// Unbrauchbar heißt „nicht gemessen“ (nil), nicht 0 – und nie ein Absturz beim Runden (Int(NaN) / Int(1e300) trappen).
    @Test func invalidLoadMeansNotMeasured() {
        #expect(SessionMetadata(healthKit: [Key.load: "312"]).load == nil)
        for broken in [Double.nan, .infinity, -.infinity, 1e300, 100_000.5, -5, -0.5] {
            #expect(SessionMetadata(healthKit: [Key.load: NSNumber(value: broken)]).load == nil, "gelesen \(broken)")
        }
    }

    /// Das iPhone findet Workouts ohne HF-Messung nur über die Art: Sie wird immer geschrieben, die Belastung nie als Platzhalter.
    @Test func minimalEncodingWritesOnlyType() {
        let metadata = SessionMetadata().healthKitMetadata
        #expect(Set(metadata.keys) == [Key.sessionType])
        #expect(metadata[Key.sessionType] as? String == "training")
    }

    /// Gemessene 0 wird geschrieben – sonst wäre sie nach dem Lesen „nicht gemessen“.
    @Test func measuredZeroIsWritten() {
        let metadata = SessionMetadata(load: 0).healthKitMetadata
        #expect(Set(metadata.keys) == [Key.sessionType, Key.load])
        #expect(metadata[Key.load] as? Double == 0)
    }

    @Test func everyTypeSurvivesRoundTrip() throws {
        for type in SessionType.allCases {
            for load in [123, nil] as [Double?] {
                let session = SessionMetadata(type: type, load: load)
                #expect(SessionMetadata(healthKit: session.healthKitMetadata) == session)
                #expect(try SessionMetadata(healthKit: stored(session.healthKitMetadata)) == session)
            }
        }
    }

    /// HealthKit nimmt nur NSString/NSNumber (sonst Fehler beim Speichern auf der Watch) – also nur String, Int, Double,
    /// insbesondere kein eingepacktes Optional<Double>.
    @Test func allFieldsSurviveRoundTripAsHealthKitValues() throws {
        let encoded = Self.full.healthKitMetadata
        #expect(Set(encoded.keys) == [Key.sessionType, Key.load])
        for (key, value) in encoded {
            let valueType = type(of: value)
            #expect(valueType == String.self || valueType == Int.self || valueType == Double.self, "\(key): \(valueType)")
        }
        #expect(SessionMetadata(healthKit: encoded) == Self.full)
        #expect(try SessionMetadata(healthKit: stored(encoded)) == Self.full)
    }

    /// Phase 9 (E40): Testprotokoll am Workout – nur angehängt. Schlüssel und Rohwert stehen dauerhaft in Apple Health,
    /// geschrieben als Text (HealthKit nimmt nur NSString/NSNumber).
    @Test func testProtocolSurvivesRoundTrip() throws {
        #expect(Key.testProtocol == "PlayerPulseTestProtocol")
        #expect(SubmaxProtocol.id == "submax.v1")
        let submax = SessionMetadata(type: .individual, load: 14.5, test: SubmaxProtocol.id)
        let encoded = submax.healthKitMetadata
        #expect(Set(encoded.keys) == [Key.sessionType, Key.load, Key.testProtocol])
        #expect(encoded[Key.testProtocol] as? String == SubmaxProtocol.id)
        for (key, value) in encoded {
            let valueType = type(of: value)
            #expect(valueType == String.self || valueType == Int.self || valueType == Double.self, "\(key): \(valueType)")
        }
        #expect(SessionMetadata(healthKit: encoded) == submax)
        #expect(try SessionMetadata(healthKit: stored(encoded)) == submax)
    }

    /// Workouts vor Phase 9 (ohne Schlüssel) und normale Einheiten sind kein Test; ein Nicht-Text wird ignoriert.
    @Test func workoutsWithoutTestProtocolAreNoTest() {
        #expect(SessionMetadata(healthKit: ["PlayerPulseTitle": "Dienstagstraining", Key.load: NSNumber(value: 312.0)]).test == nil)
        #expect(SessionMetadata(healthKit: [Key.sessionType: "match", Key.load: NSNumber(value: 250.0)]).test == nil)
        #expect(SessionMetadata(healthKit: nil).test == nil)
        #expect(SessionMetadata(healthKit: [Key.testProtocol: NSNumber(value: 1)]).test == nil)
        #expect(SessionMetadata(type: .match, load: 200).healthKitMetadata[Key.testProtocol] == nil)
    }
}

/// Welche Health-Rechte die App anfragt. Watch und iPhone fragen denselben Satz an: Wer zuerst fragt, deckt beide ab.
struct HealthAccessTests {
    /// Heute angefragt: Workout mit Route schreiben und lesen, dazu Geburtsdatum für HFmax. Genau das, nicht mehr.
    @Test func trainingScopeCoversWorkoutWithRouteAndDateOfBirth() {
        let share: Set<HKSampleType> = [
            HKObjectType.workoutType(), HKQuantityType(.heartRate), HKQuantityType(.activeEnergyBurned),
            HKQuantityType(.distanceWalkingRunning), HKSeriesType.workoutRoute(),
        ]
        #expect(HealthAccess.training.share == share)
        #expect(HealthAccess.training.read == Set<HKObjectType>(share).union([HKCharacteristicType(.dateOfBirth)]))
    }

    /// Recovery ist vorbereitet, aber nicht angefragt: nur lesen, und nichts davon steckt im heutigen Satz.
    @Test func recoveryScopeIsReadOnlyAndNotPartOfTraining() {
        let recovery: Set<HKObjectType> = [
            HKCategoryType(.sleepAnalysis), HKQuantityType(.restingHeartRate),
            HKQuantityType(.heartRateVariabilitySDNN), HKQuantityType(.vo2Max),
        ]
        #expect(HealthAccess.recovery.share.isEmpty)
        #expect(HealthAccess.recovery.read.isSuperset(of: recovery))
        #expect(HealthAccess.training.read.isDisjoint(with: HealthAccess.recovery.read))
    }
}
