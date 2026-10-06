import Foundation
import Testing
@testable import PlayerPulse

// Phase 7 (E13/E33): Sprintanalyse nur aus der GPS-Doppler-Geschwindigkeit der Route. Gefiltert wird erst hier (Rohdaten bleiben
// in Health), nie geschätzt; ein einzelner Messpunkt ist nie ein Sprint, ein isolierter (ohne Nachbarn) nie die Höchstgeschwindigkeit.
// Version 2: Höchstgeschwindigkeit = höchster bereinigter Punkt mit Nachbar (kein Fenster-Minimum mehr). Version 3: ein Punkt
// ÜBER allen Nachbarn ist schon ab 3 m/s² eine Spitze (sonst 6 m/s²). Mit Timeline (E30/E31)
// zählen nur 1. + 2. Halbzeit als Spiel – Aufwärmen, Halbzeitpause und alles nach dem Abpfiff nicht.

private let t0 = Date(timeIntervalSinceReferenceDate: 815_000_000)

private func sample(_ seconds: TimeInterval, _ speed: Double, speedAccuracy: Double? = 0.3, horizontalAccuracy: Double = 5) -> SpeedSample {
    SpeedSample(date: t0.addingTimeInterval(seconds), speed: speed, speedAccuracy: speedAccuracy, horizontalAccuracy: horizontalAccuracy)
}

/// Saubere Serie ab `start` Sekunden, Abstand `step` (1 Hz wie das Handgelenk-GPS).
private func series(_ speeds: [Double], from start: TimeInterval = 0, step: TimeInterval = 1) -> [SpeedSample] {
    speeds.enumerated().map { sample(start + Double($0.offset) * step, $0.element) }
}

private func speeds(_ samples: [SpeedSample]) -> [Double] { samples.map(\.speed) }

private func near(_ a: Double?, _ b: Double, _ tolerance: Double = 1e-9) -> Bool {
    a.map { abs($0 - b) <= tolerance } ?? false
}

/// Zwei Sprints mit bekannten Werten (Schwelle 7 m/s), Beschleunigungen ≤ 4 m/s² (keine Spitze):
/// A: t 3…6 s, 7 / 8,5 / 8,5 / 7 → 3 s, 7,75 + 8,5 + 7,75 = 24 m, anhaltend 8,5 m/s.
/// B: t 10…15 s, 6 × 7 → 5 s, 35 m, anhaltend 7 m/s.
private let twoSprints = series([3, 3, 3, 7, 8.5, 8.5, 7, 3, 3, 3, 7, 7, 7, 7, 7, 7, 3, 3])

// MARK: - GPS vorhanden

struct SprintAnalysisTests {
    /// Saubere 1-Hz-Serie: anhaltende Höchstgeschwindigkeit, Sprints mit trapezförmiger Distanz, Dauer, Tempo und Reihenfolge.
    @Test func knownSprintsInCleanSeries() throws {
        let analysis = SpeedAnalysis(samples: twoSprints)
        #expect(analysis.maxSpeed == 8.5)
        let efforts = analysis.efforts(above: 7)
        #expect(efforts.count == 2)
        let a = try #require(efforts.first), b = try #require(efforts.last)
        #expect(a.start == t0.addingTimeInterval(3))
        #expect(a.end == t0.addingTimeInterval(6))
        #expect(a.duration == 3)
        #expect(a.distance == 24)
        #expect(a.peakSpeed == 8.5)
        #expect(a.averageSpeed == 8)
        #expect(b.start == t0.addingTimeInterval(10))
        #expect(b.end == t0.addingTimeInterval(15))
        #expect(b.duration == 5)
        #expect(b.distance == 35)
        #expect(b.peakSpeed == 7)
        #expect(b.averageSpeed == 7)
    }

    /// Zusammenfassung: Anzahl, Distanz, Ø Sprinttempo = Gesamtdistanz / Gesamtzeit (nicht Mittel der Einzeltempi),
    /// längster Sprint = weitester, schnellster = höchste anhaltende Spitze – hier zwei verschiedene Sprints.
    @Test func summaryOfKnownSprints() throws {
        let summary = SprintSummary(analysis: SpeedAnalysis(samples: twoSprints), threshold: 7)
        #expect(summary.threshold == 7)
        #expect(summary.maxSpeed == 8.5)
        #expect(summary.count == 2)
        #expect(summary.distance == 59)
        #expect(near(summary.averageSpeed, 59.0 / 8)) // nicht (8 + 7) / 2
        #expect(summary.longest == summary.sprints.last)
        #expect(summary.fastest == summary.sprints.first)
    }

    /// „Längster Sprint“ = weitester (Anzeige in m), nicht der mit der längsten Dauer.
    @Test func longestIsFarthestNotLongestDuration() {
        // X: 5 s × 7 m/s = 35 m; Y: 4 s, 9,5 + 10 + 10 + 9,5 = 39 m.
        let summary = SprintSummary(analysis: SpeedAnalysis(samples: series([4, 7, 7, 7, 7, 7, 7, 4, 4, 9, 10, 10, 10, 9, 4])), threshold: 7)
        #expect(summary.sprints.map(\.distance) == [35, 39])
        #expect(summary.longest?.duration == 4)
        #expect(summary.longest?.distance == 39)
    }

    /// Unregelmäßige Abstände: Distanz trapezförmig mit der echten Zeit zwischen den Punkten.
    @Test func distanceUsesRealTimeBetweenPoints() throws {
        let samples = [sample(0, 6), sample(1, 8), sample(3, 8), sample(3.5, 6), sample(4.5, 5)]
        let effort = try #require(SpeedAnalysis(samples: samples).efforts(above: 6).first)
        #expect(effort.duration == 3.5)
        #expect(effort.distance == 26.5) // 7 × 1 s + 8 × 2 s + 7 × 0,5 s
    }

    /// Bestleistung 31,5 km/h, letzte Einheit 29,8 km/h → 95 % (Anzeige gerundet).
    @Test func shareOfBest() throws {
        let top = 29.8 / 3.6, best = 31.5 / 3.6
        let report = SprintReport(session: session(duration: 600), samples: series([3, 6, top, top, 6, 3]), best: best, sprintBase: best)
        #expect(near(report.main.maxSpeed, top))
        let share = try #require(report.shareOfBest)
        #expect(near(share, 29.8 / 31.5))
        #expect(Int((share * 100).rounded()) == 95)
        #expect(report.best == best)
        #expect(report.main.threshold == SprintThresholds.sprint(best: best))
    }

    /// Eingabereihenfolge egal: die Route wird nach Zeit sortiert.
    @Test func unsortedInputGivesSameResult() {
        let shuffled = Array(twoSprints.reversed())
        #expect(SpeedCleaning.clean(shuffled) == twoSprints)
        #expect(SpeedAnalysis(samples: shuffled).efforts(above: 7) == SpeedAnalysis(samples: twoSprints).efforts(above: 7))
    }
}

// MARK: - GPS fehlt – nichts wird geschätzt

struct SprintWithoutGPSTests {
    private func expectNothing(_ samples: [SpeedSample]) {
        let analysis = SpeedAnalysis(samples: samples)
        #expect(analysis.maxSpeed == nil)
        #expect(analysis.efforts(above: 0).isEmpty)
        let summary = SprintSummary(analysis: analysis, threshold: 5)
        #expect(summary.count == 0)
        #expect(summary.distance == 0)
        #expect(summary.averageSpeed == nil)
        #expect(summary.longest == nil)
        #expect(summary.fastest == nil)
    }

    @Test func noSamples() {
        expectNothing([])
        let report = SprintReport(session: session(duration: 5400, timeline: fullMatch()), samples: [], best: 8, sprintBase: 8)
        #expect(report.main.maxSpeed == nil)
        #expect(report.main.count == 0)
        #expect(report.warmup?.maxSpeed == nil)
        #expect(report.warmup?.count == 0)
        #expect(report.shareOfBest == nil)
    }

    /// Route ohne Geschwindigkeit (CLLocation.speed = −1): Positionen allein ergeben nie eine Geschwindigkeit.
    @Test func routeWithoutSpeed() {
        let samples = (0..<60).map { sample(Double($0), -1) }
        #expect(SpeedCleaning.clean(samples).isEmpty)
        expectNothing(samples)
    }

    /// Nur ungültige Punkte: Genauigkeit negativ/zu schlecht, Geschwindigkeit ungenau, zu schnell, NaN.
    @Test func onlyInvalidSamples() {
        let samples = [sample(0, 7, horizontalAccuracy: -1), sample(1, 7, horizontalAccuracy: 20.5), sample(2, 7, speedAccuracy: 2.5),
                       sample(3, 11.5), sample(4, .nan), sample(5, .infinity), sample(6, 7, horizontalAccuracy: .nan)]
        #expect(SpeedCleaning.clean(samples).isEmpty)
        expectNothing(samples)
    }

    /// Ein einzelner gültiger Punkt ist keine Höchstgeschwindigkeit.
    @Test func singleSample() {
        expectNothing([sample(0, 8)])
    }

    /// Keine Bestleistung (0) → kein Anteil, keine Division durch null; Schwelle = Untergrenze.
    @Test func zeroBestGivesNoShare() {
        let report = SprintReport(session: session(duration: 600), samples: series([1, 0.5, 0]), best: 0, sprintBase: 0)
        #expect(report.main.maxSpeed == 1)
        #expect(report.shareOfBest == nil)
        #expect(report.main.threshold == SprintThresholds.minimumSprint)
    }
}

// MARK: - Unrealistische Geschwindigkeiten

struct SpeedCleaningTests {
    /// Einzelspitze gegen beide Nachbarn (> 6 m/s² hin und zurück) fällt weg – auch unter 11 m/s.
    @Test func singleSpikeIsRemoved() {
        #expect(speeds(SpeedCleaning.clean(series([4, 4, 10.5, 4, 4]))) == [4, 4, 4, 4])
        // 7 → 15 → 7: schon über der Obergrenze.
        #expect(speeds(SpeedCleaning.clean(series([7, 7, 15, 7, 7]))) == [7, 7, 7, 7])
        #expect(SpeedAnalysis(samples: series([4, 4, 10.5, 4, 3])).maxSpeed == 4)
    }

    /// Eine Spitze macht den Lauf nicht länger oder weiter: Distanz ohne die Spitze.
    @Test func spikeDoesNotInflateDistance() throws {
        let effort = try #require(SpeedAnalysis(samples: series([4, 4, 10.5, 4, 4, 3])).efforts(above: 4).first)
        #expect(effort.distance == 16) // 4 m/s × 4 s, nicht 4 + 7,25 + 7,25 + 4
        #expect(effort.peakSpeed == 4)
    }

    /// Kein Filter für echte Tempowechsel: Sprung nur gegen EINEN von zwei Nachbarn bleibt (Antritt, Abstoppen).
    /// Version 2: Der letzte Punkt hat nur EINEN Nachbarn – springt er gegen ihn, ist er eine Spitze (Spec 7.10).
    @Test func stepChangeIsKept() {
        let samples = series([3, 3, 9.5, 9.5, 9.5, 3, 3])
        #expect(SpeedCleaning.clean(samples) == samples)
        #expect(SpeedAnalysis(samples: samples).maxSpeed == 9.5)
        let endingOnJump = series([3, 3, 9.5, 9.5, 9.5, 3])
        #expect(SpeedCleaning.clean(endingOnJump) == Array(endingOnJump.dropLast()))
        // Version 5 (E62): Ohne den gesprungenen Schlusspunkt ist kein Abbremsen gemessen – 9,5 bleibt unbestätigt.
        #expect(SpeedAnalysis(samples: endingOnJump).maxSpeed == nil)
    }

    /// Beschleunigung über die echte Zeit: 4 → 9 → 4 im 2-s-Abstand sind 2,5 m/s² – keine Spitze; im 1-s-Abstand (5 m/s²) schon.
    @Test func accelerationUsesTimeBetweenPoints() {
        let samples = series([4, 9, 4], step: 2)
        #expect(SpeedCleaning.clean(samples) == samples)
        #expect(SpeedCleaning.clean(series([4, 9, 4])).map(\.speed) == [4, 4])
    }

    /// Genau an der Grenze bleibt der Punkt: Höchstpunkt 3 m/s² (v3), Punkt unter/zwischen Nachbarn 6 m/s².
    @Test func spikeAtAccelerationLimitIsKept() {
        let peak = series([4, 7, 4])
        #expect(SpeedCleaning.clean(peak) == peak)
        let dip = series([10, 10, 4, 10, 10])
        #expect(SpeedCleaning.clean(dip) == dip)
        #expect(SpeedCleaning.clean(series([10, 10, 3.9, 10, 10])).map(\.speed) == [10, 10, 10, 10])
    }

    /// Über 11 m/s (39,6 km/h) ist GPS-Fehler – auch anhaltend; genau 11 bleibt.
    @Test func speedAboveLimitIsDropped() {
        #expect(SpeedAnalysis(samples: series([11.5, 11.5, 11.5, 11.5])).maxSpeed == nil)
        #expect(SpeedAnalysis(samples: series([11, 11, 11, 8])).maxSpeed == 11)
        #expect(SpeedAnalysis(samples: series([8, 8, 11.2, 11.2, 8, 8, 6])).maxSpeed == 8)
    }

    /// Genauigkeit: horizontal 0…20 m, Geschwindigkeit ≤ 2 m/s wenn bekannt (nil/negativ = unbekannt → bleibt).
    @Test func accuracyLimits() {
        #expect(SpeedCleaning.clean([sample(0, 7, horizontalAccuracy: 20)]).count == 1)
        #expect(SpeedCleaning.clean([sample(0, 7, horizontalAccuracy: 0)]).count == 1)
        #expect(SpeedCleaning.clean([sample(0, 7, horizontalAccuracy: 20.01)]).isEmpty)
        #expect(SpeedCleaning.clean([sample(0, 7, horizontalAccuracy: -1)]).isEmpty)
        #expect(SpeedCleaning.clean([sample(0, 7, speedAccuracy: 2)]).count == 1)
        #expect(SpeedCleaning.clean([sample(0, 7, speedAccuracy: 2.01)]).isEmpty)
        #expect(SpeedCleaning.clean([sample(0, 7, speedAccuracy: nil)]).count == 1)
        #expect(SpeedCleaning.clean([sample(0, 7, speedAccuracy: -1)]).count == 1)
        #expect(SpeedCleaning.clean([sample(0, 0)]).count == 1)
    }

    /// Ungenaue Punkte mitten im Lauf fallen weg – der Rest hängt nicht mehr zusammen (Lücke 4 s) → kein Sprint.
    @Test func inaccuratePointsBreakTheRun() {
        let samples = [sample(0, 9), sample(1, 9, horizontalAccuracy: 50), sample(2, 9, speedAccuracy: 5),
                       sample(3, 9, horizontalAccuracy: 50), sample(4, 9)]
        let analysis = SpeedAnalysis(samples: samples)
        #expect(analysis.maxSpeed == nil)
        #expect(analysis.efforts(above: 5).isEmpty)
    }

    /// Lücke > 2,5 s trennt: kein Sprint und keine Höchstgeschwindigkeit über die Lücke hinweg.
    @Test func gapsSplit() {
        let split = series([8, 8, 8, 6]) + series([8, 8, 8, 6], from: 5.75) // Lücke 2,75 s
        let efforts = SpeedAnalysis(samples: split).efforts(above: 7)
        #expect(efforts.map(\.duration) == [2, 2])
        #expect(efforts.map(\.distance) == [16, 16])

        let crossing = [sample(0, 6.5), sample(1, 9), sample(4, 9), sample(5, 6.5)] // 9 → 9 nur über 3 s Lücke
        // Version 2: 9 hat je einen Nachbarn (6,5; 2,5 m/s²) – Höchstwert ist der Punkt, kein Fenster über die Lücke.
        #expect(SpeedAnalysis(samples: crossing).maxSpeed == 9)
        #expect(SpeedAnalysis(samples: crossing).efforts(above: 7).isEmpty)
    }

    /// Genau 2,5 s Abstand hängt noch zusammen.
    @Test func gapAtLimitConnects() {
        let samples = series([8, 8]) + series([8, 8, 6], from: 3.5)
        #expect(SpeedAnalysis(samples: samples).efforts(above: 7).map(\.duration) == [4.5])
        #expect(SpeedAnalysis(samples: [sample(0, 9), sample(2.5, 8)]).maxSpeed == 9)
    }

    /// Ein einzelner Punkt über der Schwelle ist nie ein Sprint. Springt er steiler als 3 m/s² heraus (v3), ist er eine Spitze;
    /// sanft erreicht (Version 2: kein Fenster-Minimum mehr) ist er die Höchstgeschwindigkeit.
    @Test func singlePointAboveThresholdNeverCounts() {
        let analysis = SpeedAnalysis(samples: series([3, 3, 8, 3, 2]))
        #expect(analysis.efforts(above: 7).isEmpty)
        #expect(analysis.maxSpeed == 3)
        let gentle = SpeedAnalysis(samples: series([3, 5.5, 8, 5.5, 3]))
        #expect(gentle.efforts(above: 7).isEmpty)
        #expect(gentle.maxSpeed == 8)
        // Auch am Rand der Aufzeichnung. Version 5 (E62): Steigt das Tempo bis zum Ende, ist kein Abbremsen gemessen –
        // auch ein sanft erreichter Wert bleibt unbestätigt (kein Höchstwert).
        let edge = SpeedAnalysis(samples: series([3, 3, 8]))
        #expect(edge.efforts(above: 7).isEmpty)
        #expect(edge.maxSpeed == nil)
        #expect(SpeedAnalysis(samples: series([3, 5.5, 8])).maxSpeed == nil)
    }
}

// MARK: - Fahrzeug (vergessener Stopp)

struct SprintVehicleTests {
    /// Autofahrt mit 30 km/h über 5 min: weder Bestgeschwindigkeit noch Sprint. Das Anfahren darunter bleibt.
    @Test func carRideAt30IsDropped() {
        let car = 30 / 3.6
        let samples = series([3, 3, 4.5, 5, 7] + Array(repeating: car, count: 300) + [7, 5, 4.5, 3, 3])
        let analysis = SpeedAnalysis(samples: samples)
        #expect(analysis.efforts(above: 5).isEmpty)
        #expect(analysis.maxSpeed == 4.5) // Version 2: höchster Punkt mit Nachbar (vorher Fenster-Minimum 3)
        // Anfahren/Bremsen ab 18 km/h (5 m/s) gehören zur Fahrt und fallen mit weg; darunter bleibt alles.
        #expect(speeds(SpeedCleaning.clean(samples)) == [3, 3, 4.5, 4.5, 3, 3])
    }

    /// Echter Sprint mit 27 km/h über 8 s bleibt – auch direkt neben einer Autofahrt.
    @Test func footballSprintNextToCarRideStays() throws {
        let sprint = series([3, 3] + Array(repeating: 7.5, count: 9) + [3, 3]) // 7,5 m/s von 2 s bis 10 s
        let car = series(Array(repeating: 30 / 3.6, count: 300), from: 20)
        let analysis = SpeedAnalysis(samples: sprint + car)
        #expect(analysis.maxSpeed == 7.5)
        let effort = try #require(analysis.efforts(above: 7).first)
        #expect(analysis.efforts(above: 7).count == 1)
        #expect(effort.duration == 8)
        #expect(effort.distance == 60)
    }

    /// Grenze: 10 s am Stück ≥ 7 m/s bleiben, länger als 10 s fällt ganz weg (nicht nur der Rest).
    @Test func vehicleDurationLimit() {
        #expect(SpeedAnalysis(samples: series(Array(repeating: 8, count: 11) + [6.5])).maxSpeed == 8)   // 0 … 10 s
        #expect(SpeedAnalysis(samples: series(Array(repeating: 8, count: 12) + [6.5])).maxSpeed == nil) // 0 … 11 s
        // Ganz weg, auch Anfahren/Bremsen ab 18 km/h; was darunter liegt, bleibt.
        #expect(SpeedAnalysis(samples: series([5, 5] + Array(repeating: 8, count: 12) + [5, 5])).maxSpeed == nil)
        #expect(SpeedAnalysis(samples: series([4, 4, 5] + Array(repeating: 8, count: 12) + [5, 4, 3])).maxSpeed == 4)
        // Eine GPS-Lücke > 2,5 s trennt auch hier: 2 × 6 s bleiben.
        #expect(SpeedAnalysis(samples: series(Array(repeating: 8, count: 7)) + series(Array(repeating: 8, count: 7) + [6.5], from: 9)).maxSpeed == 8)
    }

    /// Autofahrt schneller als 11 m/s: Die Fahrzeugregel sieht auch die Punkte über 11 m/s und nimmt Anfahren/Bremsen
    /// ab 18 km/h mit – keine Stücke bleiben als Bestgeschwindigkeit oder „Sprint“ übrig.
    @Test func fastCarRideLeavesNoSpeed() {
        let accelerate = stride(from: 0.0, through: 13.5, by: 1.5).map { $0 }
        let brake = stride(from: 13.0, through: 0, by: -1).map { $0 }
        let leg = accelerate + Array(repeating: 14.0, count: 60) + brake
        let analysis = SpeedAnalysis(samples: series(leg + leg + leg))
        #expect((analysis.maxSpeed ?? 0) < SpeedCleaning.vehicleSpeed)
        #expect(analysis.efforts(above: SprintThresholds.minimumSprint).isEmpty)
    }
}

// MARK: - Mehrere Sprints, Schwellen

struct SprintSeparationTests {
    /// Ein Punkt unter der Schwelle trennt zwei Sprints; Reihenfolge chronologisch. Spitze = höchster Punkt des Laufs (v2).
    @Test func dipBelowThresholdSplits() {
        let efforts = SpeedAnalysis(samples: series([8, 8.5, 6.9, 8, 8, 6])).efforts(above: 7)
        #expect(efforts.map(\.start) == [t0, t0.addingTimeInterval(3)])
        #expect(efforts.map(\.peakSpeed) == [8.5, 8])
    }

    /// Genau auf der Schwelle zählt (≥), knapp darunter nicht.
    @Test func thresholdIsInclusive() {
        #expect(SpeedAnalysis(samples: series([7, 7, 6])).efforts(above: 7).count == 1)
        #expect(SpeedAnalysis(samples: series([7, 6.99])).efforts(above: 7).isEmpty)
    }

    /// Mindestens 1 s und 2 Punkte: 0,5 s reicht nicht, 1 s schon.
    @Test func minimumDuration() {
        #expect(SpeedAnalysis(samples: series([8, 8, 6], step: 0.5)).efforts(above: 7).isEmpty)
        #expect(SpeedAnalysis(samples: series([8, 8, 8, 6], step: 0.5)).efforts(above: 7).map(\.duration) == [1])
        #expect(SpeedAnalysis(samples: series([8, 8, 6])).efforts(above: 7).map(\.duration) == [1])
    }

    /// Schwellen relativ zur eigenen Bestleistung: 80 % (Sprint) bzw. 60 % (intensiv), mit Untergrenze 18 bzw. 14,4 km/h.
    @Test func personalThresholds() {
        #expect(SprintThresholds.sprint(best: 8.75) == 7)
        #expect(SprintThresholds.sprint(best: 10) == 8)
        #expect(SprintThresholds.sprint(best: 6.25) == 5) // genau an der Untergrenze
        #expect(SprintThresholds.sprint(best: 5.5) == 5)  // 4,4 → Untergrenze
        #expect(SprintThresholds.sprint(best: 0) == 5)
        #expect(SprintThresholds.intensive(best: 10) == 6)
        #expect(SprintThresholds.intensive(best: 5) == 4)
        #expect(near(SprintThresholds.minimumSprint * 3.6, 18))
    }

    /// Im Bericht gilt die persönliche Schwelle: 80 % von 8,75 = 7 m/s.
    @Test func reportUsesPersonalThreshold() {
        let report = SprintReport(session: session(duration: 600), samples: series([3, 6.9, 6.9, 3, 7, 7.2, 3]), best: 8.75, sprintBase: 8.75)
        #expect(report.main.threshold == 7)
        #expect(report.main.count == 1)
        #expect(report.main.sprints.first?.start == t0.addingTimeInterval(4))
    }

    /// Niedrige Bestleistung: Traben unter 18 km/h ist nie ein Sprint.
    @Test func lowBestKeepsFloor() {
        let report = SprintReport(session: session(duration: 600), samples: series([4.8, 4.9, 4.9, 4.8]), best: 5, sprintBase: 5)
        #expect(report.main.threshold == 5)
        #expect(report.main.count == 0)
    }
}

// MARK: - Aufwärmen und Spiel getrennt (E30/E31)

private func minute(_ m: Double) -> TimeInterval { m * 60 }

private func event(_ kind: MatchTimeline.Event.Kind, _ m: Double, plus seconds: TimeInterval = 0) -> MatchTimeline.Event {
    MatchTimeline.Event(date: t0.addingTimeInterval(minute(m) + seconds), kind: kind, source: .watch)
}

/// Aufwärmen ab 0', Anpfiff 20', Halbzeit 65', 2. Halbzeit 80', Abpfiff 125' (Workout endet 130').
private func fullMatch(end: Bool = true) -> [MatchTimeline.Event] {
    [event(.warmupStart, 0), event(.matchStart, 20), event(.firstHalfEnd, 65), event(.secondHalfStart, 80)]
        + (end ? [event(.matchEnd, 125)] : [])
}

private func session(duration: TimeInterval, kind: ActivitySession.Kind = .match, timeline events: [MatchTimeline.Event]? = nil) -> ActivitySession {
    let id = UUID()
    return ActivitySession(id: id, source: .playerPulse, kind: kind, start: t0, duration: duration, title: "Spiel", isIndoor: false,
                           distance: nil, energy: nil, heartRate: nil, hasRoute: nil, rating: nil, football: nil, workoutID: id,
                           matchID: nil, timeline: events.map { MatchTimeline(activitySessionID: id, events: $0) })
}

/// Ein Sprint um Minute `m` (mit Traben davor/danach), Spitze anhaltend.
private func burst(at m: Double, _ speeds: [Double]) -> [SpeedSample] {
    series([3, 3] + speeds + [3, 3], from: minute(m))
}

/// Sprints im Aufwärmen (9), 1. Halbzeit (8), Halbzeitpause (8,8), 2. Halbzeit (7,6) und nach dem Abpfiff (8,6).
private let matchSamples = burst(at: 10, [8.5, 9, 9, 8.5]) + burst(at: 30, [7.5, 8, 8, 7.5]) + burst(at: 70, [8.5, 8.8, 8.8, 8.5])
    + burst(at: 100, [7.2, 7.6, 7.6, 7.2]) + burst(at: 127, [8.6, 8.6, 8.6])

private func sprintMinutes(_ summary: SprintSummary?) -> [Double] {
    summary?.sprints.map { ($0.start.timeIntervalSince(t0) / 60).rounded(.down) } ?? []
}

struct SprintMatchSeparationTests {
    /// Nur 1. + 2. Halbzeit: Aufwärmen, Halbzeitpause und nach dem Abpfiff zählen nicht – das Aufwärmen steht getrennt.
    @Test func onlyPlayingTimeCounts() {
        let report = SprintReport(session: session(duration: minute(130), timeline: fullMatch()), samples: matchSamples, best: 8.75, sprintBase: 8.75)
        #expect(report.isSeparated)
        #expect(sprintMinutes(report.main) == [30, 100])
        #expect(report.main.maxSpeed == 8) // nicht 9 (Aufwärmen), 8,8 (Pause), 8,6 (nach Abpfiff)
        #expect(near(report.shareOfBest, 8 / 8.75))
        #expect(sprintMinutes(report.warmup) == [10])
        #expect(report.warmup?.maxSpeed == 9)
        #expect(report.warmup?.threshold == report.main.threshold)
    }

    /// Ohne Abpfiff läuft die 2. Halbzeit bis zum Workout-Ende – aber nicht darüber hinaus.
    @Test func withoutFinalWhistleSecondHalfRunsToWorkoutEnd() {
        let samples = matchSamples + burst(at: 135, [8.7, 8.7, 8.7])
        let report = SprintReport(session: session(duration: minute(130), timeline: fullMatch(end: false)), samples: samples, best: 8.75, sprintBase: 8.75)
        #expect(report.isSeparated)
        #expect(sprintMinutes(report.main) == [30, 100, 127])
        #expect(report.main.maxSpeed == 8.6)
    }

    /// Abbruch in der Halbzeit (Abpfiff ohne 2. Halbzeit) → nur die 1. Halbzeit.
    @Test func abandonedAtHalftime() {
        let events = [event(.warmupStart, 0), event(.matchStart, 20), event(.firstHalfEnd, 65), event(.matchEnd, 72)]
        let report = SprintReport(session: session(duration: minute(130), timeline: events), samples: matchSamples, best: 8.75, sprintBase: 8.75)
        #expect(sprintMinutes(report.main) == [30])
    }

    /// Workout in der Halbzeitpause beendet (weder 2. Halbzeit noch Abpfiff): die Pause läuft bis zum Ende, zählt nicht.
    @Test func endedDuringHalftimeWithoutWhistle() {
        let events = [event(.warmupStart, 0), event(.matchStart, 20), event(.firstHalfEnd, 65)]
        let report = SprintReport(session: session(duration: minute(130), timeline: events), samples: matchSamples, best: 8.75, sprintBase: 8.75)
        #expect(sprintMinutes(report.main) == [30])
        #expect(report.main.maxSpeed == 8)
    }

    /// Kein Sprint über den Anpfiff: Der Lauf wird geteilt (1 s Aufwärmen, 2 s Spiel), kein 4-s-Sprint.
    @Test func noSprintAcrossKickoff() {
        let samples = series([3, 8, 8, 8, 8, 8, 3], from: minute(20) - 2.5) // 19:58,5 … 20:02,5
        let report = SprintReport(session: session(duration: minute(130), timeline: fullMatch()), samples: samples, best: 8.75, sprintBase: 8.75)
        #expect(report.main.sprints.map(\.duration) == [2])
        // Version 5 (E62): Der Aufwärm-Teil endet am Anpfiff noch über der Schwelle – kein Abbremsen im Abschnitt, zählt nicht.
        #expect(report.warmup?.sprints.isEmpty == true)
    }

    /// Abschnitte halboffen [Beginn, Ende): Ein Punkt genau auf dem Anpfiff gehört zum Spiel, nicht mehr zum Aufwärmen.
    @Test func boundariesAreHalfOpen() {
        let samples = series([8, 8, 8, 8, 3], from: minute(20) - 2) // 19:58, 19:59, 20:00, 20:01, 20:02
        let report = SprintReport(session: session(duration: minute(130), timeline: fullMatch()), samples: samples, best: 8.75, sprintBase: 8.75)
        #expect(report.main.sprints.map(\.start) == [t0.addingTimeInterval(minute(20))])
        #expect(report.main.sprints.map(\.duration) == [1])
        #expect(report.warmup?.sprints.isEmpty == true) // E62: am Anpfiff abgeschnitten, kein Abbremsen gemessen
    }

    /// Kein Sprint über die Halbzeit – auch bei einer Pause kürzer als die Lückengrenze (sonst 4 s am Stück).
    @Test func noSprintAcrossShortHalftime() {
        let events = [event(.matchStart, 0), event(.firstHalfEnd, 45), event(.secondHalfStart, 45, plus: 1), event(.matchEnd, 90)]
        let samples = series([3, 8, 8, 8, 8, 8, 3], from: minute(45) - 2.5) // 44:58,5, 44:59,5 | 45:00,5 Pause | 45:01,5, 45:02,5
        let report = SprintReport(session: session(duration: minute(95), timeline: events), samples: samples, best: 8.75, sprintBase: 8.75)
        // Version 5 (E62): Der Teil der 1. Halbzeit endet an der Grenze ohne Abbremsen und zählt nicht.
        #expect(report.main.sprints.map(\.duration) == [1])
        #expect(report.main.distance == 8)
    }

    /// Ohne Timeline: ganze Aufzeichnung, nicht getrennt, kein Aufwärmen.
    @Test func withoutTimelineWholeRecording() {
        let report = SprintReport(session: session(duration: minute(130)), samples: matchSamples, best: 8.75, sprintBase: 8.75)
        #expect(!report.isSeparated)
        #expect(report.warmup == nil)
        #expect(sprintMinutes(report.main) == [10, 30, 70, 100, 127])
        #expect(report.main.maxSpeed == 9)
    }

    /// Timeline ohne Anpfiff (nur Aufwärmen, Abbruch): kein Spiel erfunden → wie ohne Timeline.
    @Test func timelineWithoutKickoffIsNotSeparated() {
        let report = SprintReport(session: session(duration: minute(130), timeline: [event(.warmupStart, 0)]), samples: matchSamples, best: 8.75, sprintBase: 8.75)
        #expect(!report.isSeparated)
        #expect(report.warmup == nil)
        #expect(report.main.count == 5)
    }

    /// Alte 5.7-Timeline ohne Aufwärmbeginn (Workout-Start = Anpfiff): Spielzeit wie gewohnt, kein leeres Aufwärmen.
    @Test func timelineFrom57WithoutWarmup() {
        let events = [event(.matchStart, 0), event(.firstHalfEnd, 45), event(.secondHalfStart, 60), event(.matchEnd, 105)]
        let samples = burst(at: 30, [7.5, 8, 8, 7.5]) + burst(at: 50, [8.5, 8.8, 8.8, 8.5]) + burst(at: 70, [7.2, 7.6, 7.6, 7.2])
        let report = SprintReport(session: session(duration: minute(110), timeline: events), samples: samples, best: 8.75, sprintBase: 8.75)
        #expect(report.isSeparated)
        #expect(report.warmup == nil)
        #expect(sprintMinutes(report.main) == [30, 70])
    }

    /// 5.7-Timeline, aber die Aufzeichnung begann vor dem Anpfiff: alles davor gilt als Aufwärmen, nicht als Spiel.
    @Test func timelineWithoutWarmupEventUsesWorkoutStart() {
        let events = [event(.matchStart, 20), event(.firstHalfEnd, 65), event(.secondHalfStart, 80), event(.matchEnd, 125)]
        let report = SprintReport(session: session(duration: minute(130), timeline: events), samples: matchSamples, best: 8.75, sprintBase: 8.75)
        #expect(sprintMinutes(report.main) == [30, 100])
        #expect(sprintMinutes(report.warmup) == [10])
    }

    /// Rohdaten in falscher Reihenfolge/doppelt: es gilt `cleanedEvents` (wie überall, E30).
    @Test func usesCleanedTimeline() {
        let events = [event(.matchStart, 50), event(.firstHalfEnd, 15), event(.secondHalfStart, 90)] + fullMatch()
        let report = SprintReport(session: session(duration: minute(130), timeline: events), samples: matchSamples, best: 8.75, sprintBase: 8.75)
        #expect(sprintMinutes(report.main) == [30, 100])
    }
}

// MARK: - Doppelte Zeitstempel

struct SprintDuplicateTimestampTests {
    /// Doppelter Zeitstempel in der Route (zwei Punkte mit gleicher Zeit) teilt einen Sprint in zwei.
    @Test func duplicateTimestampDoesNotSplitSprint() {
        let samples = series([3, 8, 8]) + [sample(2, 8)] + series([8, 3], from: 3)
        #expect(SpeedAnalysis(samples: samples).efforts(above: 7).map(\.duration) == [2])
    }
}
