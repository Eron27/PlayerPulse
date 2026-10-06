import Foundation
import Testing
@testable import PlayerPulse

// Phase 7.10 (Bug A/B): Geschwindigkeit Version 2 (`Shared/Speed.swift`, gemeinsam mit der Watch).
// Höchstwert = höchster bereinigter Punkt mit Nachbar (kein Fenster-Minimum), Spitze = Sprung gegen JEDEN vorhandenen
// Nachbarn (> 6 m/s², für einen Punkt über allen Nachbarn seit Version 3 schon > 3 m/s²), isolierte Punkte zählen nie. Invariante: Ø Sprinttempo ≤ schnellster Sprint ≤ Höchstgeschwindigkeit
// der Einheit ≤ Bestgeschwindigkeit. `diagnose` erklärt, was aus welchem Grund wegfiel.

private let t0 = Date(timeIntervalSinceReferenceDate: 815_000_000)

private func sample(_ seconds: TimeInterval, _ speed: Double, speedAccuracy: Double? = 0.3, horizontalAccuracy: Double = 5) -> SpeedSample {
    SpeedSample(date: t0.addingTimeInterval(seconds), speed: speed, speedAccuracy: speedAccuracy, horizontalAccuracy: horizontalAccuracy)
}

private func series(_ speeds: [Double], from start: TimeInterval = 0, step: TimeInterval = 1) -> [SpeedSample] {
    speeds.enumerated().map { sample(start + Double($0.offset) * step, $0.element) }
}

private func session(duration: TimeInterval, kind: ActivitySession.Kind = .teamTraining, start: Date = t0,
                     timeline events: [MatchTimeline.Event]? = nil) -> ActivitySession {
    let id = UUID()
    return ActivitySession(id: id, source: .playerPulse, kind: kind, start: start, duration: duration, title: "Training", isIndoor: false,
                           distance: nil, energy: nil, heartRate: nil, hasRoute: nil, rating: nil, football: nil, workoutID: id,
                           matchID: nil, timeline: events.map { MatchTimeline(activitySessionID: id, events: $0) })
}

/// Invariante aus der Spec – als eine Aussage, damit ein Verstoß den Fall nennt.
private func invariantHolds(_ summary: SprintSummary, best: Double) -> Bool {
    guard let top = summary.maxSpeed else { return summary.sprints.isEmpty }
    guard let fastest = summary.fastest, let average = summary.averageSpeed else { return top <= best }
    return average <= fastest.peakSpeed + 1e-9 && fastest.peakSpeed <= top && top <= best
}

/// Feldtest (Series 9): kurzer Antritt 5,2 → 7,2 m/s, sonst Traben – die 7,2 ist der Bestwert der Einheit.
/// Version 1 zeigte Spitze 18,7 km/h (Fenster-Minimum 5,2) und Ø 22,3 km/h (6,2 m/s).
private let fieldTest = series([3, 3, 3, 5.2, 7.2, 3, 3, 3])

// MARK: - Invariante

struct SpeedInvariantTests {
    @Test func fieldTestPatternKeepsInvariant() throws {
        let analysis = SpeedAnalysis(samples: fieldTest)
        #expect(analysis.maxSpeed == 7.2)
        // Mit der Untergrenze (5 m/s) ist der Antritt ein Sprint: Ø 6,2, Spitze 7,2 – nie mehr Ø > Spitze.
        let floor = SprintSummary(analysis: analysis, threshold: SprintThresholds.minimumSprint)
        let sprint = try #require(floor.sprints.first)
        #expect(floor.count == 1)
        #expect(sprint.peakSpeed == 7.2)
        #expect(abs(sprint.averageSpeed - 6.2) < 1e-9)
        #expect(invariantHolds(floor, best: 7.2))
        // Bestwert der Einheit = ihr Höchstwert → Schwelle 5,76 m/s, ein Punkt allein ist kein Sprint; Anteil 100 %.
        let report = SprintReport(session: session(duration: 600), samples: fieldTest, best: 7.2, sprintBase: 7.2)
        #expect(report.main.maxSpeed == 7.2)
        #expect(report.main.count == 0)
        #expect(report.shareOfBest == 1)
        #expect(invariantHolds(report.main, best: report.best))
    }

    /// Über den Store: Bestwert, Cache und Bericht der letzten Einheit halten die Invariante (auch mit älterer Bestleistung).
    @MainActor
    @Test func fieldTestPatternThroughSprintStore() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: "SpeedTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let now = t0.addingTimeInterval(10 * 86_400)
        let older = session(duration: 5400, start: t0), latest = session(duration: 5400, start: t0.addingTimeInterval(5 * 86_400))
        let routes = [older.workoutID!: series([3, 6, 7.5, 7.9, 7.5, 6, 3], from: 600),
                      latest.workoutID!: series([3, 3, 3, 5.2, 7.2, 3, 3, 3], from: 5 * 86_400 + 600)]
        let store = SprintStore(fileURL: directory.appending(path: "speeds.json"), read: { routes[$0] ?? [] })
        await store.update(sessions: [older, latest], now: now)
        #expect(store.entries[latest.workoutID!]?.maxSpeed == 7.2)
        #expect(store.entries[latest.workoutID!]?.version == SpeedCleaning.version)
        #expect(SpeedCleaning.version >= 2) // v1-Cache (Fenster-Minimum) wird neu gerechnet
        let best = try #require(store.best(sessions: [older, latest]))
        #expect(best.speed == 7.9)
        let report = try #require(store.latest)
        #expect(report.session == latest)
        #expect(report.main.maxSpeed == 7.2)
        #expect(invariantHolds(report.main, best: best.speed))
    }

    /// Viele zufällige Reihen (fester Seed, reproduzierbar): Lücken, Doppelte, ungültige Werte, Fahrten, Spitzen.
    @Test func invariantHoldsForRandomRoutes() {
        var rng = SplitMix64(seed: 7_10)
        for number in 0..<400 {
            let route = randomRoute(&rng)
            let analysis = SpeedAnalysis(samples: route)
            let clean = SpeedCleaning.clean(route)
            let diagnostics = SpeedCleaning.diagnose(route)
            let note = Comment(rawValue: "Reihe \(number)")
            #expect(analysis.maxSpeed == diagnostics.topSpeed, note)
            if let top = analysis.maxSpeed {
                #expect(top <= SpeedCleaning.maxSpeed, note)
                // Der Höchstwert ist ein bestätigter bereinigter Punkt (E62) – und kein solcher Punkt liegt darüber.
                let confirmed = clean.indices.filter { isConfirmed($0, clean) }.map { clean[$0].speed }
                #expect(confirmed.max() == top, note)
                #expect(top <= (diagnostics.highestCandidate ?? -1), note)
                #expect((diagnostics.highestCandidate ?? .infinity) <= (diagnostics.rawMax ?? -1), note)
            } else {
                #expect(!clean.indices.contains { isConfirmed($0, clean) }, note)
            }
            let other = Double.random(in: 0...10, using: &rng)
            let best = max(analysis.maxSpeed ?? 0, other)
            for threshold in [SprintThresholds.minimumSprint, SprintThresholds.sprint(best: best), 4] {
                let summary = SprintSummary(analysis: analysis, threshold: threshold)
                #expect(invariantHolds(summary, best: best), note)
                #expect(summary.sprints.allSatisfy { $0.peakSpeed >= threshold && $0.averageSpeed <= $0.peakSpeed + 1e-9 }, note)
                #expect(summary.sprints.allSatisfy { $0.duration >= 1 && $0.duration <= SpeedCleaning.maxHighSpeedDuration }, note)
            }
            // Mit Halbzeiten: Spiel und Aufwärmen nie über dem Höchstwert der ganzen Aufzeichnung (= Cache/Bestwert).
            let span = (route.map { $0.date.timeIntervalSince(t0) }.filter(\.isFinite).max() ?? 0) + 1
            let kickoff = span * 0.2, halftime = span * 0.5, secondHalf = span * 0.55, end = span * 0.9
            let events = [MatchTimeline.Event(date: t0, kind: .warmupStart, source: .watch),
                          .init(date: t0.addingTimeInterval(kickoff), kind: .matchStart, source: .watch),
                          .init(date: t0.addingTimeInterval(halftime), kind: .firstHalfEnd, source: .watch),
                          .init(date: t0.addingTimeInterval(secondHalf), kind: .secondHalfStart, source: .watch),
                          .init(date: t0.addingTimeInterval(end), kind: .matchEnd, source: .watch)]
            let report = SprintReport(session: session(duration: span, kind: .match, timeline: events), samples: route, best: best, sprintBase: best)
            #expect(invariantHolds(report.main, best: best), note)
            #expect((report.main.maxSpeed ?? 0) <= (analysis.maxSpeed ?? 0), note)
            #expect((report.warmup?.maxSpeed ?? 0) <= (analysis.maxSpeed ?? 0), note)
            // Diagnose zählt jeden verworfenen Punkt genau einmal; isolierte bleiben in `clean`, zählen aber nie.
            let dropped = diagnostics.rejected.filter { $0.key != .isolated }.values.reduce(0, +)
            #expect(diagnostics.rawCount == route.count, note)
            #expect(dropped + clean.count == route.count, note)
            #expect((diagnostics.rejected[.isolated] ?? 0) == clean.indices.filter { !hasNeighbour($0, clean) }.count, note)
        }
    }
}

/// Bestätigt (E62): Im selben lückenlosen Stück folgt danach ein langsamerer Punkt.
private func isConfirmed(_ index: Int, _ samples: [SpeedSample]) -> Bool {
    var next = index + 1
    while next < samples.count, SpeedCleaning.consecutive(samples[next - 1], samples[next]) {
        if samples[next].speed < samples[index].speed { return true }
        next += 1
    }
    return false
}

private func hasNeighbour(_ index: Int, _ samples: [SpeedSample]) -> Bool {
    (index > 0 && SpeedCleaning.consecutive(samples[index - 1], samples[index]))
        || (index + 1 < samples.count && SpeedCleaning.consecutive(samples[index], samples[index + 1]))
}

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

/// Zufallsweg mit Traben, Antritten, Sprüngen, Lücken, doppelten Zeitstempeln, ungültigen Punkten und gelegentlicher Fahrt.
private func randomRoute(_ rng: inout SplitMix64) -> [SpeedSample] {
    var time = 0.0, speed = 3.0
    var route: [SpeedSample] = []
    for _ in 0..<Int.random(in: 0...150, using: &rng) {
        time += [0, 0.5, 1, 1, 1, 1, 1, 1.5, 2.5, 3, 20].randomElement(using: &rng)!
        let roll = Double.random(in: 0..<1, using: &rng)
        switch roll {
        case ..<0.05: speed = Double.random(in: 0...14, using: &rng) // Sprung (Spitze oder Antritt)
        case ..<0.08: speed = 8 // Fahrt beginnt/bleibt
        default: speed = min(max(speed + Double.random(in: -2.5...2.5, using: &rng), 0), 12.5)
        }
        let value: Double = roll > 0.98 ? -1 : roll > 0.975 ? .nan : speed
        let horizontal = Double.random(in: 0..<1, using: &rng) < 0.05 ? 25 : Double.random(in: 1...15, using: &rng)
        let accuracy: Double? = Double.random(in: 0..<1, using: &rng) < 0.05 ? 3 : Double.random(in: 0..<1, using: &rng) < 0.1 ? nil : 0.5
        route.append(SpeedSample(date: t0.addingTimeInterval(time), speed: value, speedAccuracy: accuracy, horizontalAccuracy: horizontal))
    }
    return route.shuffled(using: &rng)
}

// MARK: - Spitzen und isolierte Punkte

struct SpeedSpikeRuleTests {
    /// Zwei Nachbarn: Sprung gegen beide → Spitze; nur gegen einen → echter Tempowechsel, bleibt.
    @Test func twoNeighbours() {
        #expect(SpeedCleaning.clean(series([4, 4, 10.5, 4, 4])).map(\.speed) == [4, 4, 4, 4])
        #expect(SpeedCleaning.clean(series([4, 4, 10.5, 10.5, 4, 4])).count == 6) // zwei hohe Punkte: je ein ruhiger Nachbar
        #expect(SpeedAnalysis(samples: series([4, 4, 10.5, 10.5, 4, 4])).maxSpeed == 10.5)
    }

    /// Ein Nachbar (Anfang, Ende, nach/vor einer Lücke): Sprung gegen ihn → Spitze.
    @Test func oneNeighbour() {
        #expect(SpeedCleaning.clean(series([4, 4, 10.5])).map(\.speed) == [4, 4])
        #expect(SpeedCleaning.clean(series([10.5, 4, 4])).map(\.speed) == [4, 4])
        #expect(SpeedAnalysis(samples: series([4, 3, 10.5])).maxSpeed == 4)
        // Erster Punkt nach einer Lücke (3,5 s): nur der rechte Nachbar zählt.
        let afterGap = [sample(0, 4), sample(1, 4), sample(4.5, 10.5), sample(5.5, 4), sample(6.5, 3)]
        #expect(SpeedCleaning.clean(afterGap).map(\.speed) == [4, 4, 4, 3])
        #expect(SpeedAnalysis(samples: afterGap).maxSpeed == 4)
        // Letzter Punkt vor einer Lücke.
        let beforeGap = [sample(0, 4), sample(1, 4), sample(2, 10.5), sample(5, 4), sample(6, 3)]
        #expect(SpeedAnalysis(samples: beforeGap).maxSpeed == 4)
        #expect(SpeedCleaning.diagnose(beforeGap).rejected[.spike] == 1)
    }

    /// Grenze und echte Zeit auch mit einem Nachbarn: Höchstpunkt genau 3 m/s² bleibt, 5 m/s über 2 s (2,5 m/s²) auch.
    @Test func oneNeighbourAtLimitOrSlow() {
        #expect(SpeedCleaning.clean(series([4, 4, 7])).count == 3)
        #expect(SpeedCleaning.clean(series([4, 4, 7.1])).count == 2)
        // Version 5 (E62): am Ende ohne gemessenes Abbremsen nie Höchstwert – auch wenn der Punkt bleibt.
        #expect(SpeedAnalysis(samples: series([4, 4, 7])).maxSpeed == nil)
        #expect(SpeedAnalysis(samples: series([7, 4, 4])).maxSpeed == 7)
        let slow = [sample(0, 4), sample(2, 9)]
        #expect(SpeedCleaning.clean(slow) == slow)
        #expect(SpeedAnalysis(samples: slow).maxSpeed == nil)
        #expect(SpeedAnalysis(samples: [sample(0, 9), sample(2, 4)]).maxSpeed == 9)
    }

    /// Version 3: Höchstpunkt über allen Nachbarn schon ab 3 m/s² eine Spitze (Feldtest-Ausreißer 6,0 → 10,5 → 6,2);
    /// ein Punkt, der nicht über allen Nachbarn liegt, erst ab 6 m/s².
    @Test func peakRuleIsStricter() {
        #expect(SpeedAnalysis(samples: series([6, 6, 10.5, 6.2, 6])).maxSpeed == 6.2)
        #expect(SpeedCleaning.diagnose(series([6, 6, 10.5, 6.2, 6])).highestRejected == SpeedDiagnostics.Rejection(speed: 10.5, reason: .spike))
        #expect(SpeedAnalysis(samples: series([6, 6, 9, 6.2, 6])).maxSpeed == 9) // 3 und 2,8 m/s²: bleibt
        #expect(SpeedAnalysis(samples: series([5, 5, 9, 9.5, 9, 5])).maxSpeed == 9.5) // Anlauf 4 m/s², Spitze nur 0,5
    }

    /// Zwei Punkte mit einem Sprung dazwischen: jeder springt gegen seinen einzigen Nachbarn – kein Höchstwert daraus.
    @Test func twoPointsWithJump() {
        #expect(SpeedAnalysis(samples: series([4, 10.5])).maxSpeed == nil)
    }

    /// Isoliert (kein Nachbar innerhalb 2,5 s): nie Höchstwert, nie Teil eines Sprints – bleibt aber in `clean` (nur Diagnose).
    @Test func isolatedPointNeverCounts() {
        let samples = [sample(0, 3), sample(1, 3), sample(4, 9), sample(7, 3), sample(8, 2)]
        let analysis = SpeedAnalysis(samples: samples)
        #expect(analysis.maxSpeed == 3)
        #expect(analysis.efforts(above: 0).allSatisfy { $0.peakSpeed < 9 })
        #expect(SpeedCleaning.clean(samples).count == 5)
        #expect(SpeedAnalysis(samples: [sample(0, 9)]).maxSpeed == nil)
        // Genau 2,5 s Abstand ist noch ein Nachbar.
        #expect(SpeedAnalysis(samples: [sample(0, 9), sample(2.5, 3)]).maxSpeed == 9)
    }

    /// Der Nachbar muss im selben Abschnitt liegen: kein Höchstwert über die Halbzeit hinweg.
    @Test func neighbourMustBeInSameSegment() {
        let samples = [sample(0, 9), sample(1, 8), sample(5, 3), sample(6, 2)]
        let intervals = [DateInterval(start: t0, end: t0.addingTimeInterval(1)), DateInterval(start: t0.addingTimeInterval(1), end: t0.addingTimeInterval(10))]
        #expect(SpeedAnalysis(samples: samples).maxSpeed == 9)
        #expect(SpeedAnalysis(samples: samples, intervals: intervals).maxSpeed == 3)
    }

    /// Höchstwert und Sprintspitze sind Punkte, kein Fenster-Minimum.
    @Test func peakIsHighestPointNotWindowMinimum() throws {
        let analysis = SpeedAnalysis(samples: series([3, 6, 7.5, 9.2, 7.5, 6, 3]))
        #expect(analysis.maxSpeed == 9.2)
        let effort = try #require(analysis.efforts(above: 7).first)
        #expect(effort.peakSpeed == 9.2)
        #expect(effort.averageSpeed < effort.peakSpeed)
    }
}

// MARK: - Obergrenze, Genauigkeit, Fahrzeug

struct SpeedFilterTests {
    /// Genau 11 m/s bleibt, darüber fällt weg – als Obergrenze, nicht als Spitze.
    @Test func cap() {
        #expect(SpeedAnalysis(samples: series([8, 8, 11, 8])).maxSpeed == 11)
        let over = series([4, 4, 11.5, 4, 3])
        #expect(SpeedAnalysis(samples: over).maxSpeed == 4)
        let diagnostics = SpeedCleaning.diagnose(over)
        #expect(diagnostics.rejected == [.aboveCap: 1])
        #expect(diagnostics.highestRejected == SpeedDiagnostics.Rejection(speed: 11.5, reason: .aboveCap))
        #expect(diagnostics.highestCandidate == 11.5)
        #expect(diagnostics.topSpeed == 4)
    }

    /// Grenzen der Genauigkeit und der Grund je Punkt (ohne Geschwindigkeit hat Vorrang).
    @Test func accuracyReasons() {
        let good = [sample(0, 3, horizontalAccuracy: 20), sample(1, 3, horizontalAccuracy: 0), sample(2, 3, speedAccuracy: 2),
                    sample(3, 3, speedAccuracy: nil), sample(4, 3, speedAccuracy: -1), sample(5, 0)]
        #expect(SpeedCleaning.clean(good) == good)
        #expect(SpeedCleaning.diagnose(good).rejected.isEmpty)
        let bad = [sample(10, 7, horizontalAccuracy: 20.01), sample(11, 7, horizontalAccuracy: -1), sample(12, 7, horizontalAccuracy: .nan),
                   sample(13, 7, speedAccuracy: 2.01), sample(14, -1), sample(15, .nan), sample(16, .infinity),
                   sample(17, -1, speedAccuracy: 5, horizontalAccuracy: 50)]
        let diagnostics = SpeedCleaning.diagnose(good + bad)
        #expect(diagnostics.rejected == [.horizontalAccuracy: 3, .speedAccuracy: 1, .noSpeed: 4])
        #expect(SpeedCleaning.clean(good + bad) == good)
    }

    /// Fahrzeugregel weiterhin: > 10 s ab 7 m/s samt Anfahren/Bremsen ab 5 m/s fällt weg – auch Werte über 11 m/s zählen
    /// dort als Fahrzeug (nicht als Obergrenze), sonst blieben Stücke als „Sprint“.
    @Test func vehicleRuleUnchanged() {
        let ride = series([3, 3, 5] + Array(repeating: 8, count: 12) + [5, 3, 2])
        let diagnostics = SpeedCleaning.diagnose(ride)
        #expect(diagnostics.rejected == [.vehicle: 14])
        #expect(diagnostics.highestRejected == SpeedDiagnostics.Rejection(speed: 8, reason: .vehicle))
        #expect(diagnostics.highestCandidate == 8)
        #expect(diagnostics.topSpeed == 3)
        #expect(SpeedCleaning.diagnose(series([3, 3] + Array(repeating: 12, count: 12) + [3, 3])).rejected == [.vehicle: 12])
        // 10 s bleiben (Sprint), 11 s nicht.
        #expect(SpeedAnalysis(samples: series(Array(repeating: 8, count: 11) + [6.5])).maxSpeed == 8)
        #expect(SpeedAnalysis(samples: series(Array(repeating: 8, count: 12) + [6.5])).maxSpeed == nil)
    }
}

// MARK: - Diagnose

struct SpeedDiagnosticsTests {
    /// Jeder Grund genau gezählt; höchster Rohwert, höchster Kandidat, Top-Speed, höchster verworfener Punkt mit Grund.
    @Test func countsEveryReason() {
        var route = series([3, 3, 3, 3, 5, 7, 5, 3, 3, 3, 3, 10, 3]) // 0…12 s: 7 bei 5 s (gültig), 10 bei 11 s (Spitze)
        route += [sample(13, 11.5), sample(14, 3), sample(20, 6)] // Obergrenze; 6 bei 20 s isoliert
        route += [sample(0.5, -1), sample(1.5, .nan)] // ohne Geschwindigkeit
        route += [sample(2.5, 9, horizontalAccuracy: 25), sample(3.5, 8, speedAccuracy: 2.5), sample(4, 9.5)] // Genauigkeit, Duplikat
        route += series(Array(repeating: 8, count: 12), from: 30) // Fahrt
        let diagnostics = SpeedCleaning.diagnose(route)
        #expect(diagnostics.rawCount == 33)
        #expect(diagnostics.rawMax == 11.5)
        #expect(diagnostics.rejected == [.noSpeed: 2, .horizontalAccuracy: 1, .speedAccuracy: 1, .duplicate: 1, .vehicle: 12,
                                         .aboveCap: 1, .spike: 1, .isolated: 1])
        #expect(diagnostics.highestRejected == SpeedDiagnostics.Rejection(speed: 11.5, reason: .aboveCap))
        #expect(diagnostics.highestCandidate == 11.5)
        #expect(diagnostics.topSpeed == 7)
        #expect(diagnostics.topSpeed == SpeedAnalysis(samples: route).maxSpeed)
        #expect(SpeedCleaning.clean(route).count == 14) // isolierte bleiben in `clean`
    }

    /// Der höchste verworfene Punkt trägt seinen eigenen Grund.
    @Test func highestRejectedHasItsReason() {
        func highest(_ samples: [SpeedSample]) -> SpeedDiagnostics.Rejection? { SpeedCleaning.diagnose(samples).highestRejected }
        #expect(highest(series([4, 4, 10.5, 4, 4])) == SpeedDiagnostics.Rejection(speed: 10.5, reason: .spike))
        #expect(highest([sample(0, 3), sample(1, 3), sample(5, 9)]) == SpeedDiagnostics.Rejection(speed: 9, reason: .isolated))
        #expect(highest(series([3, 3]) + [sample(2, 9.8, horizontalAccuracy: 30)]) == SpeedDiagnostics.Rejection(speed: 9.8, reason: .horizontalAccuracy))
        #expect(highest(series([3, 3]) + [sample(2, 9.8, speedAccuracy: 4)]) == SpeedDiagnostics.Rejection(speed: 9.8, reason: .speedAccuracy))
        #expect(highest(series([3, 3, 3]) + [sample(1, 9.8)]) == SpeedDiagnostics.Rejection(speed: 9.8, reason: .duplicate))
        // Ungültige Geschwindigkeiten (negativ, NaN, ∞) sind nie „höchster Wert“ – auch nicht roh.
        let invalid = SpeedCleaning.diagnose(series([3, 3, 3]) + [sample(5, .infinity), sample(6, -1)])
        #expect(invalid.highestRejected == nil)
        #expect(invalid.rawMax == 3)
        #expect(invalid.rejected == [.noSpeed: 2])
    }

    /// Kandidat = nach Genauigkeit und Duplikaten, vor Fahrzeug/Obergrenze/Spitze; Duplikat zählt nicht als Kandidat.
    @Test func highestCandidateStage() {
        let diagnostics = SpeedCleaning.diagnose(series([3, 3, 2]) + [sample(1, 9.9), sample(3, 9.5, horizontalAccuracy: 40)])
        #expect(diagnostics.highestCandidate == 3)
        #expect(diagnostics.rawMax == 9.9)
        #expect(diagnostics.topSpeed == 3)
    }

    /// Leere Route und Route ohne Geschwindigkeit: alles leer, nichts geschätzt.
    @Test func emptyAndWithoutSpeed() {
        let empty = SpeedCleaning.diagnose([])
        #expect(empty.rawCount == 0 && empty.rawMax == nil && empty.rejected.isEmpty)
        #expect(empty.highestRejected == nil && empty.highestCandidate == nil && empty.topSpeed == nil)
        let noSpeed = SpeedCleaning.diagnose((0..<10).map { sample(Double($0), -1) })
        #expect(noSpeed.rawCount == 10 && noSpeed.rawMax == nil && noSpeed.rejected == [.noSpeed: 10])
        #expect(noSpeed.highestCandidate == nil && noSpeed.topSpeed == nil)
    }

    /// Die drei höchsten Rohpunkte mit rohen Nachbarn und Grund (nil = zählt) – ungültige Werte nie darunter.
    @Test func topRawPoints() throws {
        let top = SpeedCleaning.diagnose(series([3, 3, 3, 5.2, 7.2, 3, 3, 4, 10.5, 4])).topRaw
        #expect(top.map(\.sample.speed) == [10.5, 7.2, 5.2])
        #expect(top.map(\.reason) == [SpeedCleaning.Reason.spike, nil, nil])
        #expect(top.first?.previous?.speed == 4 && top.first?.next?.speed == 4)
        #expect(top[1].previous?.speed == 5.2 && top[1].next?.speed == 3)
        let edge = try #require(SpeedCleaning.diagnose([sample(0, 9), sample(1, .nan), sample(2, -1)]).topRaw.first)
        #expect(SpeedCleaning.diagnose([sample(0, 9), sample(1, .nan), sample(2, -1)]).topRaw.count == 1)
        #expect(edge.sample.speed == 9 && edge.previous == nil && edge.next?.speed.isNaN == true)
        #expect(edge.reason == .isolated)
        #expect(SpeedCleaning.diagnose([]).topRaw.isEmpty)
    }

    /// Eingabereihenfolge egal (Route wird nach Zeit sortiert).
    @Test func orderDoesNotMatter() {
        let route = series([3, 3, 3, 5.2, 7.2, 3, 3, 10.5, 3, 3]) + [sample(20, 8)]
        #expect(SpeedCleaning.diagnose(route) == SpeedCleaning.diagnose(Array(route.reversed())))
    }
}
