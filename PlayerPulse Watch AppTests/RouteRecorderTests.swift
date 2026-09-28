import CoreLocation
import Foundation
import Testing
@testable import PlayerPulse_Watch_App

/// GPS-Route: nur Erfassung. Gespeichert wird roh, gefiltert erst in der Auswertung.
/// Nicht als Unit-Test prüfbar (HKWorkoutBuilder/CLLocationManager): Route-Builder erst beim ersten Punkt,
/// abgebrochenes/fehlgestartetes Workout verwirft die Route, stop() vor finishWorkout – nur auf dem Gerät.
@MainActor
struct RouteRecorderTests {
    private static let start = Date(timeIntervalSinceReferenceDate: 815_000_000)

    private func location(_ secondsAfterStart: TimeInterval, accuracy: CLLocationAccuracy = 5) -> CLLocation {
        CLLocation(coordinate: CLLocationCoordinate2D(latitude: 48.137, longitude: 11.575 + secondsAfterStart * 1e-5),
                   altitude: 520, horizontalAccuracy: accuracy, verticalAccuracy: 3,
                   timestamp: Self.start.addingTimeInterval(secondsAfterStart))
    }

    /// Identität statt Gleichheit: Punkte sollen unverändert durchgereicht werden.
    /// (Nicht `#expect(a.elementsEqual(b, by: ===))` – das meldete hier auch bei ungleichen Arrays Erfolg.)
    private func usable(_ locations: [CLLocation]) -> [ObjectIdentifier] {
        RouteRecorder.usable(locations, since: Self.start).map(ObjectIdentifier.init)
    }

    /// Nur „beim Verwenden“ oder „immer“ zeichnet auf. Ohne Berechtigung – auch unbekannte künftige Werte – keine Route.
    @Test func recordsOnlyWithLocationPermission() {
        let cases: [(CLAuthorizationStatus, Bool)] = [
            (.notDetermined, false), (.restricted, false), (.denied, false),
            (.authorizedWhenInUse, true), (.authorizedAlways, true),
            (CLAuthorizationStatus(rawValue: 99)!, false),
        ]
        for (status, canRecord) in cases {
            #expect(RouteRecorder.canRecord(status) == canRecord, "Status \(status.rawValue)")
        }
    }

    /// Schlechte Genauigkeit (auch 0 m und 500 m) und doppelte Zeitstempel bleiben drin, Reihenfolge und Objekte unverändert.
    @Test func keepsEveryValidPointSinceStartUnchanged() {
        let points = [location(0), location(1, accuracy: 0), location(2, accuracy: 500), location(3, accuracy: 65), location(3)]
        #expect(usable(points) == points.map(ObjectIdentifier.init))
    }

    /// Verworfen wird nur Ungültiges (Genauigkeit < 0) und Veraltetes (vor dem Start, z. B. zwischengespeichert).
    @Test func dropsOnlyInvalidAndStalePoints() {
        let kept = [location(0), location(1, accuracy: 120), location(3)]
        let batch = [location(-0.001), kept[0], location(1, accuracy: -1), kept[1], location(-600), location(2, accuracy: -0.5), kept[2]]
        #expect(usable(batch) == kept.map(ObjectIdentifier.init))
    }

    /// Keine Standortdaten (leer oder nur Unbrauchbares) → keine Punkte → kein Route-Builder, Workout unberührt.
    @Test func withoutUsablePointsThereIsNothingToStore() {
        #expect(usable([]).isEmpty)
        #expect(usable([location(-1), location(5, accuracy: -1)]).isEmpty)
    }
}
