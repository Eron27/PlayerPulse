import CoreMotion
import Foundation
import OSLog
import WatchConnectivity
import WatchKit

/// Isolierter Sensor-Prototyp (Phase 9.5, E41) – nur im Messmodus A/B, sonst völlig inaktiv. Erfasst Akku und CPU-Zeit
/// (A und B) sowie Device Motion mit 50 Hz (nur B), je Sekunde aggregiert, dazu GPS-Tempo und HF je Sekunde zum Vergleich.
/// Am Ende eine Datei ans iPhone (Gerätetest) – nichts in Health, nichts in Auswertungen oder Scores.
/// ponytail: CMMotionManager 50 Hz einzeln geliefert; für Stoß-/Schussfragen später CMBatchedSensorManager (800/200 Hz).
final class MotionRecorder {
    static let rate = 50.0

    private(set) var recording: MotionRecording?
    private let manager = CMMotionManager()
    private let queue: OperationQueue = {
        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = 1
        queue.qualityOfService = .utility
        return queue
    }()
    private let buffer = Buffer()
    private var cpuStart: Double?

    /// Nur auf `queue` benutzt – ausdrücklich nicht MainActor (läuft auf der Sensor-Queue).
    nonisolated private final class Buffer: @unchecked Sendable {
        var aggregator: MotionAggregator?
    }

    static var mode: MotionPrototypeMode {
        UserDefaults.standard.string(forKey: MotionPrototypeMode.defaultsKey).flatMap(MotionPrototypeMode.init(rawValue:)) ?? .off
    }

    /// Beginn = Workout-Start: Motion- und GPS-/HF-Sekunden zählen ab demselben Zeitpunkt.
    func begin(mode: MotionPrototypeMode, workoutStart: Date) {
        guard mode != .off else { return }
        let device = WKInterfaceDevice.current()
        device.isBatteryMonitoringEnabled = true
        var recording = MotionRecording(id: UUID(), mode: mode, start: workoutStart)
        recording.batteryStart = device.batteryLevel >= 0 ? Double(device.batteryLevel) : nil
        recording.availability = [
            "accelerometer": manager.isAccelerometerAvailable,
            "gyroscope": manager.isGyroAvailable,
            "deviceMotion": manager.isDeviceMotionAvailable,
            "batchedAccelerometer800Hz": CMBatchedSensorManager.isAccelerometerSupported,
            "batchedDeviceMotion200Hz": CMBatchedSensorManager.isDeviceMotionSupported,
        ]
        cpuStart = Self.cpuTime()
        self.recording = recording
        guard mode == .motion, manager.isDeviceMotionAvailable else { return }
        let start = ProcessInfo.processInfo.systemUptime - Date.now.timeIntervalSince(workoutStart)
        let buffer = buffer
        queue.addOperation { buffer.aggregator = MotionAggregator(rate: Self.rate, start: start) }
        manager.deviceMotionUpdateInterval = 1 / Self.rate
        manager.startDeviceMotionUpdates(to: queue, withHandler: Self.handler(buffer))
    }

    /// Außerhalb des MainActors gebaut: Der Handler läuft auf der Sensor-Queue.
    nonisolated private static func handler(_ buffer: Buffer) -> CMDeviceMotionHandler {
        { motion, _ in
            guard let motion else { return }
            let a = motion.userAcceleration, w = motion.rotationRate
            buffer.aggregator?.add(MotionSample(time: motion.timestamp, acceleration: SIMD3(a.x, a.y, a.z),
                                                rotation: SIMD3(w.x, w.y, w.z)))
        }
    }

    /// Sensoren sofort beim Workout-Ende aus – das Speichern dauert noch einige Sekunden.
    func stopSensors() {
        if manager.isDeviceMotionActive { manager.stopDeviceMotionUpdates() }
    }

    /// Sekunde seit Workout-Start; Werte vor dem Start fallen weg (wie im Aggregator abgerundet).
    private func second(_ date: Date) -> Int? {
        guard let start = recording?.start else { return nil }
        let offset = date.timeIntervalSince(start)
        return offset >= 0 ? Int(offset.rounded(.down)) : nil
    }

    /// Workout nicht gestartet oder nicht gespeichert: Sensoren aus, nichts übertragen.
    func discard() {
        if manager.isDeviceMotionActive { manager.stopDeviceMotionUpdates() }
        queue.waitUntilAllOperationsAreFinished()
        buffer.aggregator = nil
        recording = nil
    }

    /// GPS-Punkte (bereits ohne Pausen) – nur mit Geschwindigkeitsgenauigkeit ≤ 2 m/s, je Sekunde der letzte.
    func note(_ speeds: [SpeedSample]) {
        for sample in speeds where sample.speed >= 0 && (sample.speedAccuracy ?? .infinity) <= SpeedCleaning.maxSpeedAccuracy {
            if let second = second(sample.date) { recording?.speeds.append(.init(second: second, value: sample.speed)) }
        }
    }

    func note(heartRate bpm: Double, at date: Date) {
        if let second = second(date) { recording?.heartRates.append(.init(second: second, value: bpm)) }
    }

    /// Stoppt die Sensoren, schließt die Aufzeichnung ab und überträgt sie ans iPhone. Liefert sie für die Zusammenfassung.
    func end(workoutID: UUID?) -> MotionRecording? {
        guard var recording else { return nil }
        self.recording = nil
        if manager.isDeviceMotionActive { manager.stopDeviceMotionUpdates() }
        let buffer = buffer
        queue.waitUntilAllOperationsAreFinished()
        recording.motion = buffer.aggregator.map { aggregator in
            var aggregator = aggregator
            return aggregator.finish()
        }
        buffer.aggregator = nil
        let device = WKInterfaceDevice.current()
        recording.end = .now
        recording.workoutID = workoutID
        recording.batteryEnd = device.batteryLevel >= 0 ? Double(device.batteryLevel) : nil
        recording.cpuSeconds = cpuStart.map { Self.cpuTime() - $0 }
        Self.transfer(recording)
        return recording
    }

    /// CPU-Zeit des Prozesses (Benutzer + System) in s.
    private static func cpuTime() -> Double {
        var usage = rusage()
        getrusage(RUSAGE_SELF, &usage)
        func seconds(_ time: timeval) -> Double { Double(time.tv_sec) + Double(time.tv_usec) / 1_000_000 }
        return seconds(usage.ru_utime) + seconds(usage.ru_stime)
    }

    /// Als Datei per WatchConnectivity – kommt auch an, wenn das iPhone gerade nicht erreichbar ist.
    private static func transfer(_ recording: MotionRecording) {
        let url = FileManager.default.temporaryDirectory.appending(path: "motion-\(recording.id.uuidString).json")
        do {
            try JSONEncoder().encode(recording).write(to: url, options: .atomic)
            WCSession.default.transferFile(url, metadata: [MotionRecording.transferKey: true])
        } catch {
            Log.sync.error("Sensor-Prototyp nicht übertragen: \(error.localizedDescription, privacy: .public)")
        }
    }
}
