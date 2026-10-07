import Foundation

// Phase 9.5 (E41): Handgelenks-IMU als MESSFRAGE – keine Fußballerkennung (Sprints, Richtungswechsel, Schüsse, Zweikämpfe),
// nicht im Index oder in Scores. Nur ein isolierter Prototyp zum Vergleich mit GPS und HF; aktiv nur im Messmodus.

/// A/B-Messung für den Akku- und Datenvergleich. `off` = Produktion unverändert, nichts wird aufgezeichnet.
nonisolated enum MotionPrototypeMode: String, Codable, CaseIterable, Sendable {
    case off
    /// A: GPS + HF wie bisher – nur Akku/CPU protokolliert.
    case baseline
    /// B: zusätzlich Device Motion (Beschleunigung + Rotation).
    case motion

    var title: String {
        switch self {
        case .off: String(localized: "Aus")
        case .baseline: String(localized: "A: GPS + HF")
        case .motion: String(localized: "B: + Bewegungssensoren")
        }
    }

    static let defaultsKey = "motionPrototypeMode"
}

/// Ein Device-Motion-Wert: Sensorzeit (s seit Gerätestart, wie `ProcessInfo.systemUptime`), Beschleunigung OHNE
/// Schwerkraft in g, Rotationsrate in rad/s.
nonisolated struct MotionSample: Equatable, Sendable {
    let time: TimeInterval
    let acceleration: SIMD3<Double>
    let rotation: SIMD3<Double>
}

/// Eine Sekunde, aggregiert – Rohwerte werden nicht gespeichert (Speicher, Datenschutz, Prototyp).
nonisolated struct MotionSecond: Codable, Equatable, Sendable {
    /// Sekunden seit Aufzeichnungsbeginn.
    let second: Int
    let samples: Int
    /// g, Ø und Spitze des Betrags der Beschleunigung ohne Schwerkraft.
    let meanAcceleration: Double
    let peakAcceleration: Double
    /// rad/s, Spitze des Betrags der Rotationsrate.
    let peakRotation: Double
    /// g·s, Σ |a|·dt – einfache Bewegungsintensität des Handgelenks (KEIN PlayerLoad: der misst am Rumpf).
    let accelerationLoad: Double
}

/// Zusammenfassung einer Aufzeichnung inkl. Integrität. Fehlende Sekunden bleiben fehlend (nie aufgefüllt).
nonisolated struct MotionSummary: Codable, Equatable, Sendable {
    let requestedRate: Double
    /// Tatsächlich gelieferte Werte je Sekunde über die Aufzeichnungsdauer.
    let effectiveRate: Double?
    let samples: Int
    /// Sensorzeit vom ersten bis zum letzten gültigen Wert.
    let duration: TimeInterval
    /// Lücken länger als `MotionAggregator.gapFactor` Abtastintervalle.
    let gaps: Int
    let longestGap: TimeInterval
    /// Verworfen: doppelt/rückwärts (gleiche oder ältere Zeit) bzw. nicht endliche Werte.
    let outOfOrder: Int
    let invalid: Int
    let seconds: [MotionSecond]
}

/// Sammelt Werte zu Sekunden. Reiner Werttyp (testbar); im Prototyp nur auf der Sensor-Queue benutzt.
nonisolated struct MotionAggregator: Sendable {
    /// Ab so vielen fehlenden Abtastintervallen zählt eine Pause als Lücke.
    static let gapFactor = 5.0

    let rate: Double
    /// Sensorzeit des Aufzeichnungsbeginns – Werte davor zählen nicht.
    let start: TimeInterval
    private(set) var seconds: [MotionSecond] = []
    private(set) var samples = 0
    private(set) var outOfOrder = 0
    private(set) var invalid = 0
    private(set) var gaps = 0
    private(set) var longestGap: TimeInterval = 0
    private var first: TimeInterval?
    private var last: TimeInterval?
    private var bin: (second: Int, count: Int, sum: Double, peak: Double, peakRotation: Double, load: Double)?

    init(rate: Double, start: TimeInterval) {
        self.rate = rate
        self.start = start
    }

    var interval: TimeInterval { 1 / rate }

    mutating func add(_ sample: MotionSample) {
        let a = sample.acceleration, w = sample.rotation
        // Mehr als ein Tag nach Start ist kein Workout-Wert (und Int(_:) bliebe sicher).
        guard sample.time.isFinite, sample.time >= start, sample.time - start < 86400,
              [a.x, a.y, a.z, w.x, w.y, w.z].allSatisfy(\.isFinite) else {
            invalid += 1
            return
        }
        if let last, sample.time <= last {
            outOfOrder += 1
            return
        }
        // Integration nur über normale Abstände – eine Lücke bläht die Intensität nicht auf.
        var dt = interval
        if let last {
            let step = sample.time - last
            if step > Self.gapFactor * interval {
                gaps += 1
                longestGap = max(longestGap, step)
            } else {
                dt = step
            }
        }
        first = first ?? sample.time
        last = sample.time
        samples += 1
        let magnitude = (a * a).sum().squareRoot()
        let rotation = (w * w).sum().squareRoot()
        let second = Int((sample.time - start).rounded(.down))
        if let current = bin, current.second != second { close() }
        var current = bin ?? (second, 0, 0, 0, 0, 0)
        current.count += 1
        current.sum += magnitude
        current.peak = max(current.peak, magnitude)
        current.peakRotation = max(current.peakRotation, rotation)
        current.load += magnitude * dt
        bin = current
    }

    /// Letzte angefangene Sekunde abschließen und zusammenfassen.
    mutating func finish() -> MotionSummary {
        close()
        let duration = first.flatMap { first in last.map { $0 - first } } ?? 0
        return MotionSummary(requestedRate: rate, effectiveRate: duration > 0 ? Double(samples - 1) / duration : nil,
                             samples: samples, duration: duration, gaps: gaps, longestGap: longestGap,
                             outOfOrder: outOfOrder, invalid: invalid, seconds: seconds)
    }

    private mutating func close() {
        guard let current = bin, current.count > 0 else { return }
        seconds.append(MotionSecond(second: current.second, samples: current.count, meanAcceleration: current.sum / Double(current.count),
                                    peakAcceleration: current.peak, peakRotation: current.peakRotation, accelerationLoad: current.load))
        bin = nil
    }
}

/// Eine Aufzeichnung im Messmodus – geht als Datei ans iPhone (Gerätetest), nicht in Health, nicht in Auswertungen.
nonisolated struct MotionRecording: Codable, Equatable, Identifiable, Sendable {
    struct Point: Codable, Equatable, Sendable {
        /// Sekunden seit Workout-Start.
        let second: Int
        let value: Double
    }

    let id: UUID
    let mode: MotionPrototypeMode
    let start: Date
    var end: Date?
    var workoutID: UUID?
    /// 0…1; nil = Akkustand nicht lesbar (Simulator).
    var batteryStart: Double?
    var batteryEnd: Double?
    /// CPU-Zeit des App-Prozesses (Benutzer + System), s.
    var cpuSeconds: Double?
    /// Sensorverfügbarkeit auf diesem Gerät, z. B. "deviceMotion": true.
    var availability: [String: Bool] = [:]
    var motion: MotionSummary?
    /// GPS-Tempo (m/s, mit Geschwindigkeitsgenauigkeit ≤ 2 m/s) und HF je Sekunde – nur zum Vergleich.
    var speeds: [Point] = []
    var heartRates: [Point] = []
    /// Workout-Pausen in Sekunden seit Workout-Start (halboffen [start, end)); nil = unbekannt (Dateien vor dem
    /// Validierungsschritt). In Pausen läuft die Bewegungsmessung weiter, GPS nicht – die Auswertung lässt sie weg.
    var pauses: [Pause]?

    struct Pause: Codable, Equatable, Sendable {
        let start: Int
        let end: Int

        /// Workout-Pausen → Sekunden seit Workout-Start, nach außen gerundet; vor dem Start beschnitten, leere fallen weg.
        static func from(_ intervals: [DateInterval], workoutStart: Date, now: Date = .now) -> [Pause] {
            intervals.compactMap { pause in
                let start = max(0, Int(pause.start.timeIntervalSince(workoutStart).rounded(.down)))
                let end = Int(min(pause.end, now).timeIntervalSince(workoutStart).rounded(.up))
                return end > start ? Pause(start: start, end: end) : nil
            }
        }
    }

    /// Metadaten-Schlüssel der WatchConnectivity-Datei.
    static let transferKey = "motionPrototype"

    var duration: TimeInterval? { end.map { $0.timeIntervalSince(start) } }

    /// Prozentpunkte je Stunde; nil ohne Akkuwerte oder bei weniger als 10 min.
    var batteryPerHour: Double? {
        guard let batteryStart, let batteryEnd, let duration, duration >= 600 else { return nil }
        return (batteryStart - batteryEnd) * 100 / (duration / 3600)
    }
}

/// Validierungshilfen (keine Erkennung): Zusammenhang von Handgelenks-Intensität und GPS je Sekunde.
nonisolated enum MotionComparison {
    /// Pearson-Korrelation; nil unter 10 Paaren oder ohne Streuung.
    static func correlation(_ pairs: [(Double, Double)]) -> Double? {
        guard pairs.count >= 10 else { return nil }
        let n = Double(pairs.count)
        let mx = pairs.reduce(0) { $0 + $1.0 } / n, my = pairs.reduce(0) { $0 + $1.1 } / n
        let sxy = pairs.reduce(0) { $0 + ($1.0 - mx) * ($1.1 - my) }
        let sxx = pairs.reduce(0) { $0 + ($1.0 - mx) * ($1.0 - mx) }
        let syy = pairs.reduce(0) { $0 + ($1.1 - my) * ($1.1 - my) }
        // Relativ statt > 0: Bei konstanten Reihen bleibt durch Rundung im Mittelwert ein winziger Rest (sonst r = ±1).
        let xx = pairs.reduce(0) { $0 + $1.0 * $1.0 }, yy = pairs.reduce(0) { $0 + $1.1 * $1.1 }
        guard sxx > 1e-12 * xx, syy > 1e-12 * yy else { return nil }
        return sxy / (sxx * syy).squareRoot()
    }

    /// Mindestens so viele Sekunden mit Motion UND GPS, damit eine Minute zählt.
    static let minimumSecondsPerMinute = 30

    /// Hauptanalyse (Agent-3-Review): je Minute Ø |a| gegen Ø GPS-Tempo – pro Sekunde hinken HF und gefiltertes GPS hinterher,
    /// rohe 1-s-Korrelationen unterschätzen den Zusammenhang.
    static func minutePairs(_ recording: MotionRecording) -> [(Double, Double)] {
        guard let seconds = recording.motion?.seconds else { return [] }
        let speed = Dictionary(recording.speeds.map { ($0.second, $0.value) }, uniquingKeysWith: { _, last in last })
        let paired = seconds.compactMap { item in speed[item.second].map { (minute: item.second / 60, motion: item.meanAcceleration, speed: $0) } }
        return Dictionary(grouping: paired, by: \.minute).sorted { $0.key < $1.key }.compactMap { _, values in
            guard values.count >= minimumSecondsPerMinute else { return nil }
            let n = Double(values.count)
            return (values.reduce(0) { $0 + $1.motion } / n, values.reduce(0) { $0 + $1.speed } / n)
        }
    }

    /// Paare (Ø |a| der Sekunde, GPS-Tempo bzw. |Δ Tempo| zur Vorsekunde) – nur Sekunden, in denen beides gemessen ist.
    /// Motion und GPS zählen beide ab Workout-Start.
    static func pairs(_ recording: MotionRecording, speedChange: Bool) -> [(Double, Double)] {
        guard let seconds = recording.motion?.seconds else { return [] }
        let speed = Dictionary(recording.speeds.map { ($0.second, $0.value) }, uniquingKeysWith: { _, last in last })
        return seconds.compactMap { item in
            let second = item.second
            guard let now = speed[second] else { return nil }
            if !speedChange { return (item.meanAcceleration, now) }
            guard let before = speed[second - 1] else { return nil }
            return (item.meanAcceleration, abs(now - before))
        }
    }
}

/// Ausgang der Messdateien auf der Watch (Phase 11): Was passiert mit einer Datei, die noch im Ausgang liegt?
/// Bestätigt → löschen; unterwegs → behalten; sonst bis zu 3 Versuche erneut senden (das iPhone ersetzt gleichnamige
/// Dateien, doppelt ankommen schadet nicht); nach 14 Tagen ohne Bestätigung aufräumen – nie unbegrenzt Speicher belegen.
nonisolated enum MotionTransferPlan {
    enum Action: Equatable, Sendable {
        case keep, resend, delete
    }

    static let maxAttempts = 3
    static let maxAge: TimeInterval = 14 * 86400

    static func action(age: TimeInterval, outstanding: Bool, confirmed: Bool, attempts: Int) -> Action {
        if confirmed { return .delete }
        if outstanding { return .keep }
        if age > maxAge { return .delete }
        return attempts < maxAttempts ? .resend : .keep
    }
}
