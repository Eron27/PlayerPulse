import Foundation
import Testing
@testable import PlayerPulse

// Phase 7.12 (E37): Heatmap, Laufweg und GPS-Qualität aus der Route. Dieselben Punktregeln wie bei der Geschwindigkeit (E33):
// Genauigkeit 0…20 m, doppelte Zeitstempel einmal, Zeitgewicht bis zum nächsten Punkt höchstens 2,5 s, nie etwas ergänzt.
// Pausenpunkte entfernt `RouteReader.route` vor allem anderen (E36) – hier wie dort mit `WorkoutPauses`.

private let t0 = Date(timeIntervalSinceReferenceDate: 815_000_000)
private let munich = GeoPoint(latitude: 48.137, longitude: 11.575)
/// Standardplatz 105 × 68 m (34 × 53 Zellen), schräg zu Nord.
private let field = Pitch(name: "Test", center: munich, length: 105, width: 68, bearing: 37)

private func at(_ seconds: Double) -> Date { t0.addingTimeInterval(seconds) }
private func span(_ start: Double, _ end: Double) -> DateInterval { DateInterval(start: at(start), end: at(end)) }

private func point(_ seconds: Double, _ position: GeoPoint, accuracy: Double = 5) -> RoutePoint {
    RoutePoint(date: at(seconds), position: position, horizontalAccuracy: accuracy)
}

/// Geo-Punkt in Platzachsen (m ab Mitte, `along` Richtung Tor B, `across` nach rechts).
private func geo(along: Double, across: Double, on pitch: Pitch = field) -> GeoPoint {
    PitchGeometry.geo(along: along, across: across, pitch: pitch)
}

/// Mitte einer Rasterzelle (Spalte über die Breite ab links, Zeile über die Länge ab Tor A).
private func cell(_ column: Int, _ row: Int, on pitch: Pitch = field) -> GeoPoint {
    let grid = Heatmap(track: PositionTrack(points: [], intervals: []), pitch: pitch)
    let x = (Double(column) + 0.5) / Double(grid.columns), y = (Double(row) + 0.5) / Double(grid.rows)
    return geo(along: (y - 0.5) * pitch.length, across: (x - 0.5) * pitch.width, on: pitch)
}

/// `count` Punkte im 1-Hz-Takt ab `start` s an derselben Stelle.
private func stay(at position: GeoPoint, from start: Double, count: Int, accuracy: Double = 5) -> [RoutePoint] {
    (0..<count).map { point(start + Double($0), position, accuracy: accuracy) }
}

/// Spur über einen Zeitraum, der alle Testpunkte enthält.
private func track(_ points: [RoutePoint]) -> PositionTrack {
    PositionTrack(points: points, intervals: [span(0, 10_000)])
}

private func seconds(_ track: PositionTrack) -> [Double] { track.samples.map(\.seconds) }
private func times(_ track: PositionTrack) -> [Double] { track.samples.map { $0.point.date.timeIntervalSince(t0) } }

private func isNear(_ position: PitchPosition, _ x: Double, _ y: Double) -> Bool {
    abs(position.x - x) < 1e-9 && abs(position.y - y) < 1e-9
}

private struct GridCell: Equatable, CustomStringConvertible {
    let column: Int, row: Int
    init(_ column: Int, _ row: Int) {
        self.column = column
        self.row = row
    }
    var description: String { "(\(column), \(row))" }
}

/// Zelle mit dem höchsten Wert.
private func hottest(_ heatmap: Heatmap) -> GridCell {
    let index = heatmap.values.indices.max { heatmap.values[$0] < heatmap.values[$1] } ?? 0
    return GridCell(index % heatmap.columns, index / heatmap.columns)
}

// MARK: - Spur: Zeiträume, Genauigkeit, Zeitgewicht

struct PositionTrackTests {
    /// Nur Punkte in den halboffenen Zeiträumen [Beginn, Ende), sortiert – die Eingabereihenfolge ist egal.
    @Test func onlyPointsInHalfOpenIntervals() {
        let points = (0...20).reversed().map { point(Double($0), munich) }
        let track = PositionTrack(points: points, intervals: [span(5, 10), span(15, 18)])
        #expect(times(track) == [5, 6, 7, 8, 9, 15, 16, 17])
        #expect(track.rawCount == 8)
        #expect(track.duration == 8)
    }

    /// Gültig: Genauigkeit 0…20 m (wie `SpeedCleaning`) und gültige Koordinaten; alles andere zählt nur in `rawCount`.
    @Test func invalidPointsAreRejected() {
        let valid = [point(0, munich, accuracy: 0), point(1, munich, accuracy: 20), point(2, munich, accuracy: 7.5)]
        let invalid = [point(3, munich, accuracy: 20.01), point(4, munich, accuracy: -1), point(5, munich, accuracy: .nan),
                       point(6, munich, accuracy: .infinity), point(7, GeoPoint(latitude: 91, longitude: 11.5)),
                       point(8, GeoPoint(latitude: 48, longitude: 181)), point(9, GeoPoint(latitude: .nan, longitude: 11.5)),
                       point(10, GeoPoint(latitude: -180, longitude: -180))] // kCLLocationCoordinate2DInvalid
        let track = PositionTrack(points: valid + invalid, intervals: [span(0, 60)])
        #expect(track.samples.map(\.point) == valid)
        #expect(track.rawCount == 11)
        #expect(RouteQuality(track: track).rejectedShare == 8.0 / 11)
        #expect(valid.allSatisfy(PositionTrack.isValid))
        #expect(!invalid.contains(where: PositionTrack.isValid))
        #expect(SpeedCleaning.maxHorizontalAccuracy == 20)
    }

    /// Doppelte Zeitstempel zählen einmal.
    @Test func duplicateTimestampsCountOnce() {
        let track = PositionTrack(points: [point(0, munich), point(1, munich), point(1, cell(30, 50)), point(2, munich)],
                                  intervals: [span(0, 10)])
        #expect(times(track) == [0, 1, 2])
        #expect(seconds(track) == [1, 1, 1])
    }

    /// Zeitgewicht = Abstand zum nächsten GÜLTIGEN Punkt, höchstens 2,5 s; der letzte Punkt 1 s – über Lücken wird nichts ergänzt.
    @Test func weightsCapAtMaxGap() {
        let points = [0, 1, 2, 4.5, 8, 8.5].map { point($0, munich) } + [point(9, munich, accuracy: 50)]
        let capped = PositionTrack(points: points, intervals: [span(0, 20)])
        #expect(seconds(capped) == [1, 1, 2.5, 2.5, 0.5, 1])
        #expect(capped.seconds == 8.5)
        // Ein verworfener Punkt dazwischen unterbricht nicht: 0 → 2 s zählt 2 s.
        let skipped = PositionTrack(points: [point(0, munich), point(1, munich, accuracy: 30), point(2, munich)], intervals: [span(0, 20)])
        #expect(seconds(skipped) == [2, 1])
        #expect(SpeedCleaning.maxGap == 2.5)
    }

    /// Dauer = Zeiträume minus Überschneidung mit Pausen – teilweise, in der Halbzeitpause (zieht nichts ab) und offen.
    @Test func durationSubtractsPauses() {
        let halves = [span(0, 600), span(900, 1500)]
        let pauses = [span(100, 160), span(590, 610), span(700, 800), span(1450, 1600)]
        #expect(PositionTrack(points: [], intervals: halves).duration == 1200)
        #expect(PositionTrack(points: [], intervals: halves, pauses: pauses).duration == 1080)
        let open = WorkoutPauses.intervals([(date: at(1400), isPause: true)], end: at(1500)) // nie fortgesetzt
        #expect(PositionTrack(points: [], intervals: halves, pauses: open).duration == 1100)
        let empty = PositionTrack(points: [], intervals: [])
        #expect(empty.samples.isEmpty && empty.rawCount == 0 && empty.duration == 0 && empty.seconds == 0)
    }
}

// MARK: - Raster, Glättung, Rand

struct HeatmapGridTests {
    /// Raster 2 m: 105 × 68 → 34 × 53, 50 × 30 → 15 × 25, 20 × 10 → 5 × 10 Zellen. Ohne Punkte alles 0, kein Anteil.
    @Test func gridSizes() {
        let cases: [(length: Double, width: Double, columns: Int, rows: Int)] = [(105, 68, 34, 53), (50, 30, 15, 25), (20, 10, 5, 10)]
        for size in cases {
            let pitch = Pitch(name: "", center: munich, length: size.length, width: size.width, bearing: 37)
            let empty = Heatmap(track: track([]), pitch: pitch)
            #expect(empty.columns == size.columns && empty.rows == size.rows)
            #expect(empty.values == Array(repeating: 0, count: size.columns * size.rows))
            #expect(empty.onPitchShare == nil && empty.onPitchSeconds == 0 && empty.outsideSeconds == 0)
        }
        #expect(Heatmap.cellSize == 2 && Heatmap.smoothing == 4)
    }

    /// Zeile 0 = Tor A, Spalte 0 = links mit Blick auf Tor B – bei jeder Größe.
    @Test func rowZeroIsGoalAColumnZeroIsLeft() {
        for (length, width) in [(105.0, 68.0), (50, 30), (20, 10)] {
            let pitch = Pitch(name: "", center: munich, length: length, width: width, bearing: 37)
            let l = length / 2, w = width / 2
            func hotspot(_ along: Double, _ across: Double) -> GridCell {
                hottest(Heatmap(track: track(stay(at: geo(along: along, across: across, on: pitch), from: 0, count: 30)), pitch: pitch))
            }
            let grid = Heatmap(track: track([]), pitch: pitch)
            let lastColumn = grid.columns - 1, lastRow = grid.rows - 1
            #expect(hotspot(-l + 0.5, -w + 0.5) == GridCell(0, 0), "\(length)×\(width) Tor A links")
            #expect(hotspot(-l + 0.5, w - 0.5) == GridCell(lastColumn, 0), "\(length)×\(width) Tor A rechts")
            #expect(hotspot(l - 0.5, w - 0.5) == GridCell(lastColumn, lastRow), "\(length)×\(width) Tor B rechts")
            #expect(hotspot(l - 0.5, -w + 0.5) == GridCell(0, lastRow), "\(length)×\(width) Tor B links")
        }
    }

    /// Ein Aufenthalt in der Platzmitte: Gauß mit σ = 4 m (2 Zellen), Radius 3σ; Werte relativ zum Maximum (0…1).
    @Test func gaussianAroundSingleSpot() {
        let heatmap = Heatmap(track: track(stay(at: cell(17, 26), from: 0, count: 60)), pitch: field)
        #expect(heatmap.value(column: 17, row: 26) == 1)
        for k in 1...6 {
            let expected = exp(-Double(k * k) / 8)
            #expect(abs(heatmap.value(column: 17 + k, row: 26) - expected) < 1e-12, "\(k)")
            #expect(abs(heatmap.value(column: 17 - k, row: 26) - expected) < 1e-12, "\(k)")
            #expect(abs(heatmap.value(column: 17, row: 26 + k) - expected) < 1e-12, "\(k)")
            #expect(abs(heatmap.value(column: 17, row: 26 - k) - expected) < 1e-12, "\(k)")
        }
        #expect(abs(heatmap.value(column: 18, row: 27) - exp(-2.0 / 8)) < 1e-12)
        #expect(heatmap.value(column: 24, row: 26) == 0 && heatmap.value(column: 17, row: 33) == 0)
        #expect(heatmap.values.allSatisfy { $0 >= 0 && $0 <= 1 })
        #expect(heatmap.onPitchSeconds == 60 && heatmap.outsideSeconds == 0 && heatmap.onPitchShare == 1)
    }

    /// Zeit zählt: doppelt so lange an einer Stelle = doppelter Wert (Stellen weit genug auseinander für die Glättung).
    @Test func valuesAreRelativeDwellTime() {
        let points = stay(at: cell(8, 26), from: 0, count: 60) + stay(at: cell(25, 26), from: 60, count: 30)
        let heatmap = Heatmap(track: track(points), pitch: field)
        #expect(heatmap.value(column: 8, row: 26) == 1)
        #expect(abs(heatmap.value(column: 25, row: 26) - 0.5) < 1e-12)
        #expect(heatmap.onPitchSeconds == 90)
    }

    /// Knapp außerhalb (≤ 5 m) zählt am Rand, weiter draußen gar nicht ins Raster – nur in `outsideSeconds`.
    @Test func nearbyIsClampedOutsideIsIgnored() {
        let pitch = Pitch(name: "", center: munich, length: 105, width: 68, bearing: 0)
        let outside = stay(at: geo(along: 0, across: 34 + 8, on: pitch), from: 0, count: 30)   // 8 m rechts der Linie
        let nearby = stay(at: geo(along: 0, across: 34 + 3, on: pitch), from: 100, count: 30)  // 3 m rechts der Linie
        let heatmap = Heatmap(track: track(outside + nearby), pitch: pitch)
        #expect(heatmap.onPitchSeconds == 30)
        #expect(heatmap.outsideSeconds == 31.5) // 29 × 1 s + 2,5 s bis zum nächsten Punkt
        #expect(heatmap.onPitchShare == 30 / 61.5)
        #expect(hottest(heatmap) == GridCell(33, 26)) // rechte Seitenlinie, Mitte
        #expect(heatmap.values == Heatmap(track: track(nearby), pitch: pitch).values)

        // Ecke Tor B rechts: diagonal 4,86 m → Eckzelle; (4, 4) m = 5,66 m → außerhalb, obwohl je Achse < 5 m.
        let corner = Heatmap(track: track(stay(at: geo(along: 52.5 + 3.9, across: 34 + 2.9, on: pitch), from: 0, count: 10)), pitch: pitch)
        #expect(corner.onPitchSeconds == 10 && hottest(corner) == GridCell(33, 52))
        let beyond = Heatmap(track: track(stay(at: geo(along: 52.5 + 4, across: 34 + 4, on: pitch), from: 0, count: 10)), pitch: pitch)
        #expect(beyond.onPitchSeconds == 0 && beyond.outsideSeconds == 10 && beyond.onPitchShare == 0)
        #expect(beyond.values.allSatisfy { $0 == 0 })
    }
}

// MARK: - Seitenwechsel und Nordausrichtung

struct HeatmapRotationTests {
    /// Halbzeitspiegelung (`rotated`): Der Hotspot wandert in die gegenüberliegende Ecke, jede Zelle wird gespiegelt;
    /// die Zeit bleibt gleich.
    @Test func rotatedIntervalMirrorsHotspot() {
        let points = stay(at: cell(3, 5), from: 0, count: 120)
        let plain = Heatmap(track: track(points), pitch: field)
        let mirrored = Heatmap(track: track(points), pitch: field, rotated: [span(0, 120)])
        #expect(hottest(plain) == GridCell(3, 5))
        #expect(hottest(mirrored) == GridCell(30, 47))
        var deviation = 0.0
        for row in 0..<plain.rows {
            for column in 0..<plain.columns {
                let mirroredValue = mirrored.value(column: column, row: row)
                let plainValue = plain.value(column: plain.columns - 1 - column, row: plain.rows - 1 - row)
                deviation = max(deviation, abs(mirroredValue - plainValue))
            }
        }
        #expect(deviation < 1e-12)
        #expect(mirrored.onPitchSeconds == plain.onPitchSeconds && mirrored.outsideSeconds == plain.outsideSeconds)
    }

    /// Nur die 2. Halbzeit gedreht (Angriff normalisiert): gleiche Rolle nach dem Seitenwechsel = ein Hotspot – genau wie
    /// ohne Seitenwechsel. Ungedreht wären es zwei.
    @Test func secondHalfRotationNormalizesSides() {
        let firstHalf = stay(at: cell(8, 37), from: 0, count: 60)
        let secondHalf = stay(at: cell(25, 15), from: 100, count: 60) // (33 − 8, 52 − 37): andere Seite
        let normalized = Heatmap(track: track(firstHalf + secondHalf), pitch: field, rotated: [span(100, 160)])
        let sameSide = Heatmap(track: track(firstHalf + stay(at: cell(8, 37), from: 100, count: 60)), pitch: field)
        #expect(normalized == sameSide)
        #expect(hottest(normalized) == GridCell(8, 37))
        let raw = Heatmap(track: track(firstHalf + secondHalf), pitch: field)
        #expect(raw.value(column: 8, row: 37) == 1)
        #expect(abs(raw.value(column: 25, row: 15) - 60 / 61.5) < 1e-12) // 2. HZ 60 s gegen 1. HZ 59 + 2,5 s
        #expect(raw.onPitchSeconds == normalized.onPitchSeconds)
    }

    /// Dieselbe Route, Platz und Route gemeinsam um den Mittelpunkt gedreht (0°, 37°, 90°, 180°, 270°, 359,9°), an Orten
    /// von 0° bis 65° und im Süden: gleiche Platzpositionen (< 1 cm), gleiche Heatmap, gleicher Laufweg.
    @Test(arguments: pitchTestPlaces) func sameRouteRegardlessOfNorth(center: GeoPoint) {
        // Route in Platzachsen (m): Zellmitten quer über den Platz, ein Aufenthalt, 2 m neben der Linie, 10 m draußen.
        func cellOffset(_ column: Int, _ row: Int) -> (along: Double, across: Double) {
            ((Double(row) + 0.5) * 105 / 53 - 52.5, (Double(column) + 0.5) * 2 - 34)
        }
        var offsets = (0..<150).map { cellOffset(2 + ($0 * 7) % 30, 1 + ($0 * 11) % 51) }
        offsets += Array(repeating: cellOffset(10, 40), count: 60)
        offsets += Array(repeating: (along: 0.0, across: 36.0), count: 20)
        offsets += Array(repeating: (along: 0.0, across: -44.0), count: 20)

        func route(on pitch: Pitch) -> [RoutePoint] {
            offsets.enumerated().map { point(Double($0.offset), Sphere.point(along: $0.element.along, across: $0.element.across, on: pitch)) }
        }
        func positions(on pitch: Pitch) -> [PitchPosition] { route(on: pitch).map { PitchGeometry.position($0.position, pitch: pitch) } }

        let north = Pitch(name: "", center: center, length: 105, width: 68, bearing: 0)
        let reference = Heatmap(track: track(route(on: north)), pitch: north)
        let referencePositions = positions(on: north)
        let referenceTrail = Heatmap.trail(track: track(route(on: north)), pitch: north)
        #expect(reference.onPitchSeconds == 230 && reference.outsideSeconds == 20)

        for bearing in pitchTestBearings {
            let pitch = Pitch(name: "", center: center, length: 105, width: 68, bearing: bearing)
            let deviation = zip(positions(on: pitch), referencePositions)
                .map { max(abs($0.x - $1.x) * 68, abs($0.y - $1.y) * 105) }.max() ?? .infinity
            #expect(deviation < 0.01, "\(bearing)°: \(deviation) m")
            #expect(Heatmap(track: track(route(on: pitch)), pitch: pitch) == reference, "\(bearing)°")
            let trail = Heatmap.trail(track: track(route(on: pitch)), pitch: pitch)
            #expect(trail.map(\.count) == referenceTrail.map(\.count), "\(bearing)°")
        }
    }
}

// MARK: - Pausen

struct HeatmapPauseTests {
    /// Pause (GPS läuft weiter, Spieler steht an der Eckfahne): Diese Punkte entfernt `RouteReader` mit `WorkoutPauses` – sie
    /// tragen nichts zur Heatmap bei, und die Pause zählt nicht zur Dauer (die Abdeckung bleibt voll).
    @Test func pausedPointsContributeNothing() {
        let pauses = WorkoutPauses.intervals([(date: at(200), isPause: true), (date: at(320), isPause: false)], end: at(600))
        let cornerFlag = cell(32, 50), spot = cell(6, 10)
        let recorded = (0..<600).map { point(Double($0), (200...320).contains($0) ? cornerFlag : spot) }
        let points = recorded.filter { !WorkoutPauses.isPaused($0.date, in: pauses) } // wie RouteReader.route
        let track = PositionTrack(points: points, intervals: [span(0, 600)], pauses: pauses)
        #expect(track.rawCount == 479)
        #expect(track.duration == 480)

        let heatmap = Heatmap(track: track, pitch: field)
        #expect(heatmap.value(column: 32, row: 50) == 0)
        #expect(hottest(heatmap) == GridCell(6, 10))
        #expect(heatmap.onPitchSeconds == 480.5) // 199 + 2,5 (Lücke über die Pause gedeckelt) + 278 + 1
        let quality = RouteQuality(track: track)
        #expect(quality.coverage == 1)
        #expect(quality.rating == .good)

        // Gegenprobe: ungefiltert wäre die Eckfahne ein zweiter Hotspot.
        let unfiltered = Heatmap(track: PositionTrack(points: recorded, intervals: [span(0, 600)], pauses: pauses), pitch: field)
        #expect(unfiltered.value(column: 32, row: 50) > 0.2)
    }
}

// MARK: - Laufweg

struct HeatmapTrailTests {
    /// Getrennt an Lücken über 10 s (genau 10 s verbindet), Einzelpunkte fallen weg; Zeitgewicht je Lücke höchstens 2,5 s.
    @Test func trailSplitsAtGapsOverTenSeconds() {
        let times: [Double] = [0, 1, 2, 3, 4, 5, 16, 17, 18, 28, 40, 60]
        let points = times.enumerated().map { point($0.element, cell(2 + $0.offset, 10)) }
        #expect(Heatmap.trail(track: track(points), pitch: field).map(\.count) == [6, 4])
        #expect(seconds(track(points)) == [1, 1, 1, 1, 1, 2.5, 1, 1, 2.5, 2.5, 2.5, 1])
        #expect(Heatmap.trailGap == 10)
        #expect(Heatmap.trail(track: track([]), pitch: field).isEmpty)
    }

    /// In Platzkoordinaten, nicht begrenzt (auch außerhalb), in `rotated`-Zeiträumen um 180° gedreht.
    @Test func trailIsUnclampedAndRotated() throws {
        let pitch = Pitch(name: "", center: munich, length: 100, width: 60, bearing: 90)
        let points = [point(0, geo(along: 0, across: -33, on: pitch)), point(1, geo(along: 55, across: 0, on: pitch)),
                      point(20, geo(along: -45, across: 15, on: pitch)), point(21, geo(along: 0, across: 0, on: pitch))]
        let trail = Heatmap.trail(track: track(points), pitch: pitch, rotated: [span(20, 30)])
        #expect(trail.count == 2)
        let first = try #require(trail.first), second = try #require(trail.last)
        #expect(isNear(first[0], -0.05, 0.5) && isNear(first[1], 0.5, 1.05))    // außerhalb, unbegrenzt
        #expect(isNear(second[0], 0.25, 0.95) && isNear(second[1], 0.5, 0.5))  // gedreht: (0,75; 0,05) → (0,25; 0,95)
    }
}

// MARK: - GPS-Qualität

/// `valid` gültige 1-Hz-Punkte (Genauigkeit `accuracy`), `rejected` zu ungenaue Punkte dazwischen (je +0,5 s – ändern die
/// Abstände nicht) und ein Zeitraum von `duration` s (Standard: lückenlos).
private func qualityTrack(valid: Int, accuracy: Double = 5, rejected: Int = 0, duration: Double? = nil) -> PositionTrack {
    let good = (0..<valid).map { point(Double($0), munich, accuracy: accuracy) }
    let bad = (0..<rejected).map { point(Double($0) + 0.5, munich, accuracy: 50) }
    return PositionTrack(points: good + bad, intervals: [span(0, duration ?? Double(valid))])
}

struct RouteQualityTests {
    /// Schwellen (statisch, E37): Median-Genauigkeit 8/15 m, Abdeckung 90/60 %, verworfen 10/40 %, mindestens 60 gültige Punkte.
    @Test func thresholds() {
        #expect(RouteQuality.minimumPoints == 60)
        #expect(RouteQuality.goodAccuracy == 8 && RouteQuality.limitedAccuracy == 15)
        #expect(RouteQuality.goodCoverage == 0.9 && RouteQuality.limitedCoverage == 0.6)
        #expect(RouteQuality.goodRejected == 0.1 && RouteQuality.limitedRejected == 0.4)
    }

    /// Unter 60 gültigen Punkten keine Aussage – egal wie gut der Rest ist; ab 60 wird bewertet.
    @Test func tooFewPointsAreInsufficient() {
        let few = RouteQuality(track: qualityTrack(valid: 59))
        #expect(few.rating == .insufficient)
        #expect(few.issues == ["zu wenige gültige GPS-Punkte"])
        let none = RouteQuality(track: qualityTrack(valid: 0))
        #expect(none.rating == .insufficient && none.medianAccuracy == nil && none.coverage == nil && none.rejectedShare == nil)
        let enough = RouteQuality(track: qualityTrack(valid: 60))
        #expect(enough.rating == .good && enough.issues.isEmpty)
        #expect(enough.validPoints == 60 && enough.coverage == 1 && enough.rejectedShare == 0 && enough.medianAccuracy == 5)
    }

    /// Median der Genauigkeit: ≤ 8 m gut, ≤ 15 m eingeschränkt, darüber unzureichend (Median, nicht Mittelwert).
    @Test func accuracyGrades() {
        func rating(_ accuracy: Double) -> RouteQuality.Rating { RouteQuality(track: qualityTrack(valid: 60, accuracy: accuracy)).rating }
        #expect(rating(8) == .good)
        #expect(rating(8.5) == .limited)
        #expect(rating(15) == .limited)
        #expect(rating(15.5) == .insufficient)
        #expect(rating(20) == .insufficient) // noch gültig, aber zu ungenau für eine Heatmap
        let mixed = (0..<60).map { point(Double($0), munich, accuracy: $0 < 31 ? 4 : 20) }
        let quality = RouteQuality(track: PositionTrack(points: mixed, intervals: [span(0, 60)]))
        #expect(quality.medianAccuracy == 4 && quality.rating == .good)
    }

    /// Abdeckung (Anteil der Zeit mit GPS-Punkten): ≥ 90 % gut, ≥ 60 % eingeschränkt, nie über 100 %.
    @Test func coverageGrades() {
        func quality(_ valid: Int, _ duration: Double) -> RouteQuality { RouteQuality(track: qualityTrack(valid: valid, duration: duration)) }
        #expect(quality(90, 100).coverage == 0.9 && quality(90, 100).rating == .good)
        #expect(quality(90, 100.5).rating == .limited)
        #expect(quality(60, 100).coverage == 0.6 && quality(60, 100).rating == .limited)
        #expect(quality(60, 100.5).rating == .insufficient)
        #expect(quality(60, 59.5).coverage == 1)
    }

    /// Verworfene (zu ungenaue) Punkte: ≤ 10 % gut, ≤ 40 % eingeschränkt; sie ändern die Abdeckung nicht.
    @Test func rejectedGrades() {
        func quality(_ valid: Int, _ rejected: Int) -> RouteQuality { RouteQuality(track: qualityTrack(valid: valid, rejected: rejected)) }
        #expect(quality(90, 10).rejectedShare == 0.1 && quality(90, 10).rating == .good)
        #expect(quality(90, 11).rating == .limited)
        #expect(quality(60, 40).rejectedShare == 0.4 && quality(60, 40).rating == .limited)
        #expect(quality(60, 41).rating == .insufficient)
        #expect(quality(90, 10).coverage == 1)
    }

    /// Nur das GPS selbst: Zeit neben dem Platz (Bank, Aufwärmen) ist kein GPS-Fehler – sie steht getrennt in der Heatmap.
    @Test func timeBesideThePitchIsNoGPSIssue() {
        let beside = stay(at: geo(along: 0, across: 34 + 15), from: 0, count: 120, accuracy: 4) // 15 m neben der Seitenlinie
        let track = PositionTrack(points: beside, intervals: [span(0, 120)])
        #expect(Heatmap(track: track, pitch: field).onPitchShare == 0)
        #expect(RouteQuality(track: track).rating == .good)
        #expect(RouteQuality(track: track).issues.isEmpty)
    }

    /// Die schwächste Einzelstufe zählt; `issues` nennt nur Nicht-Gutes in Worten, die schwächste zuerst.
    @Test func weakestWinsAndIssueTexts() {
        // 16 m (unzureichend), Abdeckung 75 % und 25 % verworfen (je eingeschränkt).
        let quality = RouteQuality(track: qualityTrack(valid: 60, accuracy: 16, rejected: 20, duration: 80))
        #expect(quality.rating == .insufficient)
        #expect(quality.issues.first == "GPS ungenau (Median ~16 m)")
        #expect(Set(quality.issues.dropFirst()) == ["25 % der Zeit ohne GPS-Punkte", "25 % der Punkte zu ungenau verworfen"])
        let limited = RouteQuality(track: qualityTrack(valid: 60, accuracy: 12))
        #expect(limited.rating == .limited && limited.issues == ["GPS ungenau (Median ~12 m)"])
        #expect(RouteQuality.Rating.insufficient < .limited && RouteQuality.Rating.limited < .good)
        #expect([RouteQuality.Rating.good, .limited, .insufficient].map(\.title) == ["gut", "eingeschränkt", "unzureichend"])
    }
}

// MARK: - Bekannte Fehler (Prove-It, Stand 7.12 – schlagen fehl, bis behoben)

struct RouteQualityKnownIssueTests {
    /// Doppelte Zeitstempel (Route doppelt gespeichert/gelesen) sind nicht „zu ungenau“ – `rejectedShare` ist laut Doku der
    /// „Anteil zu ungenauer Punkte“. Heute zählen Duplikate mit: eine einwandfreie Route (4 m, lückenlos) wird
    /// „unzureichend“ mit „50 % der Punkte zu ungenau verworfen“.
    @Test func duplicateTimestampsAreNotRejectedAsInaccurate() {
        let route = stay(at: munich, from: 0, count: 120, accuracy: 4)
        let track = PositionTrack(points: route + route, intervals: [span(0, 120)])
        #expect(track.samples.count == 120 && track.seconds == 120)
        let quality = RouteQuality(track: track)
        #expect(quality.rejectedShare == 0)
        #expect(quality.rating == .good)
    }
}
