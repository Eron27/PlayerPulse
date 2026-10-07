import Foundation

/// Ein bereits ERKANNTER Sprint mit den GPS-Punkten aus genau seinem Zeitfenster [start, end] (E61) – nur Darstellung:
/// keine Erkennung, keine Schwelle, nichts ergänzt, geglättet oder an den Rand geklemmt. Dauer, Spitze und Distanz sind
/// die Werte der Erkennung (`SprintEffort`), nie aus der gezeichneten Linie nachgerechnet.
nonisolated struct SprintTrack: Equatable, Sendable {
    /// 1 … n, chronologisch im gezeigten Zeitraum.
    let number: Int
    let effort: SprintEffort
    /// Original-GPS-Punkte im Zeitfenster (für die Karte).
    let points: [RoutePoint]
    /// Dieselben Punkte auf dem Spielfeld (0…1, ggf. gedreht wie die Heatmap); leer ohne Spielfeld.
    let positions: [PitchPosition]

    /// Unter zwei Punkten lässt sich keine Strecke zeichnen – der Sprint bleibt trotzdem in der Liste (nichts verschwiegen).
    var isDrawable: Bool { points.count >= 2 }

    /// Index des GPS-Punkts der Höchstgeschwindigkeit in `points`/`positions` (E63) – nil, wenn an genau diesem Zeitpunkt
    /// keine gültige Position vorliegt (dann keine Markierung, nichts verschoben).
    var peakIndex: Int? {
        effort.peakDate.flatMap { peak in points.firstIndex { $0.date == peak } }
    }

    /// Linienstärke nach Spitzentempo innerhalb der gezeigten Sprints (E63): langsamster dünn, schnellster dick – stetig,
    /// ohne erfundene Grenze „schneller Sprint“. 0…1; 1 bei nur einem Sprint oder gleichen Spitzen.
    static func emphasis(_ track: SprintTrack, among tracks: [SprintTrack]) -> Double {
        let peaks = tracks.map(\.effort.peakSpeed)
        guard let low = peaks.min(), let high = peaks.max(), high > low else { return 1 }
        return (track.effort.peakSpeed - low) / (high - low)
    }

    static func make(efforts: [SprintEffort], points: [RoutePoint], pitch: Pitch?, rotated: [DateInterval]) -> [SprintTrack] {
        // Dieselbe Gültigkeitsregel wie Heatmap und Laufspur; doppelte Zeitstempel zählen einmal.
        let valid = points.filter(PositionTrack.isValid).sorted { $0.date < $1.date }
        return efforts.sorted { $0.start < $1.start }.enumerated().map { index, effort in
            var window: [RoutePoint] = []
            // ponytail: linear je Sprint (≈ 7000 Punkte × wenige Sprints) – binäre Suche erst, wenn es spürbar wird.
            for point in valid where point.date >= effort.start && point.date <= effort.end && point.date != window.last?.date {
                window.append(point)
            }
            let turn = PitchSamples.isRotated(effort.start, rotated)
            var positions: [PitchPosition] = []
            if let pitch {
                positions = window.map { point -> PitchPosition in
                    let position = PitchGeometry.position(point.position, pitch: pitch)
                    return turn ? position.rotated : position
                }
            }
            return SprintTrack(number: index + 1, effort: effort, points: window, positions: positions)
        }
    }

    /// Nummer des schnellsten Sprints (höchste Spitze; bei Gleichstand der frühere) – nil ohne Sprints.
    static func fastest(_ tracks: [SprintTrack]) -> Int? {
        tracks.reduce(nil as SprintTrack?) { best, track in
            guard let best else { return track }
            return track.effort.peakSpeed > best.effort.peakSpeed ? track : best
        }?.number
    }

    /// Kurzbeschreibung, z. B. „Sprint 2 · 27,4 km/h · 3 s · 24 m“ – auch für VoiceOver.
    var summary: String {
        String(localized: "Sprint \(number) · \(Format.kmh(effort.peakSpeed)) km/h · \(Int(effort.duration.rounded())) s · \(Int(effort.distance.rounded())) m")
    }
}

/// Darstellung des Spielfelds in „Raum“ (E61): echte Karte, heller oder bisheriger (klassischer) Rasen.
nonisolated enum PitchStyle: String, CaseIterable, Sendable {
    case map, light, classic

    var title: String {
        switch self {
        case .map: String(localized: "Karte")
        case .light: String(localized: "Hell")
        case .classic: String(localized: "Klassisch")
        }
    }
}

/// Heatmap für die Karte (E61): benachbarte Zellen gleicher Stufe je Zeile zu einem Rechteck zusammengefasst – wenige
/// Kartenflächen statt hunderter Einzelzellen. Nur Darstellung derselben Werte, gröber gestuft.
nonisolated struct HeatRun: Equatable, Sendable {
    /// Stufen-Untergrenzen; die Fläche zeigt die Untergrenze ihrer Stufe.
    static let levels: [Double] = [0.2, 0.4, 0.6, 0.8]

    let row: Int
    let fromColumn: Int
    /// Einschließlich.
    let toColumn: Int
    let level: Double

    static func make(_ heatmap: Heatmap) -> [HeatRun] {
        var runs: [HeatRun] = []
        for row in 0..<heatmap.rows {
            var current: (from: Int, level: Double)?
            for column in 0...heatmap.columns {
                let level = column < heatmap.columns ? Self.level(heatmap.value(column: column, row: row)) : nil
                if let open = current, level != open.level {
                    runs.append(HeatRun(row: row, fromColumn: open.from, toColumn: column - 1, level: open.level))
                    current = nil
                }
                if let level, current == nil { current = (column, level) }
            }
        }
        return runs
    }

    private static func level(_ value: Double) -> Double? {
        levels.last { value >= $0 }
    }

    /// Ecken auf dem Spielfeld (0…1): unten links, unten rechts, oben rechts, oben links.
    func positions(in heatmap: Heatmap) -> [PitchPosition] {
        let width = 1 / Double(heatmap.columns), height = 1 / Double(heatmap.rows)
        let x0 = Double(fromColumn) * width, x1 = Double(toColumn + 1) * width
        let y0 = Double(row) * height, y1 = Double(row + 1) * height
        return [PitchPosition(x: x0, y: y0), PitchPosition(x: x1, y: y0), PitchPosition(x: x1, y: y1), PitchPosition(x: x0, y: y1)]
    }
}

nonisolated extension PitchGeometry {
    /// Spielfeld-Position (0…1) → GPS – Umkehrung von `position`, für Linien und Heatmap auf der Karte.
    static func geo(_ position: PitchPosition, pitch: Pitch) -> GeoPoint {
        geo(along: (position.y - 0.5) * pitch.length, across: (position.x - 0.5) * pitch.width, pitch: pitch)
    }

    /// Spielfeldlinien als Polylinien (0…1) – dieselben Maße wie im Canvas; außer dem Rahmen nur auf Großfeldern.
    static func markings(_ pitch: Pitch) -> [[PitchPosition]] {
        func p(_ across: Double, _ along: Double) -> PitchPosition {
            PitchPosition(x: across / pitch.width + 0.5, y: along / pitch.length + 0.5)
        }
        let l = pitch.length / 2, w = pitch.width / 2
        var lines: [[PitchPosition]] = [[p(-w, -l), p(w, -l), p(w, l), p(-w, l), p(-w, -l)]]
        guard pitch.isFullSize else { return lines }
        lines.append([p(-w, 0), p(w, 0)])
        lines.append((0...48).map { i in
            let angle = Double(i) / 48 * 2 * .pi
            return p(9.15 * cos(angle), 9.15 * sin(angle))
        })
        for sign in [-1.0, 1.0] {
            for (depth, width) in [(16.5, 40.32), (5.5, 18.32)] {
                let goal = sign * l, inner = sign * (l - depth)
                lines.append([p(-width / 2, goal), p(-width / 2, inner), p(width / 2, inner), p(width / 2, goal)])
            }
        }
        return lines
    }
}
