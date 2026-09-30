import CoreLocation
import Foundation
import Testing
@testable import PlayerPulse

// Phase 7.5: Gerätetest – zeigt nur an, was angekommen ist. Geprüft wird, dass fehlende Daten als fehlend erscheinen
// (nie als ok) und dass Trainings keine Timeline brauchen.

private let start = Date(timeIntervalSinceReferenceDate: 815_000_000)

private func training(_ type: SessionType = .match, load: Double? = 210) -> Training {
    Training(id: UUID(), date: start, duration: 100 * 60, distance: 8000, energy: 900, averageHR: 150, maxHR: 185,
             session: SessionMetadata(type: type, load: load))
}

private func samples(_ speeds: [Double], accuracy: Double = 4) -> [SpeedSample] {
    speeds.enumerated().map { SpeedSample(date: start + TimeInterval($0.offset), speed: $0.element, speedAccuracy: 0.3, horizontalAccuracy: accuracy) }
}

private func status(_ lines: [DeviceCheck.Line], _ label: String) -> DeviceCheck.Status? {
    lines.first { $0.label == label }?.status
}

struct DeviceCheckTests {
    @Test func routeStatsCountSpeedAndAccuracy() {
        let stats = DeviceCheck.RouteStats(samples: samples([2, 3, -1, 4], accuracy: 5))
        #expect(stats.points == 4 && stats.withSpeed == 3)
        #expect(stats.speedShare == 0.75)
        #expect(stats.medianAccuracy == 5)
        let empty = DeviceCheck.RouteStats(samples: [])
        #expect(empty.points == 0 && empty.speedShare == nil && empty.medianAccuracy == nil)
    }

    /// Alles angekommen: jede Zeile ok.
    @Test func completeMatchIsAllOK() throws {
        let workout = training()
        var session = ActivitySession(training: workout, rating: nil)
        let timeline = MatchTimeline(activitySessionID: workout.id, events: [
            .init(date: start, kind: .warmupStart, source: .watch), .init(date: start + 1500, kind: .matchStart, source: .watch),
            .init(date: start + 6000, kind: .matchEnd, source: .watch),
        ])
        session.timeline = timeline
        let rating = try #require(TrainingFeedback(workoutID: workout.id, rpe: 7, date: start, type: .match))
        let lines = DeviceCheck.lines(session: session, rating: rating, timeline: timeline,
                                      route: DeviceCheck.RouteStats(samples: samples([2, 3, 4])),
                                      speedEntry: SprintStore.Entry(workoutID: workout.id, version: SpeedCleaning.version, maxSpeed: 8, date: start))
        #expect(lines.allSatisfy { $0.status == .ok }, "\(lines)")
        #expect(lines.contains { $0.value.contains("Aufwärmen, Anpfiff, Abpfiff") })
    }

    /// Nichts angekommen: fehlend bzw. wird geprüft – nie ok.
    @Test func missingDataIsNeverOK() {
        let session = ActivitySession(training: training(load: nil), rating: nil)
        let lines = DeviceCheck.lines(session: session, rating: nil, timeline: nil, route: nil, speedEntry: nil)
        #expect(status(lines, "HF-Belastung") == .missing)
        #expect(status(lines, "Route gespeichert") == .pending)
        #expect(status(lines, "RPE synchronisiert") == .missing)
        #expect(status(lines, "Timeline") == .missing)
        #expect(status(lines, "Sprint-Auswertung") == .pending)
        #expect(status(lines, "Workout in Apple Health") == .ok)
    }

    @Test func routeWithoutSpeedIsFlagged() {
        let session = ActivitySession(training: training(), rating: nil)
        let none = DeviceCheck.lines(session: session, rating: nil, timeline: nil,
                                     route: DeviceCheck.RouteStats(samples: samples([-1, -1, -1])), speedEntry: nil)
        #expect(status(none, "Route gespeichert") == .ok)
        #expect(status(none, "GPS-Geschwindigkeit") == .missing)
        let partial = DeviceCheck.lines(session: session, rating: nil, timeline: nil,
                                        route: DeviceCheck.RouteStats(samples: samples([2, -1])), speedEntry: nil)
        #expect(status(partial, "GPS-Geschwindigkeit") == .missing)
        let noRoute = DeviceCheck.lines(session: session, rating: nil, timeline: nil, route: DeviceCheck.RouteStats(samples: []), speedEntry: nil)
        #expect(status(noRoute, "Route gespeichert") == .missing)
        #expect(!noRoute.contains { $0.label == "GPS-Geschwindigkeit" })
        let unreadable = DeviceCheck.lines(session: session, rating: nil, timeline: nil, route: nil, routeUnreadable: true, speedEntry: nil)
        #expect(status(unreadable, "Route gespeichert") == .missing)
    }

    /// Trainings brauchen keine Timeline; ein Spiel mit Timeline ohne Abpfiff gilt als unvollständig.
    @Test func timelineOnlyForMatches() {
        let trainingSession = ActivitySession(training: training(.training), rating: nil)
        #expect(status(DeviceCheck.lines(session: trainingSession, rating: nil, timeline: nil, route: nil, speedEntry: nil), "Timeline") == .notNeeded)
        let match = training()
        var session = ActivitySession(training: match, rating: nil)
        let open = MatchTimeline(activitySessionID: match.id, events: [.init(date: start, kind: .matchStart, source: .watch)])
        session.timeline = open
        let lines = DeviceCheck.lines(session: session, rating: nil, timeline: open, route: nil, speedEntry: nil)
        #expect(status(lines, "Timeline") == .missing)
        #expect(lines.contains { $0.value.contains("unvollständig") })
    }

    @Test func noGPSSpeedInCacheIsMissing() {
        let session = ActivitySession(training: training(), rating: nil)
        let entry = SprintStore.Entry(workoutID: session.id, version: SpeedCleaning.version, maxSpeed: nil, date: start)
        #expect(status(DeviceCheck.lines(session: session, rating: nil, timeline: nil, route: nil, speedEntry: entry), "Sprint-Auswertung") == .missing)
    }

    @Test func reportListsEveryLineWithSymbol() {
        let lines = [DeviceCheck.Line(label: "A", value: "1", status: .ok), DeviceCheck.Line(label: "B", value: "2", status: .missing)]
        #expect(DeviceCheck.report(title: "Spiel", lines: lines) == "Spiel\n✓ A: 1\n✗ B: 2")
    }
}

// MARK: - Geschwindigkeits-Diagnose (Phase 7.10)

struct DeviceCheckSpeedTests {
    /// Rohwert, Kandidat, validierter Wert, Gründe, Positionsvergleich und die drei höchsten Rohpunkte – in dieser Reihenfolge.
    @Test func speedLinesExplainTheTopSpeed() {
        let diagnostics = SpeedCleaning.diagnose(samples([3, 3, 3, 5.2, 7.2, 3, 3, 4, 10.5, 4]))
        let lines = DeviceCheck.speedLines(diagnostics, positionMax: 8)
        #expect(lines.map(\.label) == ["Höchster Rohwert (GPS)", "Höchster plausibler Kandidat", "Validierte Höchstgeschwindigkeit",
                                        "Verworfen", "Aus Positionsabständen (Vergleich)", "Rohpunkt 1", "Rohpunkt 2", "Rohpunkt 3"])
        #expect(status(lines, "Validierte Höchstgeschwindigkeit") == .ok)
        #expect(lines[3].value.contains("1× Einzelspitze") && lines[3].value.contains("höchster verworfener Wert"))
        #expect(lines[5].value.contains("verworfen: Einzelspitze"))
        #expect(lines[6].value.hasSuffix("zählt"))
        #expect(DeviceCheck.speedLines(SpeedCleaning.diagnose(samples([3, 3, 3]))).first { $0.label == "Verworfen" }?.value == "nichts")
    }

    /// Ohne gültigen Top-Speed fehlt er sichtbar; eine leere Route bringt keine Diagnosezeilen.
    @Test func missingTopSpeedAndEmptyRoute() {
        #expect(status(DeviceCheck.speedLines(SpeedCleaning.diagnose(samples([8]))), "Validierte Höchstgeschwindigkeit") == .missing)
        let session = ActivitySession(training: training(), rating: nil)
        let lines = DeviceCheck.lines(session: session, rating: nil, timeline: nil, route: nil, speedEntry: nil, speed: SpeedCleaning.diagnose([]))
        #expect(!lines.contains { $0.label == "Validierte Höchstgeschwindigkeit" })
    }

    /// Positionsgeschwindigkeit nur zum Vergleich: aufeinanderfolgende gültige Punkte (≤ 2,5 s), nie über Lücken/Doppelte.
    @Test func positionMaxSpeed() {
        func location(_ seconds: TimeInterval, metersNorth: Double, accuracy: Double = 5) -> CLLocation {
            CLLocation(coordinate: CLLocationCoordinate2D(latitude: 48.137 + metersNorth / 111_195, longitude: 11.575), altitude: 520,
                       horizontalAccuracy: accuracy, verticalAccuracy: 3, timestamp: start.addingTimeInterval(seconds))
        }
        let run = [location(0, metersNorth: 0), location(1, metersNorth: 5), location(2, metersNorth: 11)]
        let expected = run[2].distance(from: run[1]) // ~6 m in 1 s
        #expect(DeviceCheck.positionMaxSpeed(run.reversed()) == expected)
        // Lücke 3 s, ungültige Genauigkeit und gleicher Zeitstempel zählen nicht.
        let noisy = [location(0, metersNorth: 0), location(3, metersNorth: 60), location(4, metersNorth: 200, accuracy: -1),
                     location(4, metersNorth: 61)]
        #expect(DeviceCheck.positionMaxSpeed(noisy) == noisy[3].distance(from: noisy[1]))
        #expect(DeviceCheck.positionMaxSpeed([]) == nil)
        #expect(DeviceCheck.positionMaxSpeed([location(0, metersNorth: 0)]) == nil)
    }
}
