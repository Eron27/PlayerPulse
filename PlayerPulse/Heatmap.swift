import Foundation

/// Ein gespeicherter Routenpunkt (aus `RouteReader.route`, Pausen schon entfernt).
nonisolated struct RoutePoint: Equatable, Sendable {
    let date: Date
    let position: GeoPoint
    /// m; negativ = ungültig.
    let horizontalAccuracy: Double
}

/// Gültige Positionen eines Zeitraums mit Zeitgewicht – Grundlage für Heatmap, Laufweg und Qualität (E37).
/// Dieselben Regeln wie bei der Geschwindigkeit (E33): Positionsgenauigkeit ≤ 20 m (`SpeedCleaning.maxHorizontalAccuracy`),
/// doppelte Zeitstempel einmal. Jeder Punkt gilt bis zum nächsten, höchstens 2,5 s (`SpeedCleaning.maxGap`), der letzte
/// 1 s (1 Hz) – über GPS-Lücken wird nichts ergänzt. Zeiträume sind halboffen [Beginn, Ende) wie bei den Sprints.
nonisolated struct PositionTrack: Equatable, Sendable {
    struct Sample: Equatable, Sendable {
        let point: RoutePoint
        /// s, die dieser Punkt repräsentiert.
        let seconds: Double
    }

    let samples: [Sample]
    /// Punkte im Zeitraum vor dem Genauigkeitsfilter.
    let rawCount: Int
    /// Davon an der Genauigkeit gescheitert (doppelte Zeitstempel zählen nicht dazu – sie sind nicht ungenau).
    let rejectedCount: Int
    /// s, Länge der Zeiträume ohne Pausen – Bezug für die Abdeckung.
    let duration: TimeInterval

    init(points: [RoutePoint], intervals: [DateInterval], pauses: [DateInterval] = []) {
        // Jeder Punkt mit seinem Zeitraum: Das Gewicht reicht nie über eine Zeitraumgrenze (sonst zählte z. B. ein Stück
        // Halbzeitpause mit) – der letzte Punkt jedes Zeitraums gilt wie der letzte der Route 1 s.
        let inRange = points.compactMap { point in
            intervals.firstIndex { point.date >= $0.start && point.date < $0.end }.map { (point: point, interval: $0) }
        }
        .sorted { $0.point.date < $1.point.date }
        rawCount = inRange.count
        rejectedCount = inRange.filter { !Self.isValid($0.point) }.count
        var valid: [(point: RoutePoint, interval: Int)] = []
        for entry in inRange where Self.isValid(entry.point) && entry.point.date != valid.last?.point.date {
            valid.append(entry)
        }
        samples = valid.indices.map { index in
            let next = index + 1 < valid.count && valid[index + 1].interval == valid[index].interval ? valid[index + 1] : nil
            let gap = next.map { $0.point.date.timeIntervalSince(valid[index].point.date) } ?? 1
            return Sample(point: valid[index].point, seconds: min(gap, SpeedCleaning.maxGap))
        }
        duration = intervals.reduce(0) { total, interval in
            total + interval.duration - pauses.reduce(0) { $0 + (interval.intersection(with: $1)?.duration ?? 0) }
        }
    }

    static func isValid(_ point: RoutePoint) -> Bool {
        point.position.isValid && point.horizontalAccuracy.isFinite && point.horizontalAccuracy >= 0
            && point.horizontalAccuracy <= SpeedCleaning.maxHorizontalAccuracy
    }

    var seconds: TimeInterval { samples.reduce(0) { $0 + $1.seconds } }
}

/// Aufenthaltsdichte auf dem Platz (E37): 2-m-Raster, Zeit je Zelle, Gauß-Glättung mit 4 m ≈ GPS-Ungenauigkeit – ein
/// räumlicher Trend, keine exakte Position. Punkte knapp außerhalb (Toleranz) zählen am Rand, weiter draußen gar nicht.
nonisolated struct Heatmap: Equatable, Sendable {
    /// m je Zelle – feiner wäre Scheingenauigkeit bei 1-Hz-GPS.
    static let cellSize = 2.0
    /// m, σ der Glättung.
    static let smoothing = 4.0

    /// Über die Breite (x).
    let columns: Int
    /// Über die Länge (y); Zeile 0 = Tor A.
    let rows: Int
    /// 0…1 relativ zur dichtesten Zelle, zeilenweise.
    let values: [Double]
    /// s auf dem Platz (inkl. Toleranzstreifen) bzw. außerhalb.
    let onPitchSeconds: TimeInterval
    let outsideSeconds: TimeInterval

    /// `rotated`: Zeiträume, deren Punkte um 180° gedreht werden (Seitenwechsel, normalisierte Angriffsrichtung).
    init(track: PositionTrack, pitch: Pitch, rotated: [DateInterval] = []) {
        self.init(samples: PitchSamples(track: track, pitch: pitch, rotated: rotated), pitch: pitch)
    }

    init(samples: PitchSamples, pitch: Pitch) {
        columns = max(1, Int((pitch.width / Self.cellSize).rounded()))
        rows = max(1, Int((pitch.length / Self.cellSize).rounded()))
        var grid = Array(repeating: 0.0, count: columns * rows)
        for sample in samples.onPitch {
            let column = min(columns - 1, Int(sample.position.x * Double(columns)))
            let row = min(rows - 1, Int(sample.position.y * Double(rows)))
            grid[row * columns + column] += sample.seconds
        }
        onPitchSeconds = samples.onPitchSeconds
        outsideSeconds = samples.outsideSeconds
        let smoothed = Self.blur(grid, columns: columns, rows: rows, sigma: Self.smoothing / Self.cellSize)
        let peak = smoothed.max() ?? 0
        values = peak > 0 ? smoothed.map { $0 / peak } : smoothed
    }

    func value(column: Int, row: Int) -> Double {
        values[row * columns + column]
    }

    /// Anteil der gültigen GPS-Zeit auf dem Platz; nil ohne Punkte.
    var onPitchShare: Double? {
        let total = onPitchSeconds + outsideSeconds
        return total > 0 ? onPitchSeconds / total : nil
    }

    /// Laufweg in Platzkoordinaten (nicht begrenzt), getrennt an Lücken über 10 s – nie über eine Lücke verbunden.
    static func trail(track: PositionTrack, pitch: Pitch, rotated: [DateInterval] = []) -> [[PitchPosition]] {
        var segments: [[PitchPosition]] = []
        var previous: Date?
        for sample in track.samples {
            let position = PitchGeometry.position(sample.point.position, pitch: pitch)
            let shown = PitchSamples.isRotated(sample.point.date, rotated) ? position.rotated : position
            if let previous, sample.point.date.timeIntervalSince(previous) <= trailGap, !segments.isEmpty {
                segments[segments.count - 1].append(shown)
            } else {
                segments.append([shown])
            }
            previous = sample.point.date
        }
        return segments.filter { $0.count > 1 }
    }

    static let trailGap: TimeInterval = 10

    /// Trennbarer Gauß-Filter; am Rand auf die vorhandenen Zellen normiert, damit Randzonen nicht künstlich blasser werden.
    private static func blur(_ grid: [Double], columns: Int, rows: Int, sigma: Double) -> [Double] {
        let radius = max(1, Int((3 * sigma).rounded(.up)))
        let kernel = (-radius...radius).map { exp(-Double($0 * $0) / (2 * sigma * sigma)) }
        func pass(_ input: [Double], horizontal: Bool) -> [Double] {
            var output = Array(repeating: 0.0, count: input.count)
            for row in 0..<rows {
                for column in 0..<columns {
                    var sum = 0.0, weight = 0.0
                    for (index, k) in kernel.enumerated() {
                        let offset = index - radius
                        let c = horizontal ? column + offset : column, r = horizontal ? row : row + offset
                        guard c >= 0, c < columns, r >= 0, r < rows else { continue }
                        sum += input[r * columns + c] * k
                        weight += k
                    }
                    output[row * columns + column] = weight > 0 ? sum / weight : 0
                }
            }
            return output
        }
        return pass(pass(grid, horizontal: true), horizontal: false)
    }
}

/// GPS-Datenqualität in drei Stufen (E37) aus nachvollziehbaren Einzelwerten – bewusst keine zusammengerechnete Prozentzahl.
/// Die schwächste Einzelstufe zählt; `issues` sagt, warum. Nur das GPS selbst: Der Anteil im Platzrahmen gehört nicht
/// dazu (Bank oder Aufwärmen neben dem Platz sind kein GPS-Fehler) und steht getrennt.
nonisolated struct RouteQuality: Equatable, Sendable {
    enum Rating: Int, Comparable, Sendable {
        case insufficient, limited, good

        static func < (lhs: Rating, rhs: Rating) -> Bool { lhs.rawValue < rhs.rawValue }

        var title: String {
            switch self {
            case .good: String(localized: "gut")
            case .limited: String(localized: "eingeschränkt")
            case .insufficient: String(localized: "unzureichend")
            }
        }
    }

    /// Unter ~1 min gültiger Punkte keine Aussage.
    static let minimumPoints = 60
    /// Median der Positionsgenauigkeit, m.
    static let goodAccuracy = 8.0
    static let limitedAccuracy = 15.0
    /// Anteil der Zeit mit GPS-Punkten.
    static let goodCoverage = 0.9
    static let limitedCoverage = 0.6
    /// Anteil zu ungenauer Punkte.
    static let goodRejected = 0.1
    static let limitedRejected = 0.4

    let validPoints: Int
    let rejectedShare: Double?
    let coverage: Double?
    let medianAccuracy: Double?

    init(track: PositionTrack) {
        validPoints = track.samples.count
        rejectedShare = track.rawCount > 0 ? Double(track.rejectedCount) / Double(track.rawCount) : nil
        coverage = track.duration > 0 ? min(1, track.seconds / track.duration) : nil
        let accuracies = track.samples.map(\.point.horizontalAccuracy).sorted()
        medianAccuracy = accuracies.isEmpty ? nil : accuracies[accuracies.count / 2]
    }

    var rating: Rating {
        checks.map(\.rating).min() ?? .good
    }

    /// Warum nicht „gut“ – in Worten, schwächste zuerst.
    var issues: [String] {
        checks.filter { $0.rating < .good }.sorted { $0.rating < $1.rating }.map(\.text)
    }

    private var checks: [(rating: Rating, text: String)] {
        func percent(_ share: Double) -> Int { Int((share * 100).rounded()) }
        guard validPoints >= Self.minimumPoints else { return [(.insufficient, String(localized: "zu wenige gültige GPS-Punkte"))] }
        var checks: [(rating: Rating, text: String)] = []
        if let medianAccuracy {
            checks.append((grade(medianAccuracy, good: Self.goodAccuracy, limited: Self.limitedAccuracy, higherIsBetter: false),
                           String(localized: "GPS ungenau (Median ~\(Int(medianAccuracy.rounded())) m)")))
        }
        if let coverage {
            checks.append((grade(coverage, good: Self.goodCoverage, limited: Self.limitedCoverage, higherIsBetter: true),
                           String(localized: "\(100 - percent(coverage)) % der Zeit ohne GPS-Punkte")))
        }
        if let rejectedShare {
            checks.append((grade(rejectedShare, good: Self.goodRejected, limited: Self.limitedRejected, higherIsBetter: false),
                           String(localized: "\(percent(rejectedShare)) % der Punkte zu ungenau verworfen")))
        }
        return checks
    }

    private func grade(_ value: Double, good: Double, limited: Double, higherIsBetter: Bool) -> Rating {
        if higherIsBetter { return value >= good ? .good : value >= limited ? .limited : .insufficient }
        return value <= good ? .good : value <= limited ? .limited : .insufficient
    }
}
