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
    /// `pauses` = Workout-Pausen (auch eine noch offene bis jetzt) – für die Validierung, damit Pausen nicht als Ruhe zählen.
    /// `endDate` = echtes Workout-Ende – nicht „jetzt“ nach dem Speichern, sonst zählt die Speicherzeit mit.
    func end(workoutID: UUID?, pauses: [DateInterval] = [], endDate: Date = .now) -> MotionRecording? {
        guard var recording else { return nil }
        recording.pauses = MotionRecording.Pause.from(pauses, workoutStart: recording.start, now: endDate)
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
        recording.end = max(endDate, recording.start)
        recording.workoutID = workoutID
        recording.batteryEnd = device.batteryLevel >= 0 ? Double(device.batteryLevel) : nil
        recording.cpuSeconds = cpuStart.map { Self.cpuTime() - $0 }
        MotionOutbox.send(recording)
        return recording
    }

    /// CPU-Zeit des Prozesses (Benutzer + System) in s.
    private static func cpuTime() -> Double {
        var usage = rusage()
        getrusage(RUSAGE_SELF, &usage)
        func seconds(_ time: timeval) -> Double { Double(time.tv_sec) + Double(time.tv_usec) / 1_000_000 }
        return seconds(usage.ru_utime) + seconds(usage.ru_stime)
    }
}

/// Ausgang der Messdateien (Phase 11): Dateien liegen in Application Support (nicht tmp – das räumt das System), werden
/// per WatchConnectivity gesendet, nach bestätigter Übertragung gelöscht und sonst beim Aktivieren erneut versucht
/// (`MotionTransferPlan`). Nichts davon berührt Health, Auswertungen oder Scores.
enum MotionOutbox {
    static var folder: URL { .applicationSupportDirectory.appending(path: "MotionOutbox") }
    private static let attemptsKey = "motionOutboxAttempts"
    private static let confirmedKey = "motionOutboxConfirmed"

    static func send(_ recording: MotionRecording) {
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let url = folder.appending(path: "motion-\(recording.id.uuidString).json")
            try JSONEncoder().encode(recording).write(to: url, options: .atomic)
            // Ohne aktive Verbindung zählt das nicht als Versuch – resendPending sendet dann mit vollen 3 Versuchen.
            var attempts = UserDefaults.standard.dictionary(forKey: attemptsKey) as? [String: Int] ?? [:]
            attempts[url.lastPathComponent] = transfer(url) ? 1 : 0
            UserDefaults.standard.set(attempts, forKey: attemptsKey)
        } catch {
            Log.sync.error("Sensor-Prototyp nicht gesichert: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// Ergebnis einer Übertragung (Delegate). Erfolg → bestätigt und gelöscht; Fehler → beim nächsten Aktivieren erneut.
    static func finished(_ name: String, success: Bool) {
        guard success else {
            Log.sync.notice("Sensor-Prototyp-Übertragung gescheitert: \(name, privacy: .public) – erneuter Versuch beim nächsten Öffnen")
            return
        }
        var confirmed = Set(UserDefaults.standard.stringArray(forKey: confirmedKey) ?? [])
        confirmed.insert(name)
        UserDefaults.standard.set(Array(confirmed), forKey: confirmedKey)
        try? FileManager.default.removeItem(at: folder.appending(path: name))
    }

    /// Beim Aktivieren: alte tmp-Dateien übernehmen, dann je Datei behalten, erneut senden oder aufräumen.
    static func resendPending(now: Date = .now) {
        guard WCSession.default.activationState == .activated else { return }
        let manager = FileManager.default
        try? manager.createDirectory(at: folder, withIntermediateDirectories: true)
        // Bis Phase 10 lagen die Dateien in tmp – übernehmen statt verlieren.
        for legacy in (try? manager.contentsOfDirectory(at: manager.temporaryDirectory, includingPropertiesForKeys: nil)) ?? []
        where legacy.lastPathComponent.hasPrefix("motion-") && legacy.pathExtension == "json" {
            let target = folder.appending(path: legacy.lastPathComponent)
            if manager.fileExists(atPath: target.path) { try? manager.removeItem(at: legacy) } else { try? manager.moveItem(at: legacy, to: target) }
        }
        let outstanding = Set(WCSession.default.outstandingFileTransfers.map(\.file.fileURL.lastPathComponent))
        let confirmed = Set(UserDefaults.standard.stringArray(forKey: confirmedKey) ?? [])
        var attempts = UserDefaults.standard.dictionary(forKey: attemptsKey) as? [String: Int] ?? [:]
        let files = (try? manager.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.creationDateKey])) ?? []
        for url in files where url.pathExtension == "json" {
            let name = url.lastPathComponent
            let created = (try? url.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? now
            switch MotionTransferPlan.action(age: now.timeIntervalSince(created), outstanding: outstanding.contains(name),
                                             confirmed: confirmed.contains(name), attempts: attempts[name] ?? 1) {
            case .keep: break
            case .delete: try? manager.removeItem(at: url)
            case .resend:
                if transfer(url) { attempts[name] = (attempts[name] ?? 1) + 1 }
            }
        }
        // Buchführung nur für Dateien, die es noch gibt.
        let remaining = Set(((try? manager.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []).map(\.lastPathComponent))
        UserDefaults.standard.set(attempts.filter { remaining.contains($0.key) }, forKey: attemptsKey)
        UserDefaults.standard.set(Array(confirmed.intersection(remaining)), forKey: confirmedKey)
    }

    /// true = an WatchConnectivity übergeben; ohne aktive Verbindung später über resendPending.
    @discardableResult
    private static func transfer(_ url: URL) -> Bool {
        guard WCSession.default.activationState == .activated else { return false }
        WCSession.default.transferFile(url, metadata: [MotionRecording.transferKey: true])
        return true
    }
}
