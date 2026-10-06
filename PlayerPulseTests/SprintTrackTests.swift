import Foundation
import Testing
@testable import PlayerPulse

// E61: Sprints auf Heatmap und Karte – nur Darstellung bereits erkannter Sprints. Die Strecke besteht ausschließlich aus den
// GPS-Punkten im Zeitfenster [start, end]; nichts ergänzt, geglättet oder geklemmt. Die Sprint-Erkennung bleibt unberührt.

private let t0 = Date(timeIntervalSinceReferenceDate: 815_000_000)
private let munich = GeoPoint(latitude: 48.137, longitude: 11.575)
private let field = Pitch(name: "Test", center: munich, length: 105, width: 68, bearing: 37)

private func at(_ seconds: Double) -> Date { t0.addingTimeInterval(seconds) }

private func geo(along: Double, across: Double) -> GeoPoint {
    PitchGeometry.geo(along: along, across: across, pitch: field)
}

/// Lauf 1 Hz entlang der Länge: Sekunde s bei along = s m.
private func run(_ seconds: ClosedRange<Int>, accuracy: Double = 5) -> [RoutePoint] {
    seconds.map { RoutePoint(date: at(Double($0)), position: geo(along: Double($0), across: 0), horizontalAccuracy: accuracy) }
}

private func effort(_ start: Double, _ end: Double, peak: Double = 7.5, distance: Double = 25) -> SprintEffort {
    SprintEffort(start: at(start), end: at(end), distance: distance, peakSpeed: peak)
}

struct SprintTrackTests {
    /// Zeitfenster geschlossen: genau die Punkte von start bis einschließlich end – nicht die ganze Route.
    @Test func windowContainsExactlyTheSprintPoints() throws {
        let tracks = SprintTrack.make(efforts: [effort(11, 13)], points: run(0...30), pitch: field, rotated: [])
        let track = try #require(tracks.first)
        #expect(track.points.map(\.date) == [at(11), at(12), at(13)])
        #expect(track.number == 1 && track.isDrawable)
    }

    /// Keine erfundenen Punkte: jeder Punkt stammt unverändert aus der Eingabe; Lücken bleiben Lücken.
    @Test func noInventedPoints() throws {
        let points = run(0...30).filter { $0.date != at(12) }
        let track = try #require(SprintTrack.make(efforts: [effort(11, 13)], points: points, pitch: field, rotated: []).first)
        #expect(track.points.map(\.date) == [at(11), at(13)])
        #expect(track.points.allSatisfy { points.contains($0) })
    }

    /// Ungültige Genauigkeit fällt weg (wie bei der Heatmap), doppelte Zeitstempel zählen einmal, Reihenfolge nach Zeit.
    @Test func invalidAndDuplicatePointsAreSkipped() throws {
        let bad = RoutePoint(date: at(12), position: geo(along: 50, across: 0), horizontalAccuracy: 25)
        let duplicate = RoutePoint(date: at(13), position: geo(along: 99, across: 0), horizontalAccuracy: 5)
        let points = (run(11...14) + [bad, duplicate]).reversed()
        let track = try #require(SprintTrack.make(efforts: [effort(11, 14)], points: Array(points), pitch: field, rotated: []).first)
        #expect(track.points.map(\.date) == [at(11), at(12), at(13), at(14)])
        #expect(!track.points.contains(bad))
    }

    /// Fehlende GPS-Punkte: Sprint bleibt in der Liste, ist aber nicht zeichenbar – nichts verschwiegen, nichts erfunden.
    @Test func sprintWithoutPointsIsNotDrawable() throws {
        let track = try #require(SprintTrack.make(efforts: [effort(100, 104)], points: run(0...30), pitch: field, rotated: []).first)
        #expect(track.points.isEmpty && track.positions.isEmpty && !track.isDrawable)
    }

    /// Mehrere Sprints: chronologisch nummeriert, unabhängig von der Eingabereihenfolge; der schnellste per Spitze.
    @Test func multipleSprintsNumberedAndFastest() {
        let tracks = SprintTrack.make(efforts: [effort(20, 22, peak: 8.1), effort(5, 7, peak: 7.2), effort(12, 14, peak: 8.1)],
                                      points: run(0...30), pitch: field, rotated: [])
        #expect(tracks.map(\.number) == [1, 2, 3])
        #expect(tracks.map(\.effort.start) == [at(5), at(12), at(20)])
        #expect(SprintTrack.fastest(tracks) == 2) // Gleichstand → der frühere
    }

    @Test func noSprints() {
        let tracks = SprintTrack.make(efforts: [], points: run(0...30), pitch: field, rotated: [])
        #expect(tracks.isEmpty && SprintTrack.fastest(tracks) == nil)
    }

    /// Spielfeldkoordinaten wie die Heatmap; in der gedrehten Halbzeit gedreht, sonst nicht; ohne Spielfeld leer.
    @Test func pitchCoordinates() throws {
        let points = [RoutePoint(date: at(10), position: geo(along: 10, across: -5), horizontalAccuracy: 5),
                      RoutePoint(date: at(11), position: geo(along: 12, across: -5), horizontalAccuracy: 5)]
        let plain = try #require(SprintTrack.make(efforts: [effort(10, 11)], points: points, pitch: field, rotated: []).first)
        #expect(abs(plain.positions[0].x - (0.5 - 5 / 68)) < 1e-6 && abs(plain.positions[0].y - (0.5 + 10 / 105)) < 1e-6)
        let turned = try #require(SprintTrack.make(efforts: [effort(10, 11)], points: points, pitch: field,
                                                   rotated: [DateInterval(start: at(0), end: at(100))]).first)
        #expect(abs(turned.positions[0].x - (1 - plain.positions[0].x)) < 1e-9)
        let noPitch = try #require(SprintTrack.make(efforts: [effort(10, 11)], points: points, pitch: nil, rotated: []).first)
        #expect(noPitch.positions.isEmpty && noPitch.points.count == 2)
    }

    /// Kartenkoordinaten: die Original-GPS-Punkte; Spielfeld → GPS ist die genaue Umkehrung der Kalibrierung.
    @Test func mapCoordinatesRoundTrip() {
        let point = geo(along: 23, across: 17)
        let back = PitchGeometry.geo(PitchGeometry.position(point, pitch: field), pitch: field)
        #expect(abs(back.latitude - point.latitude) < 1e-9 && abs(back.longitude - point.longitude) < 1e-9)
    }

    @Test func summaryUsesDetectedValues() throws {
        let track = try #require(SprintTrack.make(efforts: [effort(10, 14, peak: 7.9, distance: 31)], points: run(0...30),
                                                  pitch: field, rotated: []).first)
        #expect(track.summary == "Sprint 1 · \(Format.kmh(7.9)) km/h · 4 s · 31 m")
    }
}

struct HeatRunTests {
    /// Die Flächen decken genau die Zellen ab der untersten Stufe ab – ohne Überlappung; leere Heatmap → keine Flächen.
    @Test func runsCoverCellsAboveLowestLevelExactly() {
        let points = (0..<120).map { RoutePoint(date: at(Double($0)), position: geo(along: Double($0 % 12) * 2 - 10, across: 3),
                                                horizontalAccuracy: 5) }
        let heatmap = Heatmap(track: PositionTrack(points: points, intervals: [DateInterval(start: at(0), end: at(1000))]), pitch: field)
        let runs = HeatRun.make(heatmap)
        var covered = Set<[Int]>()
        for run in runs {
            #expect(run.fromColumn <= run.toColumn)
            for column in run.fromColumn...run.toColumn { #expect(covered.insert([column, run.row]).inserted) }
        }
        var expected = Set<[Int]>()
        for row in 0..<heatmap.rows {
            for column in 0..<heatmap.columns where heatmap.value(column: column, row: row) >= HeatRun.levels[0] {
                expected.insert([column, row])
            }
        }
        #expect(covered == expected && !runs.isEmpty)
        let empty = Heatmap(track: PositionTrack(points: [], intervals: []), pitch: field)
        #expect(HeatRun.make(empty).isEmpty)
    }
}

struct PitchMarkingsTests {
    @Test func smallPitchOnlyFrameFullPitchAllLines() {
        let small = Pitch(name: "Klein", center: munich, length: 40, width: 25, bearing: 0)
        #expect(PitchGeometry.markings(small).count == 1)
        let full = PitchGeometry.markings(field)
        #expect(full.count == 7) // Rahmen, Mittellinie, Kreis, 2 × Strafraum, 2 × Torraum
        #expect(full.allSatisfy { $0.allSatisfy { (0...1).contains($0.x) && (0...1).contains($0.y) } })
    }
}

struct RouteAnalysisSprintTests {
    /// Vergleich und Halbzeitvergleich rufen ohne Sprints auf – Ergebnis wie bisher, keine Sprints erfunden.
    @Test func withoutEffortsNothingChanges() async {
        let points = run(0...60)
        let interval = [DateInterval(start: at(0), end: at(100))]
        let plain = await RouteAnalysis.compute(points: points, intervals: interval, pauses: [], pitch: field, rotated: [])
        let withSprint = await RouteAnalysis.compute(points: points, intervals: interval, pauses: [], pitch: field, rotated: [],
                                                     efforts: [effort(10, 14)])
        #expect(plain.sprints.isEmpty)
        #expect(plain.heatmap == withSprint.heatmap && plain.zones == withSprint.zones)
        #expect(withSprint.sprints.count == 1 && withSprint.sprints[0].points.count == 5)
    }
}
