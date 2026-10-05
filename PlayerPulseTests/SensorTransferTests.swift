import Foundation
import Testing
@testable import PlayerPulse

// Phase 11 (E45): Messdateien des Sensor-Prototyps ohne Datenverlust – Ausgangsplan der Watch (`MotionTransferPlan`),
// Umzug am iPhone von Caches nach Application Support (`MotionPrototypeFiles.migrate`) und Grenzfälle der
// Sensor-Validierung (kurze Messung, fehlendes GPS/HF, Pausen, alte Dateien, Sekunden relativ zum Workout-Start).
// Nur synthetische Werte. WatchConnectivity (outstandingFileTransfers, didFinish) ist nur am Gerät prüfbar.

private let workoutStart = Date(timeIntervalSinceReferenceDate: 815_000_000)
private let day: TimeInterval = 86400

// MARK: - Ausgang der Watch

struct MotionTransferPlanTests {
    private func action(age: TimeInterval, outstanding: Bool = false, confirmed: Bool = false, attempts: Int = 1) -> MotionTransferPlan.Action {
        MotionTransferPlan.action(age: age, outstanding: outstanding, confirmed: confirmed, attempts: attempts)
    }

    @Test func limits() {
        #expect(MotionTransferPlan.maxAttempts == 3)
        #expect(MotionTransferPlan.maxAge == 14 * day)
    }

    /// Bestätigt → löschen, egal ob noch als unterwegs gemeldet, wie alt oder wie oft versucht.
    @Test(arguments: [false, true])
    func confirmedIsAlwaysDeleted(outstanding: Bool) {
        for age in [0, day, 14 * day, 30 * day, -day] {
            for attempts in [0, 1, 3, 10] {
                #expect(action(age: age, outstanding: outstanding, confirmed: true, attempts: attempts) == .delete,
                        "Alter \(age), Versuche \(attempts)")
            }
        }
    }

    /// Unterwegs → behalten, auch nach 14 Tagen und vielen Versuchen (WatchConnectivity hat die Datei noch).
    @Test func outstandingIsKeptAtAnyAge() {
        for age in [0, 14 * day, 14 * day + 1, 100 * day] {
            for attempts in [1, 3, 10] {
                #expect(action(age: age, outstanding: true, attempts: attempts) == .keep, "Alter \(age), Versuche \(attempts)")
            }
        }
    }

    @Test(arguments: [0, 1, 2])
    func resendBelowThreeAttempts(attempts: Int) {
        #expect(action(age: day, attempts: attempts) == .resend)
    }

    @Test(arguments: [3, 4, 10])
    func keepAfterThreeAttempts(attempts: Int) {
        #expect(action(age: day, attempts: attempts) == .keep)
    }

    /// Grenze 14 Tage: genau 14 Tage noch nicht aufräumen, eine Sekunde später schon – unabhängig von den Versuchen.
    @Test func cleanUpOnlyAfterFourteenDays() {
        #expect(action(age: 14 * day, attempts: 1) == .resend)
        #expect(action(age: 14 * day, attempts: 3) == .keep)
        #expect(action(age: 14 * day + 1, attempts: 1) == .delete)
        #expect(action(age: 14 * day + 1, attempts: 3) == .delete)
        #expect(action(age: 30 * day, attempts: 0) == .delete)
    }

    /// Uhr zurückgestellt (Datei „aus der Zukunft“): nie löschen, normal weiter versuchen.
    @Test func clockBehindNeverDeletes() {
        #expect(action(age: -day, attempts: 1) == .resend)
        #expect(action(age: -100 * day, attempts: 3) == .keep)
    }

    /// Täglich geöffnet, nie bestätigt: Wie im Ausgang zählt die erste Übertragung als Versuch 1 → insgesamt 3
    /// Übertragungen, dann behalten, nach 14 Tagen aufgeräumt.
    @Test func dailyActivationsSendThreeTimesThenCleanUp() {
        var attempts = 1, transfers = 1
        var deletedOnDay: Int?
        for activation in 0...30 where deletedOnDay == nil {
            switch action(age: Double(activation) * day, attempts: attempts) {
            case .resend: attempts += 1; transfers += 1
            case .keep: break
            case .delete: deletedOnDay = activation
            }
        }
        #expect(transfers == 3)
        #expect(deletedOnDay == 15)
    }
}

// MARK: - Umzug Caches → Application Support (iPhone)

struct MotionPrototypeMigrationTests {
    private struct Folders {
        let root = FileManager.default.temporaryDirectory.appending(path: "MotionMigrationTests-\(UUID().uuidString)")
        var legacy: URL { root.appending(path: "Caches/MotionPrototype") }
        var folder: URL { root.appending(path: "ApplicationSupport/MotionPrototype") }

        func clean() { try? FileManager.default.removeItem(at: root) }
    }

    private static func recording(start offset: TimeInterval = 0, battery: Double? = nil, id: UUID = UUID()) -> MotionRecording {
        var recording = MotionRecording(id: id, mode: .motion, start: workoutStart.addingTimeInterval(offset))
        recording.batteryStart = battery
        return recording
    }

    @discardableResult
    private static func write(_ data: Data, named name: String, in folder: URL) throws -> URL {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appending(path: name)
        try data.write(to: url)
        return url
    }

    @discardableResult
    private static func write(_ recording: MotionRecording, in folder: URL) throws -> URL {
        try write(JSONEncoder().encode(recording), named: "motion-\(recording.id.uuidString).json", in: folder)
    }

    private static func names(in folder: URL) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: folder.path())) ?? []).sorted()
    }

    private static func exists(_ url: URL) -> Bool { FileManager.default.fileExists(atPath: url.path()) }

    @Test func legacyFilesMoveUnchangedIntoNewFolder() throws {
        let folders = Folders()
        defer { folders.clean() }
        let a = Self.recording(), b = Self.recording(start: 3600)
        let urlA = try Self.write(a, in: folders.legacy)
        try Self.write(b, in: folders.legacy)
        let bytesA = try Data(contentsOf: urlA)

        MotionPrototypeFiles.migrate(from: folders.legacy, to: folders.folder)

        #expect(Self.names(in: folders.folder) == [a, b].map { "motion-\($0.id.uuidString).json" }.sorted())
        #expect(Self.names(in: folders.legacy).isEmpty)
        #expect(try Data(contentsOf: folders.folder.appending(path: urlA.lastPathComponent)) == bytesA)
    }

    /// Gleichnamige Datei im neuen Ordner hat Vorrang: Ziel bleibt Byte für Byte, die alte Kopie wird gelöscht.
    @Test func sameNameInTargetWinsAndLegacyCopyIsDeleted() throws {
        let folders = Folders()
        defer { folders.clean() }
        let id = UUID()
        let target = try Self.write(Self.recording(battery: 0.8, id: id), in: folders.folder)
        let legacy = try Self.write(Self.recording(battery: 0.3, id: id), in: folders.legacy)
        let targetBytes = try Data(contentsOf: target)

        MotionPrototypeFiles.migrate(from: folders.legacy, to: folders.folder)

        #expect(try Data(contentsOf: target) == targetBytes)
        #expect(!Self.exists(legacy))
        #expect(Self.names(in: folders.folder) == [target.lastPathComponent])
    }

    @Test func conflictAndNewFileInOneRun() throws {
        let folders = Folders()
        defer { folders.clean() }
        let shared = UUID(), fresh = Self.recording(start: 60)
        let target = try Self.write(Self.recording(battery: 0.9, id: shared), in: folders.folder)
        try Self.write(Self.recording(battery: 0.1, id: shared), in: folders.legacy)
        try Self.write(fresh, in: folders.legacy)
        let targetBytes = try Data(contentsOf: target)

        MotionPrototypeFiles.migrate(from: folders.legacy, to: folders.folder)

        #expect(Self.names(in: folders.folder) == [target.lastPathComponent, "motion-\(fresh.id.uuidString).json"].sorted())
        #expect(try Data(contentsOf: target) == targetBytes)
        #expect(Self.names(in: folders.legacy).isEmpty)
    }

    /// Leerer alter Ordner: nichts passiert, der neue Ordner wird nicht einmal angelegt; vorhandene Dateien bleiben.
    @Test func emptyLegacyFolderChangesNothing() throws {
        let folders = Folders()
        defer { folders.clean() }
        try FileManager.default.createDirectory(at: folders.legacy, withIntermediateDirectories: true)

        MotionPrototypeFiles.migrate(from: folders.legacy, to: folders.folder)
        #expect(!Self.exists(folders.folder))

        let existing = try Self.write(Self.recording(), in: folders.folder)
        let bytes = try Data(contentsOf: existing)
        MotionPrototypeFiles.migrate(from: folders.legacy, to: folders.folder)
        #expect(Self.names(in: folders.folder) == [existing.lastPathComponent])
        #expect(try Data(contentsOf: existing) == bytes)
    }

    @Test func missingLegacyFolderChangesNothing() throws {
        let folders = Folders()
        defer { folders.clean() }
        let existing = try Self.write(Self.recording(), in: folders.folder)

        MotionPrototypeFiles.migrate(from: folders.legacy, to: folders.folder)

        #expect(!Self.exists(folders.legacy))
        #expect(Self.names(in: folders.folder) == [existing.lastPathComponent])
        #expect(MotionPrototypeFiles.all(in: folders.folder, legacy: folders.legacy).map(\.url.lastPathComponent) == [existing.lastPathComponent])
    }

    /// Unlesbare Datei: wird mit übernommen (nichts geht verloren), aber von `all` übersprungen.
    @Test func brokenFileIsMovedButSkippedByAll() throws {
        let folders = Folders()
        defer { folders.clean() }
        let valid = Self.recording()
        try Self.write(valid, in: folders.legacy)
        try Self.write(Data("{".utf8), named: "motion-kaputt.json", in: folders.legacy)

        let all = MotionPrototypeFiles.all(in: folders.folder, legacy: folders.legacy)

        #expect(all.map(\.recording) == [valid])
        #expect(Self.exists(folders.folder.appending(path: "motion-kaputt.json")))
        #expect(Self.names(in: folders.legacy).isEmpty)
    }

    /// Zwei Einheiten (verschiedene IDs, sogar gleiche Startzeit), eine alt, eine neu: bleiben getrennte Dateien mit
    /// jeweils eigenem, unverändertem Inhalt – nichts wird zusammengeführt oder überschrieben.
    @Test func differentUnitsStaySeparate() throws {
        let folders = Folders()
        defer { folders.clean() }
        let old = Self.recording(battery: 0.9), new = Self.recording(battery: 0.4)
        try Self.write(old, in: folders.legacy)
        try Self.write(new, in: folders.folder)

        let all = MotionPrototypeFiles.all(in: folders.folder, legacy: folders.legacy)

        #expect(all.count == 2)
        let byID = Dictionary(uniqueKeysWithValues: all.map { ($0.recording.id, $0) })
        #expect(byID[old.id]?.recording == old && byID[new.id]?.recording == new)
        for file in all {
            #expect(file.url.lastPathComponent == "motion-\(file.recording.id.uuidString).json")
        }
    }

    /// Lesen migriert; erneutes Lesen und erneutes Migrieren ändern nichts mehr.
    @Test func migrationIsIdempotent() throws {
        let folders = Folders()
        defer { folders.clean() }
        let a = Self.recording(), b = Self.recording(start: -60)
        try Self.write(a, in: folders.legacy)
        try Self.write(b, in: folders.legacy)

        let first = MotionPrototypeFiles.all(in: folders.folder, legacy: folders.legacy)
        MotionPrototypeFiles.migrate(from: folders.legacy, to: folders.folder)
        let second = MotionPrototypeFiles.all(in: folders.folder, legacy: folders.legacy)

        #expect(first.map(\.recording) == [a, b]) // neueste zuerst
        #expect(second.map(\.recording) == first.map(\.recording))
        #expect(second.map(\.url) == first.map(\.url))
    }
}

// MARK: - Sensor-Validierung: Grenzfälle

private func second(_ index: Int, mean: Double = 0.5, peak: Double? = nil) -> MotionSecond {
    MotionSecond(second: index, samples: 50, meanAcceleration: mean, peakAcceleration: peak ?? mean * 2, peakRotation: 1,
                 accelerationLoad: mean)
}

private func recording(_ seconds: [MotionSecond], duration: TimeInterval?, speeds: [Int: Double] = [:],
                       heartRates: [Int: Double] = [:], pauses: [MotionRecording.Pause]? = nil) -> MotionRecording {
    var recording = MotionRecording(id: UUID(), mode: .motion, start: workoutStart, end: duration.map(workoutStart.addingTimeInterval))
    recording.motion = MotionSummary(requestedRate: 50, effectiveRate: seconds.isEmpty ? nil : 50, samples: 50 * seconds.count,
                                     duration: Double(seconds.count), gaps: 0, longestGap: 0, outOfOrder: 0, invalid: 0,
                                     seconds: seconds)
    recording.speeds = speeds.sorted { $0.key < $1.key }.map { .init(second: $0.key, value: $0.value) }
    recording.heartRates = heartRates.sorted { $0.key < $1.key }.map { .init(second: $0.key, value: $0.value) }
    recording.pauses = pauses
    recording.cpuSeconds = 2
    return recording
}

private func row(_ label: String, _ a: SensorValidation.Metrics, _ b: SensorValidation.Metrics? = nil) throws -> SensorValidation.Row {
    try #require(SensorValidation.rows(a, b).first { $0.label == label }, "Zeile \(label)")
}

struct SensorValidationEdgeCaseTests {
    /// 3 s Messung: Verteilung ja, aber keine Minute, keine Zusammenhänge, keine Akku-Rate – nil, nie 0.
    @Test func veryShortRecording() throws {
        let metrics = try #require(SensorValidation.metrics(recording((0..<3).map { second($0) }, duration: 3)))
        #expect(metrics.activeSeconds == 3)
        #expect(abs((metrics.durationMinutes ?? 0) - 0.05) < 1e-12)
        #expect(metrics.meanAcceleration == 0.5 && metrics.p50 == 0.5)
        #expect(metrics.minutes.isEmpty)
        #expect(metrics.intensityMedian == nil && metrics.intensityP10 == nil && metrics.intensityP90 == nil)
        #expect(metrics.batteryPerHour == nil)
        #expect(metrics.speedCorrelationPerSecond == nil && metrics.speedCorrelationPerMinute == nil)
        #expect(metrics.heartRateCorrelationPerMinute == nil && metrics.lagSeconds == nil && metrics.lagCorrelation == nil)
    }

    /// Bewegungsdatei ohne eine einzige Sekunde: alle Verteilungs- und Anteilswerte nil, Zähler 0.
    @Test func motionWithoutSeconds() throws {
        let metrics = try #require(SensorValidation.metrics(recording([], duration: 60)))
        #expect(metrics.activeSeconds == 0 && metrics.spikes == 0 && metrics.incompleteSeconds == 0)
        #expect(metrics.meanAcceleration == nil && metrics.p50 == nil && metrics.maximum == nil)
        #expect(metrics.peakP99 == nil && metrics.peakMaximum == nil)
        #expect(metrics.gpsCoverage == nil && metrics.lowMotionShare == nil && metrics.lowMotionShareWithGPS == nil)
        #expect(metrics.accelerationEventShare == nil && metrics.decelerationEventShare == nil)
    }

    /// Ende = Start bzw. kein Ende: keine Division durch 0, keine Raten.
    @Test func zeroOrMissingDuration() throws {
        let zero = try #require(SensorValidation.metrics(recording([second(0)], duration: 0)))
        #expect(zero.durationMinutes == 0 && zero.cpuSecondsPerHour == nil && zero.batteryPerHour == nil)
        let open = try #require(SensorValidation.metrics(recording([second(0)], duration: nil)))
        #expect(open.durationMinutes == nil && open.cpuSecondsPerHour == nil && open.batteryPerHour == nil)
        #expect(try row("Dauer (min)", open).a == "–")
    }

    /// Ohne GPS: GPS-Zusammenhänge nil („–“), nicht 0. Die Abdeckung ist dagegen gemessen: 0 % der Sekunden.
    @Test func withoutGPS() throws {
        let seconds = (0..<600).map { second($0, mean: 0.2 + abs(sin(Double($0) / 7))) }
        let metrics = try #require(SensorValidation.metrics(recording(seconds, duration: 600)))
        #expect(metrics.gpsCoverage == 0)
        #expect(metrics.lowMotionShareWithGPS == nil)
        #expect(metrics.speedCorrelationPerSecond == nil && metrics.speedCorrelationPerMinute == nil)
        #expect(metrics.lagSeconds == nil && metrics.lagCorrelation == nil)
        #expect(metrics.spikesWithoutMovementShare == nil && metrics.spikesWithoutGPS == metrics.spikes)
        #expect(metrics.accelerationEventShare == nil && metrics.decelerationEventShare == nil)
        #expect(try row("r Beschleunigung ↔ Tempo je Sekunde", metrics).a == "–")
        #expect(try row("Versatz Bewegung → GPS (s)", metrics).a == "–")
        #expect(try row("GPS-Abdeckung", metrics).a == "0 %")
    }

    @Test func withoutHeartRate() throws {
        let seconds = (0..<720).map { second($0, mean: 0.1 * Double($0 / 60 + 1)) }
        let metrics = try #require(SensorValidation.metrics(recording(seconds, duration: 720)))
        #expect(metrics.heartRates == 0 && metrics.heartRateCorrelationPerMinute == nil)
        #expect(try row("r Beschleunigung ↔ HF je Minute", metrics).a == "–")
    }

    /// Wert nur auf einer Seite: Differenz „–“ statt einer Zahl.
    @Test func differenceNeedsBothValues() throws {
        let a = try #require(SensorValidation.metrics(recording([second(0)], duration: nil)))
        let b = try #require(SensorValidation.metrics(recording([second(0)], duration: 600)))
        let duration = try row("Dauer (min)", a, b)
        #expect(duration.a == "–" && duration.b != "–" && duration.difference == "–")
    }
}

struct SensorValidationPauseTests {
    /// In Pausen gibt es kein GPS – bekannte Pausen drücken die GPS-Abdeckung nicht.
    @Test func pausesDoNotLowerGPSCoverage() throws {
        let seconds = (0..<120).map { second($0) }
        var speeds: [Int: Double] = [:]
        for index in 0..<60 { speeds[index] = 2 }
        let old = try #require(SensorValidation.metrics(recording(seconds, duration: 120, speeds: speeds)))
        let new = try #require(SensorValidation.metrics(recording(seconds, duration: 120, speeds: speeds, pauses: [.init(start: 60, end: 120)])))
        #expect(old.gpsCoverage == 0.5)
        #expect(new.gpsCoverage == 1 && new.activeSeconds == 60 && new.pausedSeconds == 60)
    }

    @Test func pauseOverWholeRecordingLeavesNothingToJudge() throws {
        let metrics = try #require(SensorValidation.metrics(recording((0..<120).map { second($0) }, duration: 120,
                                                                      pauses: [.init(start: 0, end: 120)])))
        #expect(metrics.activeSeconds == 0 && metrics.pausedSeconds == 120)
        #expect(metrics.meanAcceleration == nil && metrics.gpsCoverage == nil && metrics.lowMotionShare == nil)
        #expect(metrics.minutes.isEmpty && metrics.spikes == 0)
    }

    @Test func overlappingPausesCountOnce() throws {
        let metrics = try #require(SensorValidation.metrics(recording((0..<60).map { second($0) }, duration: 60,
                                                                      pauses: [.init(start: 10, end: 30), .init(start: 20, end: 40)])))
        #expect(metrics.pausedSeconds == 30 && metrics.activeSeconds == 30)
    }

    /// Kaputte Pause (Ende vor Start) zählt nicht – und stürzt nicht ab.
    @Test func invertedPauseIsIgnored() throws {
        let metrics = try #require(SensorValidation.metrics(recording((0..<60).map { second($0) }, duration: 60,
                                                                      pauses: [.init(start: 50, end: 40)])))
        #expect(metrics.pausesKnown && metrics.pausedSeconds == 0 && metrics.activeSeconds == 60)
    }

    /// „Keine Pausen“ ([]) ist bekannt und zeigt 0; alte Dateien (nil) zeigen „–“ und werten jede Sekunde aus.
    @Test func knownNoPausesVersusUnknown() throws {
        let seconds = (0..<60).map { second($0, mean: $0 < 30 ? 0.05 : 1) }
        let none = try #require(SensorValidation.metrics(recording(seconds, duration: 60, pauses: [])))
        let unknown = try #require(SensorValidation.metrics(recording(seconds, duration: 60, pauses: nil)))
        #expect(none.pausesKnown && none.pausedSeconds == 0)
        #expect(!unknown.pausesKnown && unknown.activeSeconds == 60 && unknown.lowMotionShare == 0.5)
        #expect(try row("Pausen-Sekunden (bekannt)", none).a == "0")
        #expect(try row("Pausen-Sekunden (bekannt)", unknown).a == "–")
    }

    /// Alte Datei ohne Schlüssel „pauses“ (vor Phase 11): lesbar, Pausen unbekannt, alle Sekunden zählen.
    @Test func oldFileWithoutPausesKey() throws {
        let original = recording((0..<60).map { second($0) }, duration: 60, pauses: [.init(start: 0, end: 30)])
        var json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(original)) as? [String: Any] ?? [:]
        json.removeValue(forKey: "pauses")
        let decoded = try JSONDecoder().decode(MotionRecording.self, from: JSONSerialization.data(withJSONObject: json))
        #expect(decoded.pauses == nil)
        let metrics = try #require(SensorValidation.metrics(decoded))
        #expect(!metrics.pausesKnown && metrics.activeSeconds == 60 && metrics.pausedSeconds == 0)
    }

    /// HF-Werte in einer Pause zählen nicht: Minute 10 ist teilweise pausiert (35 aktive Sekunden ≥ 30), die HF-Ausreißer
    /// in der Pause verschieben den Zusammenhang nur in alten Dateien ohne Pausen.
    @Test func pausedHeartRatesAreExcluded() throws {
        let seconds = (0..<720).map { second($0, mean: 0.1 * Double($0 / 60 + 1)) }
        var heartRates: [Int: Double] = [:]
        for minute in 0..<12 {
            for k in 0..<12 { heartRates[minute * 60 + k * 5] = 120 + 5 * Double(minute) }
        }
        for paused in stride(from: 600, to: 625, by: 5) { heartRates[paused] = 250 }
        let withPause = try #require(SensorValidation.metrics(recording(seconds, duration: 720, heartRates: heartRates,
                                                                        pauses: [.init(start: 600, end: 625)])))
        let withoutPause = try #require(SensorValidation.metrics(recording(seconds, duration: 720, heartRates: heartRates)))
        let clean = try #require(withPause.heartRateCorrelationPerMinute)
        let mixed = try #require(withoutPause.heartRateCorrelationPerMinute)
        #expect(withPause.minutes.count == 12)
        #expect(abs(clean - 1) < 1e-9)
        #expect(mixed < 0.999)
    }
}

struct MotionPauseConversionTests {
    private func pauses(_ intervals: [(TimeInterval, TimeInterval)], end: TimeInterval) -> [MotionRecording.Pause] {
        MotionRecording.Pause.from(intervals.map { DateInterval(start: workoutStart.addingTimeInterval($0.0),
                                                                end: $0.1 == .infinity ? .distantFuture : workoutStart.addingTimeInterval($0.1)) },
                                   workoutStart: workoutStart, now: workoutStart.addingTimeInterval(end))
    }

    /// `now` = echtes Workout-Ende: offene Pause endet dort, nicht beim (späteren) Speichern.
    @Test func openPauseEndsAtWorkoutEnd() {
        #expect(pauses([(50, .infinity)], end: 80) == [.init(start: 50, end: 80)])
        #expect(pauses([(79.5, .infinity)], end: 79.7) == [.init(start: 79, end: 80)])
    }

    @Test func pauseBeyondWorkoutEndIsClipped() {
        #expect(pauses([(60, 200)], end: 80) == [.init(start: 60, end: 80)])
        #expect(pauses([(60, 80)], end: 80) == [.init(start: 60, end: 80)])
    }

    /// Pause beginnt mit oder nach dem Ende bzw. liegt ganz vor dem Start → keine Pause.
    @Test func emptyPausesAreDropped() {
        #expect(pauses([(80, .infinity)], end: 80).isEmpty)
        #expect(pauses([(90, 100)], end: 80).isEmpty)
        #expect(pauses([(-10, -1)], end: 80).isEmpty)
        #expect(pauses([], end: 80).isEmpty)
    }

    /// Zeitzuordnung: Bewegungs-Sekunden (Aggregator, ab Workout-Start) und Pausen-Sekunden (ab Workout-Start, nach
    /// außen gerundet) treffen sich – eine Ruhephase in der Pause landet nie als „Niedrigbewegung“ in der Auswertung,
    /// auch nicht in den angebrochenen Randsekunden.
    @Test func pauseSecondsAlignWithMotionSeconds() throws {
        let sensorStart = 1000.0
        var aggregator = MotionAggregator(rate: 4, start: sensorStart)
        for index in 0..<480 {
            let offset = Double(index) / 4
            let resting = offset >= 60.5 && offset < 90.2
            aggregator.add(MotionSample(time: sensorStart + offset, acceleration: [resting ? 0.05 : 1, 0, 0], rotation: .zero))
        }
        var recording = MotionRecording(id: UUID(), mode: .motion, start: workoutStart, end: workoutStart.addingTimeInterval(120))
        recording.motion = aggregator.finish()
        let unknown = try #require(SensorValidation.metrics(recording))

        recording.pauses = pauses([(60.5, 90.2)], end: 120)
        let known = try #require(SensorValidation.metrics(recording))

        let unknownLow = try #require(unknown.lowMotionShare)
        #expect(recording.pauses == [.init(start: 60, end: 91)])
        #expect(unknown.activeSeconds == 120 && abs(unknownLow - 29.0 / 120) < 1e-12)
        #expect(known.activeSeconds == 89 && known.pausedSeconds == 31)
        #expect(known.lowMotionShare == 0)
    }
}
