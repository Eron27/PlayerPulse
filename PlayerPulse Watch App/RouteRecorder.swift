import CoreLocation
import HealthKit
import OSLog

/// GPS während eines Workouts – nur Datenerfassung, keine Auswertung (Sprint, Heatmap, Platz folgen später).
/// Die Punkte gehen ungefiltert als HKWorkoutRoute ans Workout; HealthKit hängt sie beim Speichern selbst an.
/// Ohne Berechtigung oder ohne Punkte entsteht keine Route – das Workout selbst bleibt davon immer unberührt.
final class RouteRecorder: NSObject, CLLocationManagerDelegate {
    private let manager = CLLocationManager()
    private var builder: HKWorkoutBuilder?
    /// seriesBuilder(for:) legt den Route-Builder beim ersten Aufruf an; hier einmal geholt und gehalten.
    private var routeBuilder: HKWorkoutRouteBuilder?
    private var start = Date.distantPast
    /// Gespeicherte Punkte der laufenden/letzten Aufzeichnung – für den Gerätetest in der Zusammenfassung.
    private(set) var pointCount = 0
    /// Live-Anzeige (Geschwindigkeit): dieselben Punkte, die in die Route gehen.
    var onSamples: (([SpeedSample]) -> Void)?

    var isAuthorized: Bool { Self.canRecord(manager.authorizationStatus) }

    func start(for builder: HKWorkoutBuilder, at start: Date) {
        self.builder = builder
        self.start = start
        routeBuilder = nil
        pointCount = 0
        manager.delegate = self
        manager.activityType = .fitness
        manager.desiredAccuracy = kCLLocationAccuracyBest
        switch manager.authorizationStatus {
        case .notDetermined:
            manager.requestWhenInUseAuthorization() // Updates starten nach der Antwort (didChangeAuthorization)
        case let status where Self.canRecord(status):
            manager.startUpdatingLocation()
        default:
            Log.route.notice("Kein Standortzugriff – Training ohne Route")
        }
    }

    func stop() {
        manager.stopUpdatingLocation()
        builder = nil
        routeBuilder = nil
    }

    static func canRecord(_ status: CLAuthorizationStatus) -> Bool {
        status == .authorizedWhenInUse || status == .authorizedAlways
    }

    /// Verwirft nur Ungültiges (negative Genauigkeit) und Punkte von vor dem Start (zwischengespeicherte Position).
    /// Alles andere bleibt roh erhalten – gefiltert wird erst bei der Auswertung, dann auch rückwirkend änderbar.
    static func usable(_ locations: [CLLocation], since start: Date) -> [CLLocation] {
        locations.filter { $0.horizontalAccuracy >= 0 && $0.timestamp >= start }
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let status = manager.authorizationStatus
        Task { @MainActor in
            guard builder != nil, Self.canRecord(status) else { return }
            self.manager.startUpdatingLocation()
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        Task { @MainActor in insert(locations) }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        Log.route.error("Standortfehler: \(error.localizedDescription, privacy: .public)")
    }

    private func insert(_ locations: [CLLocation]) {
        let points = Self.usable(locations, since: start)
        // Route-Builder erst beim ersten brauchbaren Punkt: ohne Punkte keine (leere) Route am Workout.
        guard !points.isEmpty, let builder else { return }
        if routeBuilder == nil {
            routeBuilder = builder.seriesBuilder(for: .workoutRoute()) as? HKWorkoutRouteBuilder
        }
        // Direkt in Aufrufreihenfolge einfügen (nicht über einzelne Tasks, die sich überholen könnten).
        pointCount += points.count
        onSamples?(points.map { SpeedSample(date: $0.timestamp, speed: $0.speed, speedAccuracy: $0.speedAccuracy, horizontalAccuracy: $0.horizontalAccuracy) })
        routeBuilder?.insertRouteData(points) { _, error in
            if let error { Log.route.error("Routenpunkte nicht gespeichert: \(error.localizedDescription, privacy: .public)") }
        }
    }
}
