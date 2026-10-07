import Foundation

/// Sensor-Validierung (E41, Phase 9.5+): dieselben Kennzahlen für jede Modus-B-Messung, damit sich zwei echte Einheiten
/// nebeneinanderstellen lassen. KEINE PlayerPulse-Metrik und keine Ereigniserkennung (Sprint, Antritt, Abbremsen,
/// Richtungswechsel, Schuss, Zweikampf, Sprung) – nur Messqualität, Verteilungen, Zusammenhänge und zwei Kandidaten
/// (Bewegungsintensität pro Minute, Anteil Ruhe/Niedrigbewegung), deren Reproduzierbarkeit geprüft werden soll.
nonisolated enum SensorValidation {
    /// Validierungsparameter – aus der ersten echten Auswertung (01.10.2026) übernommen, für alle Einheiten gleich,
    /// ausdrücklich vorläufig und keine Produktgrenze.
    enum Parameter {
        /// Niedrigbewegung: Ø |a| einer Sekunde unter 0,2 g ≈ Median der GPS-Steh-Sekunden am 01.10. (0,19 g).
        static let lowMotion = 0.2
        /// „Keine relevante GPS-Bewegung“: GPS-Tempo unter 1 m/s (3,6 km/h).
        static let stillSpeed = 1.0
        /// Starke Spitze: Spitze |a| ab dem 99. Perzentil der eigenen Einheit (relativ, keine feste g-Grenze).
        static let spikePercentile = 0.99
        /// Minute zählt mit mindestens so vielen Sekunden (Bewegung bzw. Bewegung + GPS).
        static let minimumSecondsPerMinute = 30
        /// HF-Minute zählt mit mindestens so vielen HF-Werten (Watch misst etwa alle 5 s).
        static let minimumHeartRatesPerMinute = 3
        /// Versatz-Suche zwischen Bewegung und GPS-Tempo, in Sekunden.
        static let lagRange = -5...5
        /// Nur als Hinweis: GPS-Tempoänderung je Sekunde, ab der eine Sekunde als Anstieg/Abfall gilt (wie in der ersten Analyse).
        static let speedChange = 1.5
        /// Eine Sekunde mit weniger als 90 % der angeforderten Rate gilt als unvollständig.
        static let completeShare = 0.9
        /// Akku in %/h erst ab 30 min – die Watch meldet in 5-%-Stufen, kürzer wäre die Rate ein Rundungsartefakt.
        static let minimumBatteryDuration: TimeInterval = 1800
    }

    struct Minute: Equatable, Sendable {
        let minute: Int
        /// Ø der mittleren Beschleunigung der Sekunden dieser Minute, g.
        let intensity: Double
    }

    struct Metrics: Equatable, Sendable {
        // Aufzeichnung
        let durationMinutes: Double?
        let requestedRate: Double
        let effectiveRate: Double?
        let samples: Int
        let gaps: Int
        let longestGap: TimeInterval
        let discarded: Int
        /// Sekunden mit weniger als 90 % der angeforderten Rate (ohne erste/letzte Sekunde).
        let incompleteSeconds: Int
        /// Workout-Pausen bekannt (neue Dateien) – sonst zählen Pausen mit.
        let pausesKnown: Bool
        let pausedSeconds: Int
        /// Ausgewertete Sekunden (ohne bekannte Pausen).
        let activeSeconds: Int
        let gpsCoverage: Double?
        let heartRates: Int
        let batteryPerHour: Double?
        /// 0…1, roh – bei kurzen Läufen statt einer Rate.
        let batteryStart: Double?
        let batteryEnd: Double?
        let cpuSecondsPerHour: Double?
        // Verteilung der mittleren Beschleunigung je Sekunde
        let meanAcceleration: Double?
        let p50: Double?
        let p95: Double?
        let p99: Double?
        let maximum: Double?
        let peakP99: Double?
        let peakMaximum: Double?
        // Kandidat 1: Bewegungsintensität pro Minute
        let minutes: [Minute]
        let intensityMedian: Double?
        let intensityP10: Double?
        let intensityP90: Double?
        // Kandidat 2: Ruhe/Niedrigbewegung
        let lowMotionShare: Double?
        /// Nur Sekunden mit GPS-Wert – vergleichbar auch für Dateien ohne Pausen-Angabe (in Pausen gibt es kein GPS).
        let lowMotionShareWithGPS: Double?
        // Zusammenhänge
        let speedCorrelationPerSecond: Double?
        let speedCorrelationPerMinute: Double?
        let heartRateCorrelationPerMinute: Double?
        /// Versatz mit der höchsten Korrelation: negativ = Bewegung liegt vor dem GPS-Tempo.
        let lagSeconds: Int?
        let lagCorrelation: Double?
        // Artefakte und Hinweise (keine Erkennung)
        let spikes: Int
        /// Anteil starker Spitzen in Sekunden mit GPS unter 1 m/s – an Sekunden mit GPS-Wert.
        let spikesWithoutMovementShare: Double?
        let spikesWithoutGPS: Int
        /// Nur Hinweis: Anteil der GPS-Anstiege/-Abfälle mit starker Spitze in den 2 s davor (über dem P90 der Einheit).
        let accelerationEventShare: Double?
        let decelerationEventShare: Double?
    }

    static func metrics(_ recording: MotionRecording) -> Metrics? {
        guard let motion = recording.motion else { return nil }
        let paused = Set((recording.pauses ?? []).flatMap { $0.start..<max($0.start, $0.end) })
        let active = motion.seconds.filter { !paused.contains($0.second) }
        let bySecond = Dictionary(active.map { ($0.second, $0) }, uniquingKeysWith: { first, _ in first })
        let speed = Dictionary(recording.speeds.map { ($0.second, $0.value) }, uniquingKeysWith: { _, last in last })
        let lastSecond = motion.seconds.map(\.second).max() ?? 0
        let incomplete = motion.seconds.filter {
            $0.second > 0 && $0.second < lastSecond && Double($0.samples) < motion.requestedRate * Parameter.completeShare
        }.count

        let means = active.map(\.meanAcceleration)
        let weighted = active.reduce(0.0) { $0 + $1.meanAcceleration * Double($1.samples) }
        let sampleCount = active.reduce(0) { $0 + $1.samples }
        let peaks = active.map(\.peakAcceleration)

        // Kandidat 1: je Minute
        let secondsByMinute: [Int: [MotionSecond]] = Dictionary(grouping: active) { (second: MotionSecond) in second.second / 60 }
        var minutes: [Minute] = []
        for (minute, seconds) in secondsByMinute where seconds.count >= Parameter.minimumSecondsPerMinute {
            let sum = seconds.reduce(0.0) { $0 + $1.meanAcceleration }
            minutes.append(Minute(minute: minute, intensity: sum / Double(seconds.count)))
        }
        minutes.sort { $0.minute < $1.minute }
        let intensities = minutes.map(\.intensity)

        // Kandidat 2: Ruhe/Niedrigbewegung
        func lowShare(_ seconds: [MotionSecond]) -> Double? {
            seconds.isEmpty ? nil : Double(seconds.filter { $0.meanAcceleration < Parameter.lowMotion }.count) / Double(seconds.count)
        }
        let withGPS = active.filter { speed[$0.second] != nil }

        // Zusammenhänge
        let pairs = withGPS.map { ($0.meanAcceleration, speed[$0.second]!) }
        let gpsByMinute: [Int: [MotionSecond]] = Dictionary(grouping: withGPS) { (second: MotionSecond) in second.second / 60 }
        var minutePairs: [(Double, Double)] = []
        for seconds in gpsByMinute.values where seconds.count >= Parameter.minimumSecondsPerMinute {
            let motionMean = seconds.reduce(0.0) { $0 + $1.meanAcceleration } / Double(seconds.count)
            let speedMean = seconds.reduce(0.0) { $0 + (speed[$1.second] ?? 0) } / Double(seconds.count)
            minutePairs.append((motionMean, speedMean))
        }
        let activeHeartRates = recording.heartRates.filter { !paused.contains($0.second) }
        let heartRatesByMinute: [Int: [MotionRecording.Point]] = Dictionary(grouping: activeHeartRates) { (point: MotionRecording.Point) in point.second / 60 }
        var intensityByMinute: [Int: Double] = [:]
        for minute in minutes { intensityByMinute[minute.minute] = minute.intensity }
        var heartPairs: [(Double, Double)] = []
        for (minute, values) in heartRatesByMinute where values.count >= Parameter.minimumHeartRatesPerMinute {
            if let intensity = intensityByMinute[minute] {
                heartPairs.append((intensity, values.reduce(0.0) { $0 + $1.value } / Double(values.count)))
            }
        }
        let lags = Parameter.lagRange.compactMap { lag -> (Int, Double)? in
            let shifted = speed.compactMap { second, value in bySecond[second + lag].map { ($0.meanAcceleration, value) } }
            return MotionComparison.correlation(shifted).map { (lag, $0) }
        }
        let bestLag = lags.max { $0.1 < $1.1 }

        // Artefakte: starke Spitzen relativ zur eigenen Einheit
        let spikeLimit = percentile(peaks, Parameter.spikePercentile)
        let spikes = spikeLimit.map { limit in active.filter { $0.peakAcceleration >= limit } } ?? []
        let spikesWithGPS = spikes.filter { speed[$0.second] != nil }
        let p90Peak = percentile(peaks, 0.9)
        func eventShare(_ rising: Bool) -> Double? {
            guard let p90Peak else { return nil }
            let events = speed.keys.filter { second in
                guard let now = speed[second], let before = speed[second - 1] else { return false }
                return rising ? now - before >= Parameter.speedChange : before - now >= Parameter.speedChange
            }
            let judged = events.compactMap { second -> Bool? in
                let window = (second - 2...second).compactMap { bySecond[$0]?.peakAcceleration }
                return window.isEmpty ? nil : window.max()! > p90Peak
            }
            return judged.isEmpty ? nil : Double(judged.filter { $0 }.count) / Double(judged.count)
        }

        let hours = recording.duration.map { $0 / 3600 }
        return Metrics(
            durationMinutes: recording.duration.map { $0 / 60 },
            requestedRate: motion.requestedRate, effectiveRate: motion.effectiveRate, samples: motion.samples,
            gaps: motion.gaps, longestGap: motion.longestGap, discarded: motion.invalid + motion.outOfOrder,
            incompleteSeconds: incomplete, pausesKnown: recording.pauses != nil, pausedSeconds: paused.count,
            activeSeconds: active.count,
            gpsCoverage: active.isEmpty ? nil : Double(withGPS.count) / Double(active.count),
            heartRates: recording.heartRates.count,
            batteryPerHour: (recording.duration ?? 0) >= Parameter.minimumBatteryDuration ? recording.batteryPerHour : nil,
            batteryStart: recording.batteryStart, batteryEnd: recording.batteryEnd,
            cpuSecondsPerHour: recording.cpuSeconds.flatMap { cpu in hours.flatMap { $0 > 0 ? cpu / $0 : nil } },
            meanAcceleration: sampleCount > 0 ? weighted / Double(sampleCount) : nil,
            p50: percentile(means, 0.5), p95: percentile(means, 0.95), p99: percentile(means, 0.99), maximum: means.max(),
            peakP99: spikeLimit, peakMaximum: peaks.max(),
            minutes: minutes,
            intensityMedian: percentile(intensities, 0.5), intensityP10: percentile(intensities, 0.1), intensityP90: percentile(intensities, 0.9),
            lowMotionShare: lowShare(active), lowMotionShareWithGPS: lowShare(withGPS),
            speedCorrelationPerSecond: MotionComparison.correlation(pairs),
            speedCorrelationPerMinute: MotionComparison.correlation(minutePairs),
            heartRateCorrelationPerMinute: MotionComparison.correlation(heartPairs),
            lagSeconds: bestLag?.0, lagCorrelation: bestLag?.1,
            spikes: spikes.count,
            spikesWithoutMovementShare: spikesWithGPS.isEmpty ? nil
                : Double(spikesWithGPS.filter { speed[$0.second]! < Parameter.stillSpeed }.count) / Double(spikesWithGPS.count),
            spikesWithoutGPS: spikes.count - spikesWithGPS.count,
            accelerationEventShare: eventShare(true), decelerationEventShare: eventShare(false))
    }

    /// Lineare Interpolation zwischen den Rängen (wie in der ersten Analyse); nil ohne Werte.
    static func percentile(_ values: [Double], _ p: Double) -> Double? {
        let sorted = values.filter(\.isFinite).sorted()
        guard !sorted.isEmpty else { return nil }
        let rank = Double(sorted.count - 1) * min(max(p, 0), 1)
        let lower = Int(rank.rounded(.down)), upper = min(lower + 1, sorted.count - 1)
        return sorted[lower] + (sorted[upper] - sorted[lower]) * (rank - Double(lower))
    }

    /// Bericht als Text (zum Kopieren) – Kennzahlen nebeneinander, Unterschiede ohne Wertung.
    static func report(_ a: (title: String, metrics: Metrics), _ b: (title: String, metrics: Metrics)?) -> String {
        let rows = self.rows(a.metrics, b?.metrics)
        var lines = [String(localized: "Sensor-Validierung – \(a.title)") + (b.map { " | \($0.title)" } ?? ""), ""]
        lines += rows.map { row in "\(row.label): \(row.a)" + (b == nil ? "" : " | \(row.b) | Δ \(row.difference)") }
        lines += ["", String(localized: "Parameter: Niedrigbewegung < \(String(describing: Parameter.lowMotion)) g, keine GPS-Bewegung < \(String(describing: Parameter.stillSpeed)) m/s, Spitze ≥ P99 der Einheit, Minute ≥ \(Parameter.minimumSecondsPerMinute) s.")]
        return lines.joined(separator: "\n")
    }

    struct Row: Equatable, Sendable {
        let label: String
        let a: String
        let b: String
        /// B − A (bzw. relativ), ohne Wertung; „–“ ohne beide Werte.
        let difference: String
    }

    static func rows(_ a: Metrics, _ b: Metrics?) -> [Row] {
        func n(_ value: Double?, _ digits: Int = 2) -> String { value.map { $0.formatted(.number.precision(.fractionLength(digits))) } ?? "–" }
        func p(_ value: Double?) -> String { value.map { String(localized: "\(Int(($0 * 100).rounded())) %") } ?? "–" }
        func row(_ label: String, _ value: (Metrics) -> Double?, _ format: (Double?) -> String, percent: Bool = false) -> Row {
            let x = value(a), y = b.flatMap(value)
            let difference: String = {
                guard let x, let y else { return "–" }
                return percent ? String(localized: "\(y - x >= 0 ? "+" : "−")\(Int((abs(y - x) * 100).rounded())) Pp.")
                               : "\(y - x >= 0 ? "+" : "−")\(n(abs(y - x)))"
            }()
            return Row(label: label, a: format(x), b: b == nil ? "" : format(y), difference: b == nil ? "" : difference)
        }
        return [
            row(String(localized: "Dauer (min)"), { $0.durationMinutes }, { n($0, 1) }),
            row(String(localized: "Abtastrate (Hz)"), { $0.effectiveRate }, { n($0) }),
            row(String(localized: "Lücken"), { Double($0.gaps) }, { n($0, 0) }),
            row(String(localized: "Verworfene Werte"), { Double($0.discarded) }, { n($0, 0) }),
            row(String(localized: "Unvollständige Sekunden"), { Double($0.incompleteSeconds) }, { n($0, 0) }),
            row(String(localized: "Pausen-Sekunden (bekannt)"), { $0.pausesKnown ? Double($0.pausedSeconds) : nil }, { n($0, 0) }),
            row("GPS-Abdeckung", { $0.gpsCoverage }, p, percent: true),
            row(String(localized: "Ø Beschleunigung (g)"), { $0.meanAcceleration }, { n($0) }),
            row(String(localized: "P50 (g)"), { $0.p50 }, { n($0) }),
            row(String(localized: "P95 (g)"), { $0.p95 }, { n($0) }),
            row(String(localized: "P99 (g)"), { $0.p99 }, { n($0) }),
            row(String(localized: "Maximum (g)"), { $0.maximum }, { n($0) }),
            row(String(localized: "Spitzen P99 (g)"), { $0.peakP99 }, { n($0, 1) }),
            row(String(localized: "Intensität/Minute Median (g)"), { $0.intensityMedian }, { n($0) }),
            row(String(localized: "Intensität/Minute P10 (g)"), { $0.intensityP10 }, { n($0) }),
            row(String(localized: "Intensität/Minute P90 (g)"), { $0.intensityP90 }, { n($0) }),
            row(String(localized: "Niedrigbewegung (alle Sekunden)"), { $0.lowMotionShare }, p, percent: true),
            row(String(localized: "Niedrigbewegung (Sekunden mit GPS)"), { $0.lowMotionShareWithGPS }, p, percent: true),
            row(String(localized: "r Beschleunigung ↔ Tempo je Sekunde"), { $0.speedCorrelationPerSecond }, { n($0) }),
            row(String(localized: "r Beschleunigung ↔ Tempo je Minute"), { $0.speedCorrelationPerMinute }, { n($0) }),
            row(String(localized: "r Beschleunigung ↔ HF je Minute"), { $0.heartRateCorrelationPerMinute }, { n($0) }),
            row(String(localized: "Versatz Bewegung → GPS (s)"), { $0.lagSeconds.map(Double.init) }, { n($0, 0) }),
            row(String(localized: "Spitzen ohne GPS-Bewegung"), { $0.spikesWithoutMovementShare }, p, percent: true),
            row(String(localized: "Hinweis: GPS-Anstieg mit Spitze davor"), { $0.accelerationEventShare }, p, percent: true),
            row(String(localized: "Hinweis: GPS-Abfall mit Spitze davor"), { $0.decelerationEventShare }, p, percent: true),
            row(String(localized: "Akku Start (%)"), { $0.batteryStart.map { $0 * 100 } }, { n($0, 0) }),
            row(String(localized: "Akku Ende (%)"), { $0.batteryEnd.map { $0 * 100 } }, { n($0, 0) }),
            row(String(localized: "Akku (%/h, ab 30 min)"), { $0.batteryPerHour }, { n($0, 1) }),
            row(String(localized: "CPU (s/h)"), { $0.cpuSecondsPerHour }, { n($0, 0) }),
        ]
    }
}
