import Foundation
import Testing
@testable import PlayerPulse

// Phase 9.5 (E41): Sensor-Prototyp – Aggregation der Device-Motion-Werte zu Sekunden, Integrität (Lücken, Duplikate,
// ungültige Werte), Aufzeichnungsdatei und Validierungshilfen. Zeiten mit exakt darstellbaren Werten (Start ganzzahlig,
// Raten 1/4 Hz bzw. i/rate ab ganzzahligem Start), damit Bin-Grenzen nicht vom Rundungsfehler abhängen.

private let t0 = Date(timeIntervalSinceReferenceDate: 815_000_000)

private func sample(_ time: TimeInterval, a: SIMD3<Double> = [1, 0, 0], w: SIMD3<Double> = .zero) -> MotionSample {
    MotionSample(time: time, acceleration: a, rotation: w)
}

private func summarize(rate: Double, start: TimeInterval = 0, _ samples: [MotionSample]) -> MotionSummary {
    var aggregator = MotionAggregator(rate: rate, start: start)
    samples.forEach { aggregator.add($0) }
    return aggregator.finish()
}

/// Lückenlos `rate` Werte je Sekunde über `seconds` Sekunden, |a| = 1 g.
private func steady(rate: Double, seconds: Int, start: TimeInterval) -> [MotionSample] {
    (0..<Int(rate) * seconds).map { sample(start + Double($0) / rate) }
}

private func approx(_ a: Double?, _ b: Double, _ tolerance: Double = 1e-9) -> Bool {
    a.map { abs($0 - b) <= tolerance } ?? false
}

private func second(_ second: Int, mean: Double) -> MotionSecond {
    MotionSecond(second: second, samples: 50, meanAcceleration: mean, peakAcceleration: mean, peakRotation: 0, accelerationLoad: mean)
}

private func makeRecording(seconds: [MotionSecond]?, speeds: [(Int, Double)] = []) -> MotionRecording {
    var recording = MotionRecording(id: UUID(), mode: .motion, start: t0)
    recording.motion = seconds.map {
        MotionSummary(requestedRate: 50, effectiveRate: 50, samples: 50 * $0.count, duration: Double($0.count), gaps: 0,
                      longestGap: 0, outOfOrder: 0, invalid: 0, seconds: $0)
    }
    recording.speeds = speeds.map { .init(second: $0.0, value: $0.1) }
    return recording
}

private func values(_ pairs: [(Double, Double)]) -> [[Double]] { pairs.map { [$0.0, $0.1] } }

// MARK: - Sampling

@Suite struct MotionSamplingTests {
    @Test(arguments: [25.0, 50.0, 100.0]) func steadyRateFillsEverySecond(rate: Double) {
        let summary = summarize(rate: rate, start: 1000, steady(rate: rate, seconds: 4, start: 1000))
        #expect(summary.seconds.map(\.second) == [0, 1, 2, 3])
        #expect(summary.seconds.map(\.samples) == Array(repeating: Int(rate), count: 4))
        #expect(summary.samples == Int(rate) * 4)
        #expect(approx(summary.effectiveRate, rate, 1e-6))
        #expect(approx(summary.duration, 4 - 1 / rate, 1e-9))
        #expect(summary.requestedRate == rate)
        #expect(summary.gaps == 0 && summary.longestGap == 0 && summary.outOfOrder == 0 && summary.invalid == 0)
        // |a| = 1 g lückenlos → 1 g·s je Sekunde, unabhängig von der Rate.
        #expect(summary.seconds.allSatisfy { approx($0.accelerationLoad, 1, 1e-9) })
        #expect(summary.seconds.allSatisfy { $0.meanAcceleration == 1 && $0.peakAcceleration == 1 })
    }

    @Test func effectiveRateShowsDroppedSamples() {
        // Jeder zweite Wert fehlt (keine Lücke im Sinn von > 5 Intervallen) → 25 statt 50 Hz.
        let summary = summarize(rate: 50, start: 1000, steady(rate: 50, seconds: 4, start: 1000).enumerated().filter { $0.offset.isMultiple(of: 2) }.map(\.element))
        #expect(approx(summary.effectiveRate, 25, 1e-6))
        #expect(summary.gaps == 0)
        #expect(summary.seconds.map(\.samples) == [25, 25, 25, 25])
    }
}

// MARK: - Zeitstempel

@Suite struct MotionTimestampTests {
    @Test func valueOnFullSecondStartsNextBin() {
        let summary = summarize(rate: 4, start: 100, [sample(100.75), sample(101.0), sample(101.75), sample(102.0)])
        #expect(summary.seconds.map(\.second) == [0, 1, 2])
        #expect(summary.seconds.map(\.samples) == [1, 2, 1])
    }

    @Test func secondsCountFromStartNotFromFirstSample() {
        let summary = summarize(rate: 4, start: 1000.5, [sample(1000.5), sample(1001.4), sample(1001.5), sample(1003.9)])
        #expect(summary.seconds.map(\.second) == [0, 1, 3])
        #expect(summary.seconds.map(\.samples) == [2, 1, 1])
    }

    @Test func firstSampleLateStillCountsFromStart() {
        let summary = summarize(rate: 4, start: 100, [sample(102.5), sample(102.75)])
        #expect(summary.seconds.map(\.second) == [2])
        #expect(summary.duration == 0.25)
    }

    @Test func samplesBeforeStartAreInvalidAndIgnored() {
        let summary = summarize(rate: 4, start: 100, [sample(99.5), sample(99.99, a: [9, 0, 0]), sample(100), sample(100.25)])
        #expect(summary.invalid == 2)
        #expect(summary.samples == 2)
        #expect(summary.seconds.map(\.samples) == [2])
        #expect(summary.seconds[0].peakAcceleration == 1)
        #expect(summary.outOfOrder == 0)
    }

    @Test func duplicatesAndBackwardTimesAreDroppedAndCounted() {
        let summary = summarize(rate: 4, [sample(0), sample(0.25), sample(0.25, a: [9, 0, 0]), sample(0.1, a: [9, 0, 0]), sample(0.5)])
        #expect(summary.outOfOrder == 2)
        #expect(summary.samples == 3)
        #expect(summary.seconds.map(\.samples) == [3])
        #expect(summary.seconds[0].peakAcceleration == 1)
        // dt nach den verworfenen Werten = Abstand zum letzten gültigen (0.25), nicht zum verworfenen.
        #expect(summary.seconds[0].accelerationLoad == 0.75)
        #expect(summary.invalid == 0)
    }

    @Test func backwardValueDoesNotReopenClosedSecond() {
        let summary = summarize(rate: 4, [sample(0), sample(1.0), sample(0.5)])
        #expect(summary.seconds.map(\.second) == [0, 1])
        #expect(summary.seconds.map(\.samples) == [1, 1])
        #expect(summary.outOfOrder == 1)
    }
}

// MARK: - Datenlücken

@Suite struct MotionGapTests {
    @Test func gapBoundaryIsStrictlyMoreThanFiveIntervals() {
        // 1 Hz: Intervall 1 s → genau 5 s ist keine Lücke, 5.5 s schon.
        #expect(summarize(rate: 1, [sample(0), sample(5)]).gaps == 0)
        let summary = summarize(rate: 1, [sample(0), sample(5.5)])
        #expect(summary.gaps == 1)
        #expect(summary.longestGap == 5.5)
    }

    @Test func jitterIsNoGap() {
        // 50 Hz: 1.5 und 4 Intervalle Abstand.
        let summary = summarize(rate: 50, start: 1000, [sample(1000), sample(1000.03), sample(1000.11), sample(1000.13)])
        #expect(summary.gaps == 0)
        #expect(summary.longestGap == 0)
    }

    @Test func gapsAreCountedAndLongestIsKept() {
        let summary = summarize(rate: 50, start: 1000, [sample(1000), sample(1000.12), sample(1000.14), sample(1002.14), sample(1002.16), sample(1002.5)])
        #expect(summary.gaps == 3)
        #expect(approx(summary.longestGap, 2, 1e-9))
    }

    @Test func missingSecondsAreNotFilled() {
        let summary = summarize(rate: 1, [sample(0), sample(1), sample(10)])
        #expect(summary.seconds.map(\.second) == [0, 1, 10])
        #expect(summary.gaps == 1)
        #expect(summary.longestGap == 9)
        #expect(summary.samples == 3)
    }

    @Test func loadDoesNotInflateAcrossGap() {
        let summary = summarize(rate: 4, [sample(0, a: [2, 0, 0]), sample(10, a: [2, 0, 0])])
        // Nach der Lücke dt = 1/rate (0.25), nicht 10 s.
        #expect(summary.seconds.map(\.accelerationLoad) == [0.5, 0.5])
        // Die effektive Rate enthält die Lücke bewusst (Datenqualität): 1 Intervall über 10 s.
        #expect(approx(summary.effectiveRate, 0.1))
    }

    @Test func jitterUsesRealSpacingForLoad() {
        let summary = summarize(rate: 4, [sample(0), sample(0.25), sample(0.625)])
        #expect(summary.seconds[0].accelerationLoad == 0.25 + 0.25 + 0.375)
    }
}

// MARK: - Start/Stop

@Suite struct MotionStartStopTests {
    @Test func finishClosesStartedSecond() {
        let summary = summarize(rate: 4, [sample(0), sample(0.25)])
        #expect(summary.seconds.count == 1)
        #expect(summary.seconds[0].samples == 2)
    }

    @Test func emptyRecording() {
        let summary = summarize(rate: 50, start: 1000, [])
        #expect(summary.samples == 0)
        #expect(summary.seconds.isEmpty)
        #expect(summary.effectiveRate == nil)
        #expect(summary.duration == 0)
        #expect(summary.requestedRate == 50)
    }

    @Test func onlyInvalidValuesStayEmpty() {
        let summary = summarize(rate: 50, start: 1000, [sample(999), sample(.nan), sample(1000, a: [.infinity, 0, 0])])
        #expect(summary.samples == 0 && summary.seconds.isEmpty && summary.effectiveRate == nil)
        #expect(summary.invalid == 3)
    }

    @Test func singleValueHasNoRate() {
        let summary = summarize(rate: 4, [sample(0.5, a: [2, 0, 0])])
        #expect(summary.samples == 1)
        #expect(summary.effectiveRate == nil)
        #expect(summary.duration == 0)
        #expect(summary.seconds.map(\.accelerationLoad) == [0.5])
    }

    @Test func finishTwiceDuplicatesNothing() {
        var aggregator = MotionAggregator(rate: 4, start: 0)
        [sample(0), sample(0.25), sample(1), sample(1.25)].forEach { aggregator.add($0) }
        let first = aggregator.finish()
        let second = aggregator.finish()
        #expect(first == second)
        #expect(second.seconds.count == 2)
    }
}

// MARK: - Datenintegrität

@Suite struct MotionIntegrityTests {
    static let broken: [MotionSample] = [
        sample(.nan), sample(.infinity), sample(-.infinity),
        sample(0.1, a: [.nan, 0, 0]), sample(0.1, a: [0, .infinity, 0]), sample(0.1, a: [0, 0, -.infinity]),
        sample(0.1, w: [.nan, 0, 0]), sample(0.1, w: [0, .infinity, 0]), sample(0.1, w: [0, 0, -.infinity]),
    ]

    @Test(arguments: broken) func nonFiniteValueIsInvalidAndLeavesBinsUntouched(bad: MotionSample) {
        let summary = summarize(rate: 4, [sample(0), bad, sample(0.25)])
        #expect(summary.invalid == 1)
        #expect(summary.outOfOrder == 0)
        #expect(summary.samples == 2)
        #expect(summary == summarize(rate: 4, [sample(0), sample(0.25)]).with(invalid: 1))
    }

    @Test func knownVectorsGiveExactStatistics() {
        let summary = summarize(rate: 4, [
            sample(0, a: [3, 4, 0], w: [1, 0, 0]),       // |a| 5
            sample(0.25, a: [0, 0, 2], w: [0, 3, 4]),    // |a| 2, |ω| 5
            sample(0.5, a: [1, 2, 2], w: [0, 0, 1]),     // |a| 3
            sample(0.75, a: [0, 0, 0], w: [0, 2, 0]),    // |a| 0
            sample(1.0, a: [0, -1, 0], w: [0, 0, -2]),   // nächste Sekunde
        ])
        #expect(summary.seconds == [
            MotionSecond(second: 0, samples: 4, meanAcceleration: 2.5, peakAcceleration: 5, peakRotation: 5, accelerationLoad: 2.5),
            MotionSecond(second: 1, samples: 1, meanAcceleration: 1, peakAcceleration: 1, peakRotation: 2, accelerationLoad: 0.25),
        ])
    }

    @Test func summaryRoundTripsThroughJSON() throws {
        let full = summarize(rate: 50, start: 1000, steady(rate: 50, seconds: 2, start: 1000) + [sample(1005), sample(999), sample(1004)])
        let empty = summarize(rate: 50, [])
        for summary in [full, empty] {
            #expect(try JSONDecoder().decode(MotionSummary.self, from: JSONEncoder().encode(summary)) == summary)
        }
        #expect(full.gaps == 1 && full.invalid == 1 && full.outOfOrder == 1)
    }

    @Test func recordingRoundTripsThroughJSON() throws {
        var recording = makeRecording(seconds: [second(0, mean: 0.3), second(2, mean: 0.7)], speeds: [(0, 2.5), (2, 3.1)])
        recording.end = t0.addingTimeInterval(5400.25)
        recording.workoutID = UUID()
        recording.batteryStart = 0.83
        recording.batteryEnd = 0.61
        recording.cpuSeconds = 312.4
        recording.availability = ["deviceMotion": true, "batchedAccelerometer800Hz": false]
        recording.heartRates = [.init(second: 0, value: 141), .init(second: 1, value: 143)]
        let decoded = try JSONDecoder().decode(MotionRecording.self, from: JSONEncoder().encode(recording))
        #expect(decoded == recording)

        let minimal = MotionRecording(id: UUID(), mode: .baseline, start: t0)
        #expect(try JSONDecoder().decode(MotionRecording.self, from: JSONEncoder().encode(minimal)) == minimal)
    }

    @Test func batteryPerHourNeedsTenMinutesAndBothValues() {
        func battery(_ start: Double?, _ end: Double?, after seconds: TimeInterval?) -> Double? {
            var recording = MotionRecording(id: UUID(), mode: .baseline, start: t0)
            recording.end = seconds.map { t0.addingTimeInterval($0) }
            recording.batteryStart = start
            recording.batteryEnd = end
            return recording.batteryPerHour
        }
        #expect(battery(0.8, 0.78, after: 599) == nil)
        #expect(approx(battery(0.8, 0.78, after: 600), 12))
        #expect(approx(battery(1.0, 0.9, after: 3600), 10))
        #expect(battery(nil, 0.9, after: 3600) == nil)
        #expect(battery(1.0, nil, after: 3600) == nil)
        #expect(battery(1.0, 0.9, after: nil) == nil)
        #expect(battery(1.0, 0.9, after: -3600) == nil)
        #expect(approx(battery(0.5, 0.6, after: 3600), -10)) // geladen → negativ, nicht verschluckt
    }
}

private extension MotionSummary {
    func with(invalid: Int) -> MotionSummary {
        MotionSummary(requestedRate: requestedRate, effectiveRate: effectiveRate, samples: samples, duration: duration, gaps: gaps,
                      longestGap: longestGap, outOfOrder: outOfOrder, invalid: invalid, seconds: seconds)
    }
}

// MARK: - Vergleich mit GPS

@Suite struct MotionComparisonTests {
    private static let xs = (1...10).map(Double.init)

    @Test func perfectPositiveAndNegative() {
        #expect(approx(MotionComparison.correlation(Self.xs.map { ($0, 2 * $0 + 1) }), 1))
        #expect(approx(MotionComparison.correlation(Self.xs.map { ($0, -3 * $0 + 50) }), -1))
    }

    @Test func needsTenPairs() {
        #expect(MotionComparison.correlation(Self.xs.dropLast().map { ($0, $0) }) == nil)
        #expect(MotionComparison.correlation(Self.xs.map { ($0, $0) }) != nil)
        #expect(MotionComparison.correlation([]) == nil)
    }

    @Test func withoutSpreadIsNil() {
        #expect(MotionComparison.correlation(Self.xs.map { (2, $0) }) == nil)
        #expect(MotionComparison.correlation(Self.xs.map { ($0, 0) }) == nil)
    }

    /// Prove-it: „ohne Streuung → nil“ prüft `sxx > 0` exakt. Bei nicht exakt darstellbaren Konstanten (0.1, 1.2) ist der
    /// berechnete Mittelwert um 1 ulp daneben, sxx/syy ≈ 1e-33 > 0 – statt nil kommt Rundungsrauschen bzw. r = ±1.
    @Test(arguments: [(0.1, 0.3), (0.7, 1.2)]) func constantDecimalSeriesHaveNoCorrelation(x: Double, y: Double) {
        #expect(MotionComparison.correlation(Array(repeating: (x, y), count: 10)) == nil)
        #expect(MotionComparison.correlation(Self.xs.map { ($0, y) }) == nil)
    }

    @Test func pairsOnlyForSecondsWithBothValues() {
        let recording = makeRecording(
            seconds: [second(0, mean: 0.1), second(1, mean: 0.2), second(2, mean: 0.3), second(4, mean: 0.5)],
            speeds: [(1, 1.0), (2, 1.5), (2, 2.0), (3, 3.0), (4, 2.5), (7, 9)]
        )
        // Doppelte GPS-Sekunde: der letzte Wert zählt.
        #expect(values(MotionComparison.pairs(recording, speedChange: false)) == [[0.2, 1.0], [0.3, 2.0], [0.5, 2.5]])
        // |Δv| braucht die Vorsekunde (1 hat keine 0); Betrag auch bei Abnahme.
        #expect(values(MotionComparison.pairs(recording, speedChange: true)) == [[0.3, 1.0], [0.5, 0.5]])
    }

    @Test func pairsWithoutMotionAreEmpty() {
        let recording = makeRecording(seconds: nil, speeds: [(0, 1), (1, 2)])
        #expect(MotionComparison.pairs(recording, speedChange: false).isEmpty)
        #expect(MotionComparison.pairs(recording, speedChange: true).isEmpty)
        #expect(MotionComparison.minutePairs(recording).isEmpty)
    }

    @Test func minuteCountsFromThirtySharedSeconds() {
        // Minute 0: 29 gemeinsame Sekunden (+ Motion ohne GPS, GPS ohne Motion) → fällt weg. Minute 1: genau 30 → zählt.
        let seconds = (0..<59).map { second($0, mean: 1) } + (60..<90).map { second($0, mean: 2) }
        let speeds = (0..<29).map { ($0, 1.0) } + [(59, 1.0)] + (60..<90).map { ($0, 4.0) }
        #expect(values(MotionComparison.minutePairs(makeRecording(seconds: seconds, speeds: speeds))) == [[2, 4]])
        #expect(MotionComparison.minimumSecondsPerMinute == 30)
    }

    @Test func minuteMeansUseOnlySharedSeconds() {
        // 60 Motion-Sekunden, GPS nur in den ersten 30: Werte 1/3 bzw. 2/4 abwechselnd; die übrigen (100) zählen nicht.
        let seconds = (120..<180).map { second($0, mean: $0 < 150 ? ($0.isMultiple(of: 2) ? 1 : 3) : 100) }
        let speeds = (120..<150).map { ($0, $0.isMultiple(of: 2) ? 2.0 : 4.0) }
        #expect(values(MotionComparison.minutePairs(makeRecording(seconds: seconds, speeds: speeds))) == [[2, 3]])
    }

    @Test func minutesAreSortedAscending() {
        let minutes = [0, 2, 3, 5, 7, 11, 13]
        let seconds = minutes.flatMap { minute in (0..<30).map { second(minute * 60 + $0, mean: Double(minute)) } }
        let speeds = minutes.flatMap { minute in (0..<30).map { (minute * 60 + $0, Double(minute) * 10) } }
        #expect(values(MotionComparison.minutePairs(makeRecording(seconds: seconds, speeds: speeds))) == minutes.map { [Double($0), Double($0) * 10] })
    }
}

// MARK: - Dateien

@Suite struct MotionPrototypeFilesTests {
    private static func temporaryFolder() -> URL {
        FileManager.default.temporaryDirectory.appending(path: "MotionPrototypeTests-\(UUID().uuidString)")
    }

    private static func write(_ data: Data, to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url)
    }

    @Test func receiveMovesFileIntoNewFolder() throws {
        let root = Self.temporaryFolder()
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appending(path: "inbox/motion-a.json"), folder = root.appending(path: "store")
        try Self.write(Data("neu".utf8), to: source)

        MotionPrototypeFiles.receive(source, into: folder)

        #expect(!FileManager.default.fileExists(atPath: source.path()))
        #expect(try Data(contentsOf: folder.appending(path: "motion-a.json")) == Data("neu".utf8))
    }

    @Test func receiveOverwritesSameName() throws {
        let root = Self.temporaryFolder()
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appending(path: "inbox/motion-a.json"), folder = root.appending(path: "store")
        try Self.write(Data("alt".utf8), to: folder.appending(path: "motion-a.json"))
        try Self.write(Data("neu".utf8), to: source)

        MotionPrototypeFiles.receive(source, into: folder)

        #expect(try Data(contentsOf: folder.appending(path: "motion-a.json")) == Data("neu".utf8))
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path()).count == 1)
    }

    @Test func receiveMissingFileKeepsExisting() throws {
        let root = Self.temporaryFolder()
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = root.appending(path: "store")
        try Self.write(Data("alt".utf8), to: folder.appending(path: "motion-b.json"))

        MotionPrototypeFiles.receive(root.appending(path: "inbox/motion-a.json"), into: folder)

        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path()) == ["motion-b.json"])
    }

    @Test func allSkipsBrokenFilesAndSortsNewestFirst() throws {
        let folder = Self.temporaryFolder(), legacy = Self.temporaryFolder()
        defer { [folder, legacy].forEach { try? FileManager.default.removeItem(at: $0) } }
        let recordings = [0.0, 3600, -3600].map { MotionRecording(id: UUID(), mode: .motion, start: t0.addingTimeInterval($0)) }
        for recording in recordings {
            try Self.write(JSONEncoder().encode(recording), to: folder.appending(path: "motion-\(recording.id.uuidString).json"))
        }
        try Self.write(Data("{".utf8), to: folder.appending(path: "broken.json"))
        try Self.write(Data(), to: folder.appending(path: "empty.json"))
        try Self.write(Data(#"{"a":1}"#.utf8), to: folder.appending(path: "other.json"))
        try FileManager.default.createDirectory(at: folder.appending(path: "sub"), withIntermediateDirectories: true)

        // Eigener (leerer) Legacy-Ordner: sonst würde der echte Caches-Ordner des Test-Hosts hierher migriert.
        let all = MotionPrototypeFiles.all(in: folder, legacy: legacy)

        #expect(all.map(\.recording) == [recordings[1], recordings[0], recordings[2]])
        #expect(all.map(\.url.lastPathComponent) == [1, 0, 2].map { "motion-\(recordings[$0].id.uuidString).json" })
    }

    @Test func allOnMissingFolderIsEmpty() {
        #expect(MotionPrototypeFiles.all(in: Self.temporaryFolder(), legacy: Self.temporaryFolder()).isEmpty)
    }
}
