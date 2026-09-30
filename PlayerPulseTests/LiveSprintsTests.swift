import Foundation
import Testing
@testable import PlayerPulse

// Phase 7.11 (E36): Live-Sprints auf der Watch – dieselbe Schwelle (`SprintThresholds` aus der Bestgeschwindigkeit) und
// dieselben Regeln (E33) wie am iPhone, auf 30-s-Ausschnitten. Ein Sprint zählt erst nach seinem Ende und nur, wenn er
// vollständig im Ausschnitt liegt – nie doppelt. Pausen (`WorkoutPauses`): GPS-Punkte darin zählen nirgends.

private let t0 = Date(timeIntervalSinceReferenceDate: 815_000_000)

private func sample(_ seconds: TimeInterval, _ speed: Double, horizontalAccuracy: Double = 5) -> SpeedSample {
    SpeedSample(date: t0.addingTimeInterval(seconds), speed: speed, speedAccuracy: 0.3, horizontalAccuracy: horizontalAccuracy)
}

/// Saubere 1-Hz-Serie ab `start` Sekunden.
private func series(_ speeds: [Double], from start: TimeInterval = 0) -> [SpeedSample] {
    speeds.enumerated().map { sample(start + Double($0.offset), $0.element) }
}

/// Wie `WorkoutManager.recordSpeeds` (privat, Watch): Punkt für Punkt, Ausschnitt 30 s, dann `update`.
/// `counts[i]` = Zählung nach dem i-ten Punkt.
private func feed(_ route: [SpeedSample], best: Double, window: TimeInterval = 30) -> (live: LiveSprints, counts: [Int]) {
    var live = LiveSprints(best: best), recent: [SpeedSample] = [], counts: [Int] = []
    for point in route.sorted(by: { $0.date < $1.date }) {
        recent = (recent + [point]).filter { point.date.timeIntervalSince($0.date) <= window }
        live.update(recent)
        counts.append(live.count)
    }
    return (live, counts)
}

/// iPhone-Auswertung derselben Route (ganze Aufzeichnung).
private func phone(_ route: [SpeedSample], best: Double) -> SprintSummary {
    SprintSummary(analysis: SpeedAnalysis(samples: route), threshold: SprintThresholds.sprint(best: best))
}

/// Bestwert 10 m/s → Schwelle 8 m/s. Zwei Sprints, Beschleunigungen ≤ 5 m/s² (keine Spitze):
/// A: t 3…6 s (8 / 9,5 / 9,5 / 8), B: t 10…15 s (6 × 8).
private let twoSprints = series([3, 3, 3, 8, 9.5, 9.5, 8, 3, 3, 3, 8, 8, 8, 8, 8, 8, 3, 3, 3])

// MARK: - Schwelle und Context

struct LiveSprintsThresholdTests {
    /// Dieselbe Schwelle wie am iPhone: 80 % der Bestgeschwindigkeit, mindestens 18 km/h.
    @Test func thresholdFromBest() {
        #expect(LiveSprints(best: 10).threshold == 8)
        #expect(LiveSprints(best: 10).threshold == SprintThresholds.sprint(best: 10))
        #expect(LiveSprints(best: 5).threshold == SprintThresholds.minimumSprint)
    }

    /// Ohne Sprint: Anzahl 0, kein letzter Sprint, kein Durchschnitt (nie 0 km/h); leere/einzelne Punkte ändern nichts.
    @Test func emptyStaysEmpty() {
        var live = LiveSprints(best: 10)
        live.update([])
        live.update(series([9]))
        live.update([sample(0, 9), sample(0, 9)]) // gleicher Zeitstempel: kein Ausschnitt
        #expect(live.count == 0 && live.last == nil && live.averageSpeed == nil)
    }

    /// iPhone → Watch über den Application Context ("sprintBest"); fehlend/unplausibel → nil (dann keine Live-Sprints).
    @Test func contextRoundTripAndTolerantReading() {
        #expect(LiveSprints.best(context: LiveSprints.context(best: 8.6)) == 8.6)
        #expect(Set(LiveSprints.context(best: 8.6).keys) == ["sprintBest"])
        #expect(LiveSprints.context(best: nil).isEmpty)
        #expect(LiveSprints.best(context: [:]) == nil)
        for invalid: Any in [0.0, -1.0, Double.infinity, Double.nan, "8.6", [8.6]] {
            #expect(LiveSprints.best(context: ["sprintBest": invalid]) == nil)
        }
    }
}

// MARK: - Zählen

struct LiveSprintsCountingTests {
    /// Ein Sprint zählt erst, wenn er vorbei ist: nach dem ersten langsameren Punkt UND dessen Nachfolger (der neueste
    /// Punkt ist noch unsicher). Werte wie am iPhone.
    @Test func countsOnlyAfterSprintEnded() throws {
        let route = series([3, 3, 3, 8, 9.5, 9.5, 8, 3, 3, 3])
        let (live, counts) = feed(route, best: 10)
        #expect(counts == [0, 0, 0, 0, 0, 0, 0, 0, 1, 1])
        let sprint = try #require(live.last)
        #expect(sprint.start == t0.addingTimeInterval(3) && sprint.end == t0.addingTimeInterval(6))
        #expect(sprint.distance == 27 && sprint.peakSpeed == 9.5)
        #expect(live.sprints == phone(route, best: 10).sprints)
    }

    /// Ein Sprint, der mit dem Ausschnitt endet (kein langsamerer Punkt danach), zählt noch nicht.
    @Test func runningSprintDoesNotCount() {
        var live = LiveSprints(best: 10)
        live.update(series([3, 3, 8, 9, 9, 9]))
        #expect(live.count == 0)
    }

    /// Überlappende Ausschnitte (Punkt für Punkt, in Paketen, derselbe Ausschnitt zweimal): jeder Sprint genau einmal.
    @Test func overlappingWindowsNeverCountTwice() {
        let (live, counts) = feed(twoSprints, best: 10)
        #expect(live.count == 2)
        #expect(counts.last == 2 && counts == counts.sorted()) // nie mehr, nie zurück
        #expect(live.sprints == phone(twoSprints, best: 10).sprints)

        var repeated = LiveSprints(best: 10)
        for end in stride(from: 5, through: twoSprints.count, by: 5) {
            repeated.update(Array(twoSprints[..<end]))
            repeated.update(Array(twoSprints[..<end]))
        }
        repeated.update(twoSprints)
        #expect(repeated.sprints == live.sprints)
    }

    /// Beginnt der Ausschnitt mitten im Sprint (Anfang evtl. abgeschnitten), zählt er nicht; ein Punkt davor genügt.
    @Test func sprintAtWindowStartDoesNotCount() {
        var cut = LiveSprints(best: 10)
        cut.update(series([8, 9.5, 8, 3, 3, 3]))
        #expect(cut.count == 0)
        var whole = LiveSprints(best: 10)
        whole.update(series([3, 8, 9.5, 8, 3, 3]))
        #expect(whole.count == 1)
    }

    /// Einzelne schnelle Punkte sind nie ein Sprint – weder als GPS-Spitze noch als plausibler Einzelwert.
    @Test func singlePointIsNoSprint() {
        for route in [series([3, 3, 3, 9, 3, 3, 3]), series([6, 6, 6, 8.5, 6, 6, 6])] {
            #expect(feed(route, best: 10).live.count == 0)
            #expect(phone(route, best: 10).count == 0)
        }
    }

    /// Fahrzeug (≥ 25,2 km/h länger als 10 s) ist kein Sprint – auch nicht, wenn der Ausschnitt nur noch das Ende sieht.
    @Test func vehicleIsNoSprint() {
        let route = series([3, 3, 3] + Array(repeating: 8.5, count: 15) + Array(repeating: 3, count: 40))
        #expect(phone(route, best: 10).count == 0)
        #expect(feed(route, best: 10).counts.allSatisfy { $0 == 0 })
    }

    /// Schnell, aber länger als 10 s (unter Fahrzeugtempo) ist kein Sprint – auch nicht am Ende des Ausschnitts.
    @Test func longRunIsNoSprint() {
        let route = series([3, 3, 3, 5] + Array(repeating: 6.6, count: 14) + Array(repeating: 3, count: 40))
        #expect(phone(route, best: 8).count == 0)
        #expect(feed(route, best: 8).live.count == 0)
    }

    /// Ø Sprinttempo = Gesamtdistanz / Gesamtzeit (wie am iPhone) und nie über der höchsten Spitze.
    @Test func averageIsTotalDistanceOverTimeAndNotAbovePeak() throws {
        let live = feed(twoSprints, best: 10).live
        let average = try #require(live.averageSpeed)
        #expect(average == phone(twoSprints, best: 10).averageSpeed)
        #expect(abs(average - (27 + 40) / 8) < 1e-9) // nicht (9 + 8) / 2
        let peak = try #require(live.sprints.map(\.peakSpeed).max())
        #expect(average <= peak)
        #expect(SprintSummary.averageSpeed([]) == nil)
    }
}

// MARK: - Gleich wie das iPhone

/// Reproduzierbarer Zufall (SplitMix64) – gleiche Reihen bei jedem Lauf.
nonisolated private struct SplitMix64: RandomNumberGenerator {
    var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

/// Fußball-Route in 1-s-Schritten: Traben, Sprints (2–8 s), lange schnelle Läufe, Einzelspitzen, kurze GPS-Lücken.
/// Beginnt und endet langsam (ein Sprint am allerersten Punkt oder ohne Nachfolger zählt live bewusst nicht).
private func footballRoute(_ rng: inout SplitMix64) -> [SpeedSample] {
    var speeds: [Double?] = [3, 3]
    var jog = 3.0
    while speeds.count < 300 {
        switch Double.random(in: 0..<1, using: &rng) {
        case ..<0.08:
            let top = Double.random(in: 6.5...10, using: &rng)
            speeds += [5.5] + (0..<Int.random(in: 2...8, using: &rng)).map { _ in top + Double.random(in: -0.8...0.4, using: &rng) } + [5]
        case ..<0.1:
            speeds += (0..<Int.random(in: 11...16, using: &rng)).map { _ in Double.random(in: 6.5...6.9, using: &rng) }
        case ..<0.12:
            speeds.append(Double.random(in: 9...10.9, using: &rng))
        case ..<0.13:
            speeds += Array(repeating: nil, count: Int.random(in: 1...5, using: &rng))
        default:
            jog = min(max(jog + Double.random(in: -1...1, using: &rng), 1), 5)
            speeds.append(jog)
        }
    }
    speeds += [3, 3, 3]
    return speeds.enumerated().compactMap { index, speed in speed.map { sample(Double(index), $0) } }
}

struct LiveSprintsMatchPhoneTests {
    /// Feste Route mit allem, was vorkommt: zwei Sprints, zwei direkt hintereinander, Spitze, langer Lauf (> 10 s),
    /// Fahrt (≥ 7 m/s, 20 s) und ein Sprint direkt nach einer GPS-Lücke → live dieselben Sprints wie am iPhone.
    @Test func knownRouteMatchesPhone() {
        let route = series([3, 3.5, 4, 3.5, 3, 3])                                         // t 0–5
            + series([5.5, 7, 8, 8.2, 7.5, 5], from: 6)                                     // Sprint t 7–10
            + series([4, 3, 3, 3, 3, 3, 3, 3], from: 12)
            + series([6, 7, 7.5, 7, 5.5, 7, 7.8, 7.2, 5], from: 20)                         // zwei Sprints, 1 Punkt dazwischen
            + series([4, 3, 3, 3, 3, 3, 3, 3, 3, 3], from: 29)
            + series([3, 3, 9.5, 3, 3], from: 39)                                           // Einzelspitze
            + series([3, 3, 3, 3, 3, 3], from: 44)
            + series([5] + Array(repeating: 6.6, count: 13) + [5], from: 50)               // 12 s schnell: kein Sprint
            + series(Array(repeating: 3, count: 10), from: 65)
            + series([5] + Array(repeating: 8, count: 20) + [5], from: 75)                 // Fahrt
            + series(Array(repeating: 3, count: 10), from: 97)
            + series([7, 7.5, 7.2, 4, 3, 3, 3, 3, 3, 3, 3], from: 112)                      // nach 6 s Lücke
        let expected = phone(route, best: 8)
        #expect(expected.count == 4)
        #expect(feed(route, best: 8).live.sprints == expected.sprints)
    }

    /// Zufällige Fußball-Routen (fester Seed), Punkt für Punkt mit 30-s-Ausschnitt: dieselben Sprints wie am iPhone.
    @Test func randomRoutesMatchPhone() {
        var rng = SplitMix64(seed: 7_11)
        var sprints = 0
        for number in 0..<200 {
            let route = footballRoute(&rng)
            let best = Double.random(in: 7...11, using: &rng)
            let expected = phone(route, best: best)
            let live = feed(route, best: best).live
            sprints += expected.count
            #expect(live.count == expected.count, "Route \(number)")
            #expect(live.sprints == expected.sprints, "Route \(number)")
        }
        #expect(sprints > 200) // die Routen enthalten wirklich Sprints
    }
}

// MARK: - Bekannte Abweichungen (Prove-It, E36)

struct LiveSprintsKnownIssueTests {
    /// Ende einer schnellen Fahrt (> 39,6 km/h): Solange die Fahrt ganz im Ausschnitt liegt, greift die Fahrzeugregel.
    /// Sieht der Ausschnitt nur noch ≤ 10 s davon, fallen die Punkte > 11 m/s als Obergrenze weg – das Bremsen
    /// (11 → 9 m/s) beginnt dann NACH dem ersten Punkt des Ausschnitts und zählt live als Sprint. iPhone: 0.
    @Test func endOfFastVehicleIsNoLiveSprint() {
        let route = series([3, 3, 3] + Array(repeating: 15, count: 40) + [11, 9, 7, 5] + Array(repeating: 3, count: 40))
        #expect(phone(route, best: 10).count == 0)
        #expect(feed(route, best: 10).live.count == 0)
    }

    /// Langer schneller Lauf (12 s, kein Sprint) mit einem ungültigen GPS-Punkt (Genauigkeit 25 m): Liegt dieser Punkt
    /// genau am Anfang des Ausschnitts, beginnt der Rest des Laufs (≤ 10 s) „nach“ dem Ausschnittsanfang und zählt live.
    @Test func invalidPointAtWindowStartIsNoLiveSprint() {
        var route = series([3, 3, 3, 3, 3] + Array(repeating: 6.6, count: 14) + Array(repeating: 3, count: 30))
        route[7] = sample(7, 6.6, horizontalAccuracy: 25)
        #expect(phone(route, best: 8).count == 0)
        #expect(feed(route, best: 8).live.count == 0)
    }
}

// MARK: - Pausen

struct WorkoutPausesTests {
    private func at(_ seconds: TimeInterval) -> Date { t0.addingTimeInterval(seconds) }
    private func interval(_ start: TimeInterval, _ end: TimeInterval) -> DateInterval { DateInterval(start: at(start), end: at(end)) }

    /// Ereignisse in beliebiger Reihenfolge; mehrere Pausen.
    @Test func orderDoesNotMatter() {
        let events: [(date: Date, isPause: Bool)] = [(at(80), false), (at(10), true), (at(60), true), (at(20), false)]
        #expect(WorkoutPauses.intervals(events, end: at(100)) == [interval(10, 20), interval(60, 80)])
        #expect(WorkoutPauses.intervals([], end: at(100)).isEmpty)
    }

    /// Doppelte Pausen/Fortsetzen zählen einmal (erste Pause, erstes Fortsetzen); Fortsetzen ohne Pause wird ignoriert.
    @Test func duplicatesCountOnce() {
        let events: [(date: Date, isPause: Bool)] = [(at(5), false), (at(10), true), (at(12), true), (at(20), false), (at(25), false)]
        #expect(WorkoutPauses.intervals(events, end: at(100)) == [interval(10, 20)])
    }

    /// Offene Pause läuft bis zum Workout-Ende; liegt das Ende davor, bleibt es ein leerer Zeitpunkt (nie negativ).
    @Test func openPauseRunsUntilEnd() {
        #expect(WorkoutPauses.intervals([(at(30), true)], end: at(100)) == [interval(30, 100)])
        #expect(WorkoutPauses.intervals([(at(30), true)], end: at(10)) == [interval(30, 30)])
    }

    /// Grenzen: Punkte genau auf Pause und Fortsetzen gehören zur Pause, knapp davor/danach nicht.
    @Test func boundariesBelongToPause() {
        let pauses = [interval(10, 20)]
        #expect(WorkoutPauses.isPaused(at(10), in: pauses))
        #expect(WorkoutPauses.isPaused(at(15), in: pauses))
        #expect(WorkoutPauses.isPaused(at(20), in: pauses))
        #expect(!WorkoutPauses.isPaused(at(9.999), in: pauses))
        #expect(!WorkoutPauses.isPaused(at(20.001), in: pauses))
        #expect(!WorkoutPauses.isPaused(at(15), in: []))
    }

    /// Wie `RouteReader.locations`: GPS läuft in der Pause weiter (hier sogar ein „Sprint“ auf dem Weg zur Bank).
    /// Nach dem Filter dieselben Sprints und derselbe Höchstwert wie auf der Route ohne diese Punkte – iPhone und live.
    @Test func pausedPointsAreExcludedEverywhere() {
        let active = series([3, 3, 3, 8, 9.5, 9.5, 8, 3, 3, 3]) + series([3, 3, 8, 8, 8, 8, 3, 3, 3], from: 60)
        let inPause = series([3, 3, 9, 10, 10, 9, 3, 3], from: 20)
        let pauses = WorkoutPauses.intervals([(at(40), false), (at(20), true)], end: at(100))
        let route = (active + inPause).shuffled()
        let filtered = route.filter { !WorkoutPauses.isPaused($0.date, in: pauses) }

        #expect(filtered.sorted { $0.date < $1.date } == active)
        #expect(phone(route, best: 10).count == 3) // ohne Filter zählte der Pausen-„Sprint“ mit
        #expect(phone(filtered, best: 10).sprints == phone(active, best: 10).sprints)
        #expect(phone(filtered, best: 10).maxSpeed == 9.5)
        #expect(feed(filtered, best: 10).live.sprints == phone(active, best: 10).sprints)
    }
}
