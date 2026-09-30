import Foundation
import Testing
@testable import PlayerPulse

// Phase 7.13 (E38): Feldzonen, Aufenthaltszentrum, Halbzeitvergleich und Trainer-Bild – alles aus denselben zeitgewichteten
// Punkten wie die Heatmap (`PitchSamples`). Platzkoordinaten 0…1: x über die Breite ab links (Blick auf Tor B), y über die
// Länge ab Tor A. Normalisiert = Angriff immer Richtung Tor B; die Halbzeit mit Angriff Richtung Tor A wird um 180° gedreht.

private let t0 = Date(timeIntervalSinceReferenceDate: 815_000_000)
private let munich = GeoPoint(latitude: 48.137, longitude: 11.575)
/// Standardplatz 105 × 68 m, schräg zu Nord.
private let field = Pitch(name: "Sportpark Nord", center: munich, length: 105, width: 68, bearing: 37)

private func at(_ seconds: Double) -> Date { t0.addingTimeInterval(seconds) }
private func span(_ start: Double, _ end: Double) -> DateInterval { DateInterval(start: at(start), end: at(end)) }

private func point(_ seconds: Double, _ position: GeoPoint, accuracy: Double = 5) -> RoutePoint {
    RoutePoint(date: at(seconds), position: position, horizontalAccuracy: accuracy)
}

/// Geo-Punkt in Platzachsen (m ab Mitte, `along` Richtung Tor B, `across` nach rechts).
private func geo(along: Double, across: Double, on pitch: Pitch = field) -> GeoPoint {
    PitchGeometry.geo(along: along, across: across, pitch: pitch)
}

/// Geo-Punkt an der relativen Platzposition (x, y); außerhalb 0…1 = neben dem Platz.
private func spot(_ x: Double, _ y: Double, on pitch: Pitch = field) -> GeoPoint {
    geo(along: (y - 0.5) * pitch.length, across: (x - 0.5) * pitch.width, on: pitch)
}

/// `count` Punkte im 1-Hz-Takt ab `start` s an derselben Stelle.
private func stay(at position: GeoPoint, from start: Double, count: Int, accuracy: Double = 5) -> [RoutePoint] {
    (0..<count).map { point(start + Double($0), position, accuracy: accuracy) }
}

/// Spur über einen Zeitraum, der alle Testpunkte enthält.
private func track(_ points: [RoutePoint]) -> PositionTrack {
    PositionTrack(points: points, intervals: [span(0, 100_000)])
}

private func zones(_ points: [RoutePoint], pitch: Pitch = field, rotated: [DateInterval] = []) -> ZoneStats {
    ZoneStats(samples: PitchSamples(track: track(points), pitch: pitch, rotated: rotated))
}

/// Mitte jeder Zone (relativ) – weit weg von allen Grenzen.
private let thirdMiddle: [FieldZones.Third: Double] = [.low: 1.0 / 6, .middle: 0.5, .high: 5.0 / 6]
private let laneMiddle: [FieldZones.Lane: Double] = [.left: 6.92 / 68, .leftHalfSpace: 19.34 / 68, .center: 0.5,
                                                      .rightHalfSpace: 48.66 / 68, .right: 61.08 / 68]

private func isNear(_ position: PitchPosition?, _ x: Double, _ y: Double, _ tolerance: Double = 1e-9) -> Bool {
    guard let position else { return false }
    return abs(position.x - x) <= tolerance && abs(position.y - y) <= tolerance
}

// MARK: - Punkte im Platzrahmen

struct PitchSamplesTests {
    /// Im Platz unverändert, bis 5 m draußen an den Rand geklemmt, weiter draußen nur als Zeit außerhalb.
    @Test func insideNearbyOutside() {
        let inside = stay(at: spot(0.3, 0.6), from: 0, count: 10)
        let nearby = stay(at: geo(along: 0, across: 34 + 3), from: 10, count: 10)   // 3 m rechts der Seitenlinie
        let outside = stay(at: geo(along: 0, across: 34 + 8), from: 20, count: 10)  // 8 m rechts
        let samples = PitchSamples(track: track(inside + nearby + outside), pitch: field)
        #expect(samples.onPitch.count == 20)
        #expect(samples.onPitch.prefix(10).allSatisfy { isNear($0.position, 0.3, 0.6) })
        #expect(samples.onPitch.suffix(10).allSatisfy { $0.position.x == 1 && abs($0.position.y - 0.5) < 1e-9 })
        #expect(samples.onPitch.allSatisfy { $0.seconds == 1 })
        #expect(samples.onPitchSeconds == 20)
        #expect(samples.outsideSeconds == 10)
    }

    /// `rotated` ist halboffen [Beginn, Ende); ein gedrehter Randpunkt landet geklemmt am gegenüberliegenden Rand.
    @Test func rotationIsHalfOpen() {
        #expect(PitchSamples.isRotated(at(10), [span(10, 20)]))
        #expect(!PitchSamples.isRotated(at(20), [span(10, 20)]))
        #expect(!PitchSamples.isRotated(at(9.999), [span(10, 20)]))
        #expect(PitchSamples.isRotated(at(35), [span(10, 20), span(30, 40)]))
        #expect(!PitchSamples.isRotated(at(10), []))

        let points = [9.0, 10, 19, 20].map { point($0, spot(0.2, 0.1)) } + [point(25, geo(along: -20, across: 34 + 3))]
        let positions = PitchSamples(track: track(points), pitch: field, rotated: [span(10, 20), span(25, 26)]).onPitch.map(\.position)
        #expect(positions.count == 5)
        #expect(isNear(positions[0], 0.2, 0.1) && isNear(positions[3], 0.2, 0.1))
        #expect(isNear(positions[1], 0.8, 0.9) && isNear(positions[2], 0.8, 0.9))
        // 3 m rechts neben der Linie, 20 m Richtung Tor A → gedreht: am linken Rand, 20 m Richtung Tor B.
        #expect(positions[4].x == 0 && abs(positions[4].y - (0.5 + 20.0 / 105)) < 1e-9)
    }

    /// Die Heatmap rechnet aus genau diesen Punkten (Verhalten wie 7.12).
    @Test func heatmapUsesSamples() {
        let points = stay(at: spot(0.2, 0.1), from: 0, count: 30) + stay(at: geo(along: 0, across: 34 + 3), from: 30, count: 30)
            + stay(at: geo(along: 0, across: 34 + 8), from: 60, count: 10)
        let rotated = [span(15, 45)]
        let samples = PitchSamples(track: track(points), pitch: field, rotated: rotated)
        let heatmap = Heatmap(track: track(points), pitch: field, rotated: rotated)
        #expect(heatmap == Heatmap(samples: samples, pitch: field))
        #expect(heatmap.onPitchSeconds == samples.onPitchSeconds && heatmap.outsideSeconds == samples.outsideSeconds)
    }
}

// MARK: - Zonen und Grenzen

struct FieldZonesTests {
    /// Drittel bei 1/3 und 2/3; Korridore aus Strafraumbreite (40,32 m) und Torraumbreite (18,32 m) bei 68 m, symmetrisch.
    @Test func boundsFollowPitchMarkings() {
        #expect(FieldZones.thirdBounds == [1.0 / 3, 2.0 / 3])
        let bounds = FieldZones.laneBounds
        let meters: [Double] = [13.84, 24.84, 43.16, 54.16]
        #expect(bounds == meters.map { $0 / 68 })
        #expect(abs((bounds[3] - bounds[0]) * 68 - 40.32) < 1e-9)
        #expect(abs((bounds[2] - bounds[1]) * 68 - 18.32) < 1e-9)
        #expect(abs(bounds[0] + bounds[3] - 1) < 1e-12 && abs(bounds[1] + bounds[2] - 1) < 1e-12)
    }

    /// Halboffen: genau auf der Grenze → Zone danach (Richtung Tor B bzw. rechts), knapp davor → Zone davor. Linien selbst
    /// (geklemmte Randpunkte) gehören zur Randzone; die Achsen sind unabhängig.
    @Test func pointOnBoundaryBelongsToZoneAfter() {
        let thirds = FieldZones.Third.allCases, lanes = FieldZones.Lane.allCases
        for (index, bound) in FieldZones.thirdBounds.enumerated() {
            #expect(FieldZones.third(PitchPosition(x: 0.5, y: bound)) == thirds[index + 1], "\(bound)")
            #expect(FieldZones.third(PitchPosition(x: 0.5, y: bound.nextDown)) == thirds[index], "\(bound)")
        }
        for (index, bound) in FieldZones.laneBounds.enumerated() {
            #expect(FieldZones.lane(PitchPosition(x: bound, y: 0.5)) == lanes[index + 1], "\(bound)")
            #expect(FieldZones.lane(PitchPosition(x: bound.nextDown, y: 0.5)) == lanes[index], "\(bound)")
        }
        #expect(FieldZones.third(PitchPosition(x: 0, y: 0)) == .low && FieldZones.third(PitchPosition(x: 1, y: 1)) == .high)
        #expect(FieldZones.lane(PitchPosition(x: 0, y: 0)) == .left && FieldZones.lane(PitchPosition(x: 1, y: 1)) == .right)
        #expect(FieldZones.third(PitchPosition(x: 0.99, y: 0.5)) == .middle)
        #expect(FieldZones.lane(PitchPosition(x: 0.5, y: 0.99)) == .center)
    }

    /// Auf einem echten Platz (schräg zu Nord): 1 cm vor/hinter jeder Linie die richtige Zone; bis 5 m draußen Randzone,
    /// weiter draußen keine.
    @Test func centimetersAroundLinesOnARealPitch() {
        func zone(along: Double, across: Double) -> (third: FieldZones.Third, lane: FieldZones.Lane)? {
            PitchSamples(track: track([point(0, geo(along: along, across: across))]), pitch: field).onPitch.first
                .map { (FieldZones.third($0.position), FieldZones.lane($0.position)) }
        }
        let thirds = FieldZones.Third.allCases, lanes = FieldZones.Lane.allCases
        for (index, bound) in FieldZones.thirdBounds.enumerated() {
            let along = (bound - 0.5) * 105
            #expect(zone(along: along - 0.01, across: 0)?.third == thirds[index])
            #expect(zone(along: along + 0.01, across: 0)?.third == thirds[index + 1])
        }
        for (index, bound) in FieldZones.laneBounds.enumerated() {
            let across = (bound - 0.5) * 68
            #expect(zone(along: 0, across: across - 0.01)?.lane == lanes[index])
            #expect(zone(along: 0, across: across + 0.01)?.lane == lanes[index + 1])
        }
        #expect(zone(along: -52.5 - 3, across: 0)?.third == .low)   // 3 m hinter Torlinie A
        #expect(zone(along: 52.5 + 3, across: 0)?.third == .high)
        #expect(zone(along: 0, across: -34 - 4)?.lane == .left)
        #expect(zone(along: 0, across: 34 + 4)?.lane == .right)
        #expect(zone(along: 0, across: 34 + 6) == nil)
    }

    @Test func titles() {
        #expect(FieldZones.Third.allCases.map { $0.title(oriented: true) } == ["eigenes Drittel", "mittleres Drittel", "Angriffsdrittel"])
        #expect(FieldZones.Third.allCases.map { $0.title(oriented: false) } == ["Drittel Tor A", "mittleres Drittel", "Drittel Tor B"])
        #expect(FieldZones.Lane.allCases.map(\.title) == ["linker Flügel", "linker Halbraum", "Mitte", "rechter Halbraum", "rechter Flügel"])
    }
}

// MARK: - Zeitanteile und Aufenthaltszentrum

struct ZoneStatsTests {
    /// Gewichte aus `PositionTrack`: jeder Punkt bis zum nächsten, höchstens 2,5 s, der letzte 1 s – nichts über Lücken ergänzt.
    @Test func timeWeightedFromTrack() {
        let wingLow = spot(laneMiddle[.left]!, thirdMiddle[.low]!), centerHigh = spot(0.5, thirdMiddle[.high]!)
        let points = [0.0, 1, 2].map { point($0, wingLow) } + (10...14).map { point(Double($0), centerHigh) }
        let stats = zones(points)
        #expect(stats.lanes == [4.5, 0, 5, 0, 0])   // 1 + 1 + 2,5 (Lücke 8 s gedeckelt) | 4 × 1 + 1
        #expect(stats.thirds == [4.5, 0, 5])
        #expect(stats.seconds == 9.5)
        #expect(stats.share(FieldZones.Lane.left) == 4.5 / 9.5)
        #expect(stats.share(FieldZones.Third.high) == 5 / 9.5)
        #expect(stats.share(FieldZones.Lane.right) == 0)
    }

    /// Zu ungenaue Punkte (> 20 m) zählen in keiner Zone – der vorige gültige Punkt gilt höchstens 2,5 s weiter; 20 m zählt.
    @Test func inaccuratePointsDoNotCount() {
        let left = spot(laneMiddle[.left]!, 0.5), right = spot(laneMiddle[.right]!, 0.5)
        let points = [point(0, left)] + (1...5).map { point(Double($0), right, accuracy: 20.01) }
            + [point(6, left, accuracy: 20), point(7, left)]
        let stats = zones(points)
        #expect(stats.lanes == [4.5, 0, 0, 0, 0])   // 2,5 + 1 + 1
        #expect(stats.seconds == 4.5)
    }

    /// Nur Zeit im Platzrahmen: Drittel und Korridore ergeben zusammen genau `seconds`; weiter draußen zählt nirgends.
    @Test func onlyTimeOnThePitch() {
        let points = stay(at: spot(0.5, 0.5), from: 0, count: 20) + stay(at: geo(along: 0, across: 34 + 8), from: 20, count: 30)
            + stay(at: geo(along: 52.5 + 2, across: 0), from: 50, count: 10)
        let samples = PitchSamples(track: track(points), pitch: field)
        let stats = ZoneStats(samples: samples)
        #expect(stats.seconds == 30 && samples.outsideSeconds == 30)
        #expect(stats.thirds == [0, 20, 10])
        #expect(stats.thirds.reduce(0, +) == stats.seconds && stats.lanes.reduce(0, +) == stats.seconds)
    }

    /// Ohne Punkte im Platz: keine Anteile, kein Zentrum – nie 0 %.
    @Test func emptyHasNoSharesAndNoCenter() {
        let outsideOnly = zones(stay(at: geo(along: 0, across: 34 + 10), from: 0, count: 30))
        for stats in [zones([]), outsideOnly] {
            #expect(stats.seconds == 0 && stats.center == nil)
            #expect(stats.thirds == [0, 0, 0] && stats.lanes == [0, 0, 0, 0, 0])
            #expect(FieldZones.Third.allCases.allSatisfy { stats.share($0) == nil })
            #expect(FieldZones.Lane.allCases.allSatisfy { stats.share($0) == nil })
        }
    }

    /// Aufenthaltszentrum = zeitgewichteter Mittelwert – nach Zeit, nicht nach Punktzahl.
    @Test func centerIsTimeWeightedMean() {
        let points = stay(at: spot(0.2, 0.3), from: 0, count: 30) + stay(at: spot(0.8, 0.7), from: 30, count: 10)
        #expect(isNear(zones(points).center, 0.35, 0.4))
        // 10 Punkte im 3-s-Takt (je 2,5 s) gegen 25 Punkte im 1-s-Takt: je 25 s → Mitte, nicht (0,37; 0,41).
        let sparse = (0..<10).map { point(Double($0) * 3, spot(0.8, 0.7)) } + stay(at: spot(0.2, 0.3), from: 30, count: 25)
        #expect(isNear(zones(sparse).center, 0.5, 0.5))
    }

    /// Randpunkte (≤ 5 m draußen) zählen geklemmt am Rand, weiter draußen gar nicht.
    @Test func centerUsesClampedEdgePoints() {
        let points = stay(at: geo(along: 0, across: 34 + 3), from: 0, count: 10) + stay(at: spot(0.5, 0.5), from: 10, count: 10)
            + stay(at: geo(along: 0, across: 34 + 30), from: 20, count: 10)
        #expect(isNear(zones(points).center, 0.75, 0.5))   // (1 + 0,5) / 2 – ungeklemmt 0,772, mit „draußen“ noch weiter rechts
        let behindGoal = stay(at: geo(along: 52.5 + 4, across: 0), from: 0, count: 10) + stay(at: spot(0.5, 0.5), from: 10, count: 10)
        #expect(isNear(zones(behindGoal).center, 0.5, 0.75))
    }

    /// Anzeige in 5-%-Schritten (kaufmännisch gerundet), 0 … 100, monoton.
    @Test func roundedToFivePercentSteps() {
        #expect(ZoneStats.rounded(0) == 0 && ZoneStats.rounded(1) == 100 && ZoneStats.rounded(0.5) == 50)
        #expect(ZoneStats.rounded(0.0625) == 5)   // 6,25 %
        #expect(ZoneStats.rounded(0.125) == 15)   // 12,5 % → auf
        #expect(ZoneStats.rounded(0.375) == 40)   // 37,5 % → auf
        #expect(ZoneStats.rounded(0.02) == 0 && ZoneStats.rounded(0.03) == 5)
        #expect(ZoneStats.rounded(1.0 / 3) == 35 && ZoneStats.rounded(2.0 / 3) == 65)
        let steps = (0...1000).map { ZoneStats.rounded(Double($0) / 1000) }
        #expect(steps.allSatisfy { $0 % 5 == 0 && (0...100).contains($0) })
        #expect(zip(steps, steps.dropFirst()).allSatisfy { $0 <= $1 })
    }

    /// Korridore (Halbraum nur 11 m breit) in 10-%-Schritten.
    @Test func lanesRoundedToTenPercentSteps() {
        #expect(ZoneStats.laneStep == 10)
        #expect(ZoneStats.rounded(0.14, step: ZoneStats.laneStep) == 10 && ZoneStats.rounded(0.15, step: ZoneStats.laneStep) == 20)
        #expect(ZoneStats.rounded(0.25, step: ZoneStats.laneStep) == 30 && ZoneStats.rounded(0.04, step: ZoneStats.laneStep) == 0)
        #expect(ZoneStats.rounded(1, step: ZoneStats.laneStep) == 100 && ZoneStats.rounded(0, step: ZoneStats.laneStep) == 0)
        let steps = (0...1000).map { ZoneStats.rounded(Double($0) / 1000, step: ZoneStats.laneStep) }
        #expect(steps.allSatisfy { $0 % 10 == 0 && (0...100).contains($0) })
        #expect(zip(steps, steps.dropFirst()).allSatisfy { $0 <= $1 })
    }
}

// MARK: - Platzgrößen und Ausrichtungen

struct ZoneSizeAndOrientationTests {
    /// Gleiche relative Bewegung auf 105 × 68 bis 20 × 10 m, jede Ausrichtung, vom Äquator bis 65° N und im Süden → gleiche
    /// Zeiten je Zone und gleiches Zentrum. Route per Kugelrechnung (unabhängig von `PitchGeometry`).
    @Test(arguments: pitchTestPlaces) func sameRelativeMovementSameShares(center: GeoPoint) {
        typealias Step = (x: Double, y: Double, count: Int, lane: FieldZones.Lane, third: FieldZones.Third)
        var plan: [Step] = []
        for third in FieldZones.Third.allCases {
            for lane in FieldZones.Lane.allCases {
                plan.append((laneMiddle[lane]!, thirdMiddle[third]!, 1 + 3 * lane.rawValue + third.rawValue, lane, third))
            }
        }
        // Knapp neben dem Platz (auf jeder Größe ≤ 5 m) → geklemmt in die Randzone.
        plan += [(1.05, 0.5, 7, .right, .middle), (-0.04, 1.0 / 6, 4, .left, .low), (0.5, 1.03, 5, .center, .high)]

        var lanes = [Double](repeating: 0, count: 5), thirds = [Double](repeating: 0, count: 3)
        var x = 0.0, y = 0.0, total = 0.0
        for step in plan {
            lanes[step.lane.rawValue] += Double(step.count)
            thirds[step.third.rawValue] += Double(step.count)
            x += min(max(step.x, 0), 1) * Double(step.count)
            y += min(max(step.y, 0), 1) * Double(step.count)
            total += Double(step.count)
        }

        for bearing in pitchTestBearings {
            for size in [(length: 105.0, width: 68.0), (length: 90, width: 45), (length: 50, width: 30), (length: 20, width: 10)] {
                let pitch = Pitch(name: "", center: center, length: size.length, width: size.width, bearing: bearing)
                var points: [RoutePoint] = [], time = 0.0
                for step in plan {
                    let position = Sphere.point(along: (step.y - 0.5) * pitch.length, across: (step.x - 0.5) * pitch.width, on: pitch)
                    points += stay(at: position, from: time, count: step.count)
                    time += Double(step.count)
                }
                let stats = zones(points, pitch: pitch)
                let label = "\(center.latitude)° \(bearing)° \(size.length)×\(size.width)"
                #expect(stats.lanes == lanes, "\(label)")
                #expect(stats.thirds == thirds, "\(label)")
                #expect(isNear(stats.center, x / total, y / total, 1e-3), "\(label)")
            }
        }
    }
}

// MARK: - Normalisierte Angriffsrichtung

/// Spiel: Aufwärmen 0 s, Anpfiff 600 s, Halbzeit 1200 s, 2. Halbzeit 1500 s, Abpfiff 2100 s; Workout 0 … 2400 s.
private let fullMatch: [(MatchTimeline.Event.Kind, Double)] = [(.warmupStart, 0), (.matchStart, 600), (.firstHalfEnd, 1200),
                                                               (.secondHalfStart, 1500), (.matchEnd, 2100)]

private func session(kind: ActivitySession.Kind = .match, title: String = "Fußball",
                     events: [(MatchTimeline.Event.Kind, Double)]? = fullMatch, football: ActivitySession.FootballDetails? = nil,
                     heartRate: ActivitySession.HeartRate? = nil, energy: Double? = nil, distance: Double? = nil,
                     rating: ActivitySession.Rating? = nil) -> ActivitySession {
    let id = UUID()
    let timeline = events.map { events in
        MatchTimeline(activitySessionID: id, events: events.map { MatchTimeline.Event(date: at($0.1), kind: $0.0, source: .watch) })
    }
    return ActivitySession(id: id, source: .playerPulse, kind: kind, start: t0, duration: 2400, title: title, isIndoor: false,
                           distance: distance, energy: energy, heartRate: heartRate, hasRoute: true, rating: rating,
                           football: football, workoutID: id, matchID: nil, timeline: timeline)
}

struct NormalizationTests {
    /// Gedreht wird die Halbzeit mit Angriff Richtung Tor A; ohne bestätigte Richtung oder ohne beide Halbzeiten nichts.
    @Test func rotatedHalfFollowsFirstHalfAttack() throws {
        let play = try #require(PlayIntervals(session: session()))
        #expect(play.rotated(attack: .towardB) == [span(1500, 2100)])
        #expect(play.rotated(attack: .towardA) == [span(600, 1200)])
        #expect(play.rotated(attack: nil) == nil)
        let partial: [[(MatchTimeline.Event.Kind, Double)]] = [
            [(.matchStart, 600), (.firstHalfEnd, 1200), (.matchEnd, 1300)],   // Abbruch in der Halbzeit
            [(.matchStart, 600), (.firstHalfEnd, 1200)],                       // in der Pause beendet
            [(.matchStart, 600)],                                              // nur Anpfiff
        ]
        for events in partial {
            let onlyFirst = try #require(PlayIntervals(session: session(events: events)))
            #expect(onlyFirst.rotated(attack: .towardB) == nil && onlyFirst.rotated(attack: .towardA) == nil)
        }
        // Ohne Abpfiff läuft die 2. Halbzeit bis zum Workout-Ende – normalisierbar.
        let open = try #require(PlayIntervals(session: session(events: Array(fullMatch.dropLast()))))
        #expect(open.rotated(attack: .towardB) == [span(1500, 2400)])
    }

    /// Links/rechts aus Angriffssicht: Wer in beiden Halbzeiten auf derselben Seite spielt, steht roh nach dem Seitenwechsel
    /// auf der anderen Platzseite – normalisiert im selben Korridor und Drittel, für beide Richtungen und jede Ausrichtung.
    @Test(arguments: [AttackDirection.towardB, .towardA]) func sameWingBothHalves(attack: AttackDirection) throws {
        let play = try #require(PlayIntervals(session: session()))
        let rotated = try #require(play.rotated(attack: attack))
        let roles: [(x: Double, y: Double, lane: FieldZones.Lane, third: FieldZones.Third)] = [
            (0.9, 0.8, .right, .high), (0.1, 0.2, .left, .low), (0.3, 0.5, .leftHalfSpace, .middle)]
        for bearing in pitchTestBearings {
            let pitch = Pitch(name: "", center: munich, length: 100, width: 64, bearing: bearing)
            for role in roles {
                let normalized = PitchPosition(x: role.x, y: role.y)
                let points = play.halves.flatMap { half in
                    let raw = rotated.contains(half) ? normalized.rotated : normalized
                    return stay(at: spot(raw.x, raw.y, on: pitch), from: half.start.timeIntervalSince(t0), count: Int(half.duration))
                }
                let halves = PositionTrack(points: points, intervals: play.halves)
                let stats = ZoneStats(samples: PitchSamples(track: halves, pitch: pitch, rotated: rotated))
                // Genau die Zeit beider Halbzeiten – das Gewicht reicht nie über die Halbzeitpause.
                #expect(stats.seconds == play.halves.reduce(0) { $0 + $1.duration })
                #expect(stats.lanes[role.lane.rawValue] == stats.seconds, "\(bearing)° \(role.lane)")
                #expect(stats.thirds[role.third.rawValue] == stats.seconds, "\(bearing)° \(role.third)")
                #expect(isNear(stats.center, role.x, role.y))
                // Gegenprobe roh: je Halbzeit die andere Platzseite.
                let raw = ZoneStats(samples: PitchSamples(track: halves, pitch: pitch))
                #expect(raw.lanes[role.lane.rawValue] > 0 && raw.lanes[4 - role.lane.rawValue] > 0, "\(bearing)° \(role.lane)")
            }
        }
    }
}

// MARK: - 1. gegen 2. Halbzeit

/// Normalisierter Ablauf (Angriff nach oben), als Rohroute für die Angriffsrichtung der 1. Halbzeit: Aufwärmen links unten,
/// 1. HZ 400 s rechter Flügel im Angriffsdrittel + 200 s Zentrum Mitte, Halbzeitpause vor Tor A, 2. HZ 300 s rechter Flügel
/// oben + 300 s linker Halbraum Mitte, nach dem Abpfiff vor Tor B.
private func matchRoute(attack: AttackDirection) -> [RoutePoint] {
    let rotatedHalf = attack == .towardB ? 1500.0..<2100 : 600.0..<1200
    return (0..<2400).map { index in
        let second = Double(index)
        let planned: PitchPosition = switch second {
        case ..<600: PitchPosition(x: 0.1, y: 0.1)      // Aufwärmen (roh)
        case ..<1000: PitchPosition(x: 0.9, y: 0.8)
        case ..<1200: PitchPosition(x: 0.5, y: 0.5)
        case ..<1500: PitchPosition(x: 0.5, y: 0.1)     // Halbzeitpause (roh)
        case ..<1800: PitchPosition(x: 0.9, y: 0.8)
        case ..<2100: PitchPosition(x: 0.28, y: 0.5)
        default: PitchPosition(x: 0.5, y: 0.9)          // nach dem Abpfiff (roh)
        }
        let raw = rotatedHalf.contains(second) ? planned.rotated : planned
        return point(second, spot(raw.x, raw.y))
    }
}

struct HalfComparisonTests {
    /// Beide Halbzeiten normalisiert und getrennt – für beide Angriffsrichtungen dasselbe Ergebnis; Zentren je Halbzeit.
    @Test(arguments: [AttackDirection.towardB, .towardA]) func halvesAreNormalized(attack: AttackDirection) async throws {
        let play = try #require(PlayIntervals(session: session()))
        let comparison = try #require(await HalfComparison.compute(points: matchRoute(attack: attack), pauses: [], recording: span(0, 2400),
                                                                   pitch: field, play: play, attack: attack))
        let first = comparison.first.zones, second = comparison.second.zones
        #expect(first.lanes == [0, 0, 200, 0, 400] && first.thirds == [0, 200, 400])
        #expect(second.lanes == [0, 300, 0, 0, 300] && second.thirds == [0, 300, 300])
        #expect(first.seconds == 600 && second.seconds == 600)   // Aufwärmen, Pause, nach Abpfiff: nichts
        #expect(isNear(first.center, (0.9 * 400 + 0.5 * 200) / 600, (0.8 * 400 + 0.5 * 200) / 600))
        #expect(isNear(second.center, (0.9 + 0.28) / 2, (0.8 + 0.5) / 2))
        for side in [comparison.first, comparison.second, comparison.total] {
            #expect(side.quality.rating == .good)
            #expect(side.heatmap.onPitchSeconds == side.zones.seconds && side.heatmap.outsideSeconds == 0)
        }
        // Auch die Heatmap ist normalisiert: dichteste Zelle der 1. HZ rechts im Angriffsdrittel.
        let heatmap = comparison.first.heatmap
        let hottest = heatmap.values.indices.max { heatmap.values[$0] < heatmap.values[$1] } ?? 0
        #expect(hottest % heatmap.columns == Int(0.9 * Double(heatmap.columns)))
        #expect(hottest / heatmap.columns == Int(0.8 * Double(heatmap.rows)))
    }

    /// Gesamt = beide Halbzeiten zusammen (bis auf das 2,5-s-Gewicht am Halbzeitende, siehe Known Issue);
    /// Zentrum gesamt = zeitgewichtetes Mittel der Halbzeit-Zentren.
    @Test func totalCombinesBothHalves() async throws {
        let play = try #require(PlayIntervals(session: session()))
        let comparison = try #require(await HalfComparison.compute(points: matchRoute(attack: .towardB), pauses: [],
                                                                   recording: span(0, 2400), pitch: field, play: play, attack: .towardB))
        let first = comparison.first.zones, second = comparison.second.zones, total = comparison.total.zones
        for index in total.thirds.indices {
            #expect(abs(total.thirds[index] - first.thirds[index] - second.thirds[index]) <= 1.5)
        }
        for index in total.lanes.indices {
            #expect(abs(total.lanes[index] - first.lanes[index] - second.lanes[index]) <= 1.5)
        }
        let c1 = try #require(first.center), c2 = try #require(second.center)
        let weighted = PitchPosition(x: (c1.x * first.seconds + c2.x * second.seconds) / (first.seconds + second.seconds),
                                     y: (c1.y * first.seconds + c2.y * second.seconds) / (first.seconds + second.seconds))
        #expect(isNear(total.center, weighted.x, weighted.y, 1e-3))
        #expect(comparison.total.quality.validPoints == comparison.first.quality.validPoints + comparison.second.quality.validPoints)
    }

    /// Workout-Pausen (Punkte entfernt wie in `RouteReader.route`) zählen nirgends und mindern die Abdeckung nicht.
    @Test func pausesCountNowhere() async throws {
        let play = try #require(PlayIntervals(session: session()))
        let pauses = WorkoutPauses.intervals([(date: at(1600), isPause: true), (date: at(1660), isPause: false)], end: at(2400))
        // In der Pause steht der Spieler roh rechts oben = normalisiert links vor dem eigenen Tor.
        let route = matchRoute(attack: .towardB)
            .map { (1600..<1660).contains($0.date.timeIntervalSince(t0)) ? point($0.date.timeIntervalSince(t0), spot(0.9, 0.9)) : $0 }
            .filter { !WorkoutPauses.isPaused($0.date, in: pauses) }
        let comparison = try #require(await HalfComparison.compute(points: route, pauses: pauses, recording: span(0, 2400),
                                                                   pitch: field, play: play, attack: .towardB))
        let second = comparison.second
        // `WorkoutPauses.isPaused` ist geschlossen: 1600 … 1660 fallen weg. 99 + 2,5 (Lücke gedeckelt) + 139 (1661 … 1799)
        #expect(second.zones.lanes == [0, 300, 0, 0, 240.5])
        #expect(second.zones.thirds[FieldZones.Third.low.rawValue] == 0)
        #expect(second.quality.coverage == 1 && second.quality.rating == .good)
        #expect(comparison.first.zones.seconds == 600)
    }

    /// Endet die Aufzeichnung vor dem Abpfiff, zählt nur die aufgezeichnete Zeit.
    @Test func limitedToRecording() async throws {
        let play = try #require(PlayIntervals(session: session()))
        let comparison = try #require(await HalfComparison.compute(points: matchRoute(attack: .towardB), pauses: [],
                                                                   recording: span(0, 1800), pitch: field, play: play, attack: .towardB))
        #expect(comparison.second.zones.lanes == [0, 0, 0, 0, 300])
        #expect(comparison.second.quality.coverage == 1)
    }

    /// Ohne bestätigte Angriffsrichtung oder ohne 2. Halbzeit: kein Vergleich (nichts geraten).
    @Test func nilWithoutDirectionOrBothHalves() async throws {
        let route = matchRoute(attack: .towardB)
        let play = try #require(PlayIntervals(session: session()))
        #expect(await HalfComparison.compute(points: route, pauses: [], recording: span(0, 2400), pitch: field, play: play, attack: nil) == nil)
        let firstOnly = try #require(PlayIntervals(session: session(events: [(.matchStart, 600), (.firstHalfEnd, 1200), (.matchEnd, 1300)])))
        #expect(await HalfComparison.compute(points: route, pauses: [], recording: span(0, 2400), pitch: field, play: firstOnly,
                                             attack: .towardB) == nil)
    }
}

// MARK: - Trainer-Bild

private typealias PlanStep = (x: Double, y: Double, count: Int)
/// 120 s: 60 s rechter Flügel im oberen Drittel, 40 s Mitte, 20 s linker Flügel unten.
private let standardPlan: [PlanStep] = [(0.9, 0.85, 60), (0.5, 0.5, 40), (0.1, 0.15, 20)]

private func shareCard(_ session: ActivitySession, plan: [PlanStep] = standardPlan, accuracy: Double = 5, oriented: Bool = true,
                       period: String = "Spiel", pitch: Pitch = field) -> TrainerShareCard? {
    var points: [RoutePoint] = [], time = 0.0
    for step in plan {
        points += stay(at: spot(step.x, step.y, on: pitch), from: time, count: step.count, accuracy: accuracy)
        time += Double(step.count)
    }
    let track = PositionTrack(points: points, intervals: [span(0, time)])
    return TrainerShareCard(session: session, pitch: pitch, zones: ZoneStats(samples: PitchSamples(track: track, pitch: pitch)),
                            quality: RouteQuality(track: track), oriented: oriented, period: period)
}

private func details(_ position: String?, opponent: String? = nil) -> ActivitySession.FootballDetails {
    ActivitySession.FootballDetails(MatchRecord(date: at(600), type: .match, opponent: opponent, position: position))
}

/// Alle Texte eines Werts (rekursiv, auch Optionals und Listen) – neue Felder werden automatisch mitgeprüft.
private func strings(_ value: Any) -> [String] {
    if let text = value as? String { return [text] }
    return Mirror(reflecting: value).children.flatMap { strings($0.value) }
}

struct TrainerShareCardTests {
    /// Normalisiert: Angriffsdrittel zuerst (5-%-Schritte), Korridore links → rechts (10-%-Schritte), Minuten im Platz.
    @Test func textsOriented() throws {
        let card = try #require(shareCard(session(football: details("RA")), period: "1. Halbzeit"))
        #expect(card.title == "Spiel · 1. Halbzeit · 2 min")
        #expect(card.pitchName == "Sportpark Nord")
        #expect(card.position == "RA · Rechtsaußen")
        #expect(card.orientation == "Angriff nach oben, beide Halbzeiten gleich ausgerichtet")
        #expect(card.top == "gegnerisches Tor · Angriff ↑" && card.bottom == "eigenes Tor")
        #expect(card.minutes == 2)
        #expect(card.thirds == [.init(label: "Angriffsdrittel", percent: 50), .init(label: "mittleres Drittel", percent: 35),
                                .init(label: "eigenes Drittel", percent: 15)])
        #expect(card.lanes.map(\.label) == ["linker Flügel", "linker Halbraum", "Mitte", "rechter Halbraum", "rechter Flügel"])
        #expect(card.lanes.map(\.percent) == [20, 0, 30, 0, 50])
        #expect(card.quality == "GPS-Qualität gut")
        #expect(card.date.contains("2026"))
        #expect(TrainerShareCard.disclaimer.contains("GPS") && TrainerShareCard.disclaimer.contains("keine Bewertung"))
    }

    /// Nicht normalisiert: Beschriftung nach Toren des Platzes.
    @Test func textsCalibrated() throws {
        let card = try #require(shareCard(session(), oriented: false))
        #expect(card.thirds.map(\.label) == ["Drittel Tor B", "mittleres Drittel", "Drittel Tor A"])
        #expect(card.thirds.map(\.percent) == [50, 35, 15])
        #expect(card.orientation == "Platz wie kalibriert (Tor B oben), links/rechts mit Blick auf Tor B")
        #expect(card.top == "Tor B" && card.bottom == "Tor A")
    }

    /// Titel = Trainingsart (Fußball) bzw. Titel der Einheit, „gegen“ Gegner nur wenn eingetragen, Zeitraum, Minuten.
    @Test func titleByKindAndOpponent() {
        #expect(shareCard(session(kind: .friendly))?.title == "Testspiel · Spiel · 2 min")
        #expect(shareCard(session(kind: .teamTraining, events: nil), period: "ganze Aufzeichnung")?.title == "Training · ganze Aufzeichnung · 2 min")
        #expect(shareCard(session(kind: .run, title: "Laufen", events: nil), period: "ganze Aufzeichnung")?.title == "Laufen · ganze Aufzeichnung · 2 min")
        #expect(shareCard(session(football: details(nil, opponent: " FC Nord ")))?.title == "Spiel gegen FC Nord · Spiel · 2 min")
        var blank = details(nil)
        blank.opponent = "  "
        #expect(shareCard(session(football: blank))?.title == "Spiel · Spiel · 2 min")
    }

    /// Position nur aus der Einheit (E17/E32) – nie der Profil-Standard; unbekannte Kürzel bleiben, leer = keine.
    @Test func positionOnlyFromSession() {
        let profile = PlayerProfile(preferredPosition: "ST")
        let withoutPosition = session()
        #expect(withoutPosition.position(profile: profile) == "ST")   // Vorschlag in der App …
        #expect(shareCard(withoutPosition)?.position == nil)          // … nie auf dem Trainer-Bild
        #expect(shareCard(session(football: details(nil)))?.position == nil)
        #expect(shareCard(session(football: details("LV")))?.position == "LV · Linker Verteidiger")
        #expect(shareCard(session(football: details("XY")))?.position == "XY")
        var blank = details(nil)
        blank.position = "  "
        #expect(shareCard(session(football: blank))?.position == nil)
    }

    /// Keine Gesundheits- oder Belastungswerte in irgendeinem Text des Bilds – auch wenn die Einheit HF, Energie und RPE hat.
    @Test func noHealthValuesInAnyText() throws {
        let full = session(football: details("ZM", opponent: "SV Süd"), heartRate: .init(average: 157, max: 193, load: 211),
                           energy: 812, distance: 9876, rating: .init(rpe: 7, source: .watch))
        let terms = ["hf", "herz", "puls", "bpm", "hrv", "schlaf", "sleep", "heart", "kcal", "kalorie", "energie", "rpe",
                     "anstrengung", "belastung", "trimp", "bereitschaft", "readiness", "erholung", "vo₂", "vo2", "wellness",
                     "müdigkeit", "stress", "gewicht"]
        for oriented in [true, false] {
            for accuracy in [5.0, 12] {
                let card = try #require(shareCard(full, accuracy: accuracy, oriented: oriented, period: "2. Halbzeit"))
                let texts = strings(card) + [TrainerShareCard.disclaimer]
                #expect(texts.count >= 17 && texts.contains(card.title) && texts.contains("Mitte"))
                for text in texts {
                    for term in terms { #expect(!text.lowercased().contains(term), "„\(text)“ enthält „\(term)“") }
                    for value in ["157", "193", "211", "812", "9876"] { #expect(!text.contains(value), "„\(text)“ enthält \(value)") }
                }
            }
        }
        // Inhaltshinweis vor dem Teilen: nennt alles Persönliche, das im Bild steht.
        for item in ["Datum", "Uhrzeit", "Platzname", "Gegner", "Position"] {
            #expect(TrainerShareCard.contents.contains(item), "\(item)")
        }
    }

    /// Drittel in 5-%-, Korridore in 10-%-Schritten; Minuten = gerundete Zeit im Platz.
    @Test func percentagesAndMinutesAreRounded() throws {
        // Drittel 7 : 11 : 42 s → 11,7 % / 18,3 % / 70 %
        let thirds = try #require(shareCard(session(), plan: [(0.5, 5.0 / 6, 7), (0.5, 0.5, 11), (0.5, 1.0 / 6, 42)]))
        #expect(thirds.thirds.map(\.percent) == [10, 20, 70])
        #expect(thirds.lanes.map(\.percent) == [0, 0, 100, 0, 0])
        // Korridore 14 : 86 s → 14 % → 10, 86 % → 90
        let lanes = try #require(shareCard(session(), plan: [(laneMiddle[.left]!, 0.5, 14), (0.5, 0.5, 86)]))
        #expect(lanes.lanes.map(\.percent) == [10, 0, 90, 0, 0])
        #expect(lanes.thirds.map(\.percent) == [0, 100, 0])
        func minutes(_ seconds: Int) -> Int? { shareCard(session(), plan: [(0.5, 0.5, seconds)])?.minutes }
        #expect(minutes(89) == 1 && minutes(90) == 2 && minutes(150) == 3)
    }

    /// Korridore nur auf dem Großfeld (ab 90 × 45 m) – darunter schmaler als der GPS-Fehler; Drittel immer.
    @Test func lanesOnlyOnFullSizePitch() {
        let sizes: [(length: Double, width: Double, lanes: Bool)] = [(105, 68, true), (90, 45, true), (89.9, 68, false),
                                                                     (105, 44.9, false), (50, 30, false), (20, 10, false)]
        for size in sizes {
            let pitch = Pitch(name: "", center: munich, length: size.length, width: size.width, bearing: 37)
            #expect(pitch.isFullSize == size.lanes, "\(size)")
            let card = shareCard(session(), pitch: pitch)
            #expect(card?.lanes.count == (size.lanes ? 5 : 0), "\(size)")
            #expect(card?.thirds.map(\.percent) == [50, 35, 15], "\(size)")
        }
    }

    /// Unzureichende GPS-Qualität oder keine Zeit im Platz → kein Trainer-Bild; eingeschränkt → Bild mit Hinweis.
    @Test func nilWithoutHonestData() {
        #expect(shareCard(session(), plan: [(0.5, 0.5, 59)]) == nil)            // < 60 gültige Punkte
        #expect(shareCard(session(), accuracy: 16) == nil)                       // Median 16 m
        #expect(shareCard(session(), plan: [(1.3, 0.5, 120)]) == nil)            // gutes GPS, aber 20 m neben dem Platz
        #expect(shareCard(session(), accuracy: 12)?.quality == "GPS-Qualität eingeschränkt")

        // 50 zu ungenaue Punkte (rechts oben) zwischen 60 guten: zählen in keiner Zone, machen die Qualität unzureichend.
        let good = stay(at: spot(0.5, 0.5), from: 0, count: 60)
        let bad = (0..<50).map { point(Double($0) + 0.5, spot(0.9, 0.9), accuracy: 50) }
        let track = PositionTrack(points: good + bad, intervals: [span(0, 60)])
        let stats = ZoneStats(samples: PitchSamples(track: track, pitch: field))
        #expect(stats.lanes == [0, 0, 60, 0, 0])
        #expect(TrainerShareCard(session: session(), pitch: field, zones: stats, quality: RouteQuality(track: track),
                                 oriented: true, period: "Spiel") == nil)
    }
}

// MARK: - Bekannte Fehler (Prove-It, Stand 7.13 – schlagen fehl, bis behoben)

struct FieldZonesKnownIssueTests {
    /// „Gesamt = 1. + 2. Halbzeit“: Im Gesamtzeitraum gilt der letzte Punkt der 1. HZ bis zum ersten Punkt der 2. HZ
    /// (gedeckelt 2,5 s) statt 1 s wie in der 1. HZ allein – 1,5 s Halbzeitpause zählen mit (`PositionTrack` gewichtet über
    /// Zeitraumgrenzen hinweg). Gesamt ≠ Summe der Halbzeiten.
    @Test func totalIsExactlySumOfHalves() async throws {
        let play = try #require(PlayIntervals(session: session()))
        let comparison = try #require(await HalfComparison.compute(points: matchRoute(attack: .towardB), pauses: [],
                                                                   recording: span(0, 2400), pitch: field, play: play, attack: .towardB))
        let first = comparison.first.zones, second = comparison.second.zones, total = comparison.total.zones
        #expect(total.seconds == first.seconds + second.seconds)
        #expect(total.thirds == zip(first.thirds, second.thirds).map(+))
        #expect(total.lanes == zip(first.lanes, second.lanes).map(+))
        #expect(comparison.total.heatmap.onPitchSeconds == comparison.first.heatmap.onPitchSeconds + comparison.second.heatmap.onPitchSeconds)
    }
}
