import Foundation
import Testing
@testable import PlayerPulse

// Sensor-Validierung (E41): Kennzahlen je Messung, Vergleich A/B – synthetische Werte, keine echten Messdaten im Repo.

private let start = Date(timeIntervalSinceReferenceDate: 812_565_755)

private func second(_ index: Int, mean: Double, peak: Double? = nil, samples: Int = 50) -> MotionSecond {
    MotionSecond(second: index, samples: samples, meanAcceleration: mean, peakAcceleration: peak ?? mean * 2,
                 peakRotation: 1, accelerationLoad: mean)
}

private func recording(_ seconds: [MotionSecond], speeds: [Int: Double] = [:], heartRates: [Int: Double] = [:],
                       pauses: [MotionRecording.Pause]? = nil, minutes: Double? = nil,
                       battery: (Double, Double)? = nil) -> MotionRecording {
    let duration = minutes.map { $0 * 60 } ?? Double(seconds.count)
    var recording = MotionRecording(id: UUID(), mode: .motion, start: start, end: start.addingTimeInterval(duration))
    recording.motion = MotionSummary(requestedRate: 50, effectiveRate: 49.8, samples: seconds.reduce(0) { $0 + $1.samples },
                                     duration: duration, gaps: 1, longestGap: 0.3, outOfOrder: 2, invalid: 3, seconds: seconds)
    recording.speeds = speeds.sorted { $0.key < $1.key }.map { .init(second: $0.key, value: $0.value) }
    recording.heartRates = heartRates.sorted { $0.key < $1.key }.map { .init(second: $0.key, value: $0.value) }
    recording.pauses = pauses
    recording.batteryStart = battery?.0
    recording.batteryEnd = battery?.1
    recording.cpuSeconds = 120
    return recording
}

struct SensorValidationMetricsTests {
    @Test func noMotionNoMetrics() {
        var empty = recording([])
        empty.motion = nil
        #expect(SensorValidation.metrics(empty) == nil)
    }

    @Test func recordingQualityIsPassedThrough() throws {
        let metrics = try #require(SensorValidation.metrics(recording((0..<10).map { second($0, mean: 0.5) })))
        #expect(metrics.effectiveRate == 49.8 && metrics.gaps == 1 && metrics.discarded == 5 && metrics.samples == 500)
        #expect(metrics.pausesKnown == false && metrics.pausedSeconds == 0 && metrics.activeSeconds == 10)
    }

    /// Erste und letzte Sekunde sind angebrochen und zählen nicht; dazwischen unter 90 % (45 Werte) schon.
    @Test func incompleteSecondsIgnoreEdges() throws {
        let seconds = [second(0, mean: 1, samples: 5), second(1, mean: 1, samples: 44), second(2, mean: 1, samples: 45),
                       second(3, mean: 1, samples: 2)]
        #expect(try #require(SensorValidation.metrics(recording(seconds))).incompleteSeconds == 1)
    }

    @Test func distributionAndWeightedMean() throws {
        let seconds = [second(0, mean: 0, samples: 50), second(1, mean: 1, samples: 50), second(2, mean: 2, samples: 100)]
        let metrics = try #require(SensorValidation.metrics(recording(seconds)))
        #expect(abs(metrics.meanAcceleration! - 1.25) < 1e-9) // nach Werten gewichtet
        #expect(metrics.p50 == 1 && metrics.maximum == 2)
        #expect(abs(metrics.p95! - 1.9) < 1e-9)
    }

    /// Kandidat 1: Minuten erst ab 30 Sekunden, Mittel der Sekundenwerte.
    @Test func intensityPerMinute() throws {
        let seconds = (0..<60).map { second($0, mean: 1) } + (60..<89).map { second($0, mean: 3) } + (120..<150).map { second($0, mean: 2) }
        let metrics = try #require(SensorValidation.metrics(recording(seconds)))
        #expect(metrics.minutes.map(\.minute) == [0, 2]) // Minute 1 hat nur 29 Sekunden
        #expect(metrics.minutes.map(\.intensity) == [1, 2])
        #expect(metrics.intensityMedian == 1.5)
    }

    /// Kandidat 2: Niedrigbewegung strikt unter 0,2 g; mit GPS-Variante nur über Sekunden mit GPS-Wert.
    @Test func lowMotionShare() throws {
        let seconds = [second(0, mean: 0.1), second(1, mean: 0.19), second(2, mean: 0.2), second(3, mean: 1)]
        let metrics = try #require(SensorValidation.metrics(recording(seconds, speeds: [0: 0.2, 3: 3])))
        #expect(metrics.lowMotionShare == 0.5)
        #expect(metrics.lowMotionShareWithGPS == 0.5)
        #expect(metrics.gpsCoverage == 0.5)
    }

    /// Bekannte Pausen zählen weder als Ruhe noch in Minuten oder HF – in alten Dateien (nil) zählen sie mit.
    @Test func knownPausesAreExcluded() throws {
        let seconds = (0..<120).map { second($0, mean: $0 < 60 ? 0.05 : 1) }
        let old = try #require(SensorValidation.metrics(recording(seconds)))
        let new = try #require(SensorValidation.metrics(recording(seconds, pauses: [.init(start: 0, end: 60)])))
        #expect(old.lowMotionShare == 0.5 && old.minutes.count == 2)
        #expect(new.lowMotionShare == 0 && new.minutes.map(\.minute) == [1])
        #expect(new.pausesKnown && new.pausedSeconds == 60 && new.activeSeconds == 60)
    }

    @Test func correlationsAndLag() throws {
        // Tempo folgt der Bewegung mit 2 s Verzögerung: Bewegung liegt vorn → Versatz −2.
        let pattern: [Double] = (0..<600).map { 0.2 + abs(sin(Double($0) / 7)) * 2 }
        let seconds = pattern.enumerated().map { second($0.offset, mean: $0.element) }
        var speeds: [Int: Double] = [:]
        for index in 2..<600 { speeds[index] = pattern[index - 2] * 3 }
        var heartRates: [Int: Double] = [:]
        for minute in 0..<10 { for k in 0..<12 { heartRates[minute * 60 + k * 5] = 120 + Double(minute) * 5 } }
        let metrics = try #require(SensorValidation.metrics(recording(seconds, speeds: speeds, heartRates: heartRates)))
        #expect(metrics.lagSeconds == -2)
        #expect(abs(metrics.lagCorrelation! - 1) < 1e-9)
        #expect(metrics.speedCorrelationPerSecond! < metrics.lagCorrelation!)
        #expect(metrics.speedCorrelationPerMinute != nil && metrics.heartRateCorrelationPerMinute != nil)
    }

    /// Spitzen = ab P99 der eigenen Einheit; Anteil ohne GPS-Bewegung (< 1 m/s) an Spitzen mit GPS-Wert.
    @Test func spikesWithoutMovement() throws {
        var seconds = (0..<200).map { second($0, mean: 0.5, peak: 1) }
        seconds[10] = second(10, mean: 0.5, peak: 20)
        seconds[20] = second(20, mean: 0.5, peak: 21)
        seconds[30] = second(30, mean: 0.5, peak: 22)
        let metrics = try #require(SensorValidation.metrics(recording(seconds, speeds: [10: 0.3, 20: 4])))
        #expect(metrics.spikes == 2) // P99 von 200 Werten liegt zwischen 20 und 21
        #expect(metrics.spikesWithoutMovementShare == 0) // Sekunde 20 mit 4 m/s, Sekunde 30 ohne GPS
        #expect(metrics.spikesWithoutGPS == 1)
    }

    /// Akku-Rate erst ab 30 min (5-%-Stufen der Watch); darunter nur Start/Ende.
    @Test func batteryRateNeedsThirtyMinutes() throws {
        let seconds = (0..<10).map { second($0, mean: 0.5) }
        let short = try #require(SensorValidation.metrics(recording(seconds, minutes: 11, battery: (0.6, 0.6))))
        #expect(short.batteryPerHour == nil && short.batteryStart == 0.6)
        let long = try #require(SensorValidation.metrics(recording(seconds, minutes: 60, battery: (0.75, 0.6))))
        #expect(abs(long.batteryPerHour! - 15) < 1e-6)
        #expect(abs(long.cpuSecondsPerHour! - 120) < 1e-9)
    }

    @Test func percentileInterpolates() {
        #expect(SensorValidation.percentile([], 0.5) == nil)
        #expect(SensorValidation.percentile([3, 1, 2], 0.5) == 2)
        #expect(SensorValidation.percentile([0, 10], 0.95) == 9.5)
        #expect(SensorValidation.percentile([1, .nan, 3], 1) == 3)
    }
}

struct SensorValidationComparisonTests {
    @Test func rowsShowDifferencesWithoutJudgement() throws {
        let a = try #require(SensorValidation.metrics(recording((0..<100).map { second($0, mean: 0.5) })))
        let b = try #require(SensorValidation.metrics(recording((0..<100).map { second($0, mean: 0.8) })))
        let rows = SensorValidation.rows(a, b)
        let p50 = try #require(rows.first { $0.label == "P50 (g)" })
        #expect(p50.a == "0,50" && p50.b == "0,80" && p50.difference == "+0,30")
        let report = SensorValidation.report(("A", a), ("B", b))
        for word in ["gut", "schlecht", "besser", "schlechter", "Sprint erkannt"] {
            #expect(!report.lowercased().contains(word.lowercased()), "\(word)")
        }
    }

    @Test func singleUnitHasNoDifferences() throws {
        let a = try #require(SensorValidation.metrics(recording((0..<100).map { second($0, mean: 0.5) })))
        #expect(SensorValidation.rows(a, nil).allSatisfy { $0.b.isEmpty && $0.difference.isEmpty })
    }
}

struct MotionRecordingPauseTests {
    @Test func pausesRoundOutwardAndClip() {
        let pauses = MotionRecording.Pause.from([
            DateInterval(start: start.addingTimeInterval(10.4), end: start.addingTimeInterval(20.2)),
            DateInterval(start: start.addingTimeInterval(-5), end: start.addingTimeInterval(3)),
            DateInterval(start: start.addingTimeInterval(30), end: start.addingTimeInterval(30)),
        ], workoutStart: start, now: start.addingTimeInterval(100))
        #expect(pauses == [.init(start: 10, end: 21), .init(start: 0, end: 3)])
    }

    /// Offene Pause bis „jetzt“.
    @Test func openPauseEndsNow() {
        let pauses = MotionRecording.Pause.from([DateInterval(start: start.addingTimeInterval(50), end: .distantFuture)],
                                                workoutStart: start, now: start.addingTimeInterval(80))
        #expect(pauses == [.init(start: 50, end: 80)])
    }

    /// Dateien vor dem Validierungsschritt haben keine Pausen → nil, nicht leer (unbekannt ≠ keine).
    @Test func oldFilesDecodeWithoutPauses() throws {
        var old = recording([second(0, mean: 1)])
        old.pauses = nil
        var json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(old)) as! [String: Any]
        json.removeValue(forKey: "pauses")
        let decoded = try JSONDecoder().decode(MotionRecording.self, from: JSONSerialization.data(withJSONObject: json))
        #expect(decoded.pauses == nil)
        #expect(try #require(SensorValidation.metrics(decoded)).pausesKnown == false)
    }
}
