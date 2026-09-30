import Foundation
import Testing
@testable import PlayerPulse

// Phase 8 (E39): `SprintStore.Entry.medianAccuracy` – GPS-Qualität je Einheit für die Performance-Auswertung. Nur angehängt:
// Einträge vor Phase 8 (mit Geschwindigkeit, ohne Genauigkeit) werden genau einmal nachgerechnet, solche ohne Geschwindigkeit nie.

private let now = Date(timeIntervalSinceReferenceDate: 815_000_000)

/// Routen je Workout; zählt jeden Lesezugriff.
@MainActor
private final class Routes {
    var samples: [UUID: [SpeedSample]] = [:]
    var failing = false
    private(set) var reads: [UUID] = []

    func read(_ id: UUID) throws -> [SpeedSample] {
        reads.append(id)
        if failing { throw CocoaError(.fileReadNoPermission) }
        return samples[id] ?? []
    }
}

@MainActor
final class SprintAccuracyTests {
    private let directory = FileManager.default.temporaryDirectory.appending(path: "SprintAccuracyTests-\(UUID().uuidString)")
    private var fileURL: URL { directory.appending(path: "speeds.json") }
    private let routes = Routes()

    deinit {
        try? FileManager.default.removeItem(at: directory)
    }

    private func makeStore() -> SprintStore {
        SprintStore(fileURL: fileURL, read: { [routes] id in try routes.read(id) })
    }

    private func stored() -> [SprintStore.Entry]? {
        guard case .loaded(let entries) = JSONFile(url: fileURL).read([SprintStore.Entry].self) else { return nil }
        return entries
    }

    /// Fußball-Einheit vor 3 Tagen mit Route: Spitze 8 m/s, Genauigkeiten 3…12 m (Median 6 m) plus ein ungültiger Punkt (−1).
    private func session() -> ActivitySession {
        let id = UUID()
        let start = now.addingTimeInterval(-3 * 86400)
        let points: [(speed: Double, accuracy: Double)] = [(3, 3), (6, 12), (8, 4), (8, 8), (8, 6), (6, 5), (3, 7), (2, -1)]
        routes.samples[id] = points.enumerated().map {
            SpeedSample(date: start.addingTimeInterval(600 + Double($0.offset)), speed: $0.element.speed, speedAccuracy: 0.3,
                        horizontalAccuracy: $0.element.accuracy)
        }
        return ActivitySession(id: id, source: .playerPulse, kind: .teamTraining, start: start, duration: 5400, title: "Training",
                               isIndoor: false, distance: nil, energy: nil, heartRate: nil, hasRoute: nil, rating: nil, football: nil,
                               workoutID: id, matchID: nil, timeline: nil)
    }

    /// Eintrag im Format vor Phase 8 (ohne Schlüssel `medianAccuracy`) in die Datei schreiben.
    private func writeLegacy(_ session: ActivitySession, maxSpeed: Double?) throws {
        let entry = SprintStore.Entry(workoutID: session.workoutID!, version: SpeedCleaning.version, maxSpeed: maxSpeed, date: session.start)
        let data = try JSONEncoder().encode([entry])
        #expect(!String(decoding: data, as: UTF8.self).contains("medianAccuracy"))
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try data.write(to: fileURL)
    }

    /// Neuer Eintrag: Median der gültigen Positionsgenauigkeiten der Route, gespeichert und nach Neustart wieder da.
    @Test func newEntryStoresMedianAccuracyOfRoute() async throws {
        let session = session()
        let store = makeStore()
        await store.update(sessions: [session], now: now)
        let entry = try #require(store.current(session.workoutID!))
        #expect(entry.maxSpeed == 8)
        #expect(entry.medianAccuracy == 6)
        #expect(stored() == [entry])
        #expect(makeStore().entries[session.workoutID!] == entry)
    }

    /// Alter Eintrag mit Geschwindigkeit, ohne Genauigkeit: wird tolerant gelesen, genau einmal nachgerechnet und gespeichert.
    @Test func legacyEntryWithSpeedIsRecomputedOnce() async throws {
        let session = session()
        try writeLegacy(session, maxSpeed: 8)
        let store = makeStore()
        #expect(store.current(session.workoutID!)?.maxSpeed == 8)
        #expect(store.current(session.workoutID!)?.medianAccuracy == nil)

        await store.update(sessions: [session], now: now)
        #expect(routes.reads == [session.workoutID!]) // Nachrechnen liefert auch die Samples für `latest`
        #expect(store.current(session.workoutID!)?.medianAccuracy == 6)
        #expect(store.current(session.workoutID!)?.maxSpeed == 8)
        #expect(stored()?.map(\.medianAccuracy) == [6])

        await store.update(sessions: [session], now: now)
        #expect(routes.reads.count == 1)
        let relaunched = makeStore()
        await relaunched.update(sessions: [session], now: now)
        #expect(routes.reads.count == 2) // nur `latest` nach dem Neustart, kein erneutes Nachrechnen
        #expect(relaunched.current(session.workoutID!)?.medianAccuracy == 6)
    }

    /// Alter Eintrag ohne Geschwindigkeit („keine GPS-Daten“): nie nachrechnen – es gibt nichts zu bewerten.
    @Test func legacyEntryWithoutSpeedIsNotRecomputed() async throws {
        let session = session()
        try writeLegacy(session, maxSpeed: nil)
        let store = makeStore()
        await store.update(sessions: [session], now: now)
        #expect(routes.reads.isEmpty)
        #expect(store.current(session.workoutID!)?.maxSpeed == nil)
        #expect(store.current(session.workoutID!)?.medianAccuracy == nil)
    }

    /// Performance-Eingaben: nur Sprints mit GPS-Median ≤ Grenze; alte Einträge ohne Genauigkeit erst nach dem Nachrechnen.
    @Test func performanceUsesOnlyAccurateSprints() throws {
        let good = session(), poor = session(), legacy = session()
        let accuracies: [(ActivitySession, Double?)] = [(good, 6), (poor, RouteQuality.limitedAccuracy + 1), (legacy, nil)]
        let entries = accuracies.map { session, accuracy in
            SprintStore.Entry(workoutID: session.workoutID!, version: SpeedCleaning.version, maxSpeed: 8, date: session.start,
                              medianAccuracy: accuracy)
        }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try JSONEncoder().encode(entries).write(to: fileURL)
        let inputs = PerformanceInputs.make(sessions: [good, poor, legacy], vo2max: [],
                                            restingHR: [DayValue(date: now, value: 55)], sprints: makeStore())
        #expect(inputs.topSpeeds == [TimedValue(date: good.start, value: 8)])
        #expect(inputs.training.count == 3)
        #expect(inputs.wornDays == [now])
    }

    /// Nachrechnen scheitert (iPhone gesperrt): alter Wert bleibt nutzbar, beim nächsten Lauf wird nachgerechnet.
    @Test func failedRecomputeKeepsLegacySpeed() async throws {
        let session = session()
        try writeLegacy(session, maxSpeed: 8)
        routes.failing = true
        let store = makeStore()
        await store.update(sessions: [session], now: now)
        #expect(store.current(session.workoutID!)?.maxSpeed == 8)
        #expect(store.current(session.workoutID!)?.medianAccuracy == nil)
        #expect(store.best(sessions: [session])?.speed == 8)

        routes.failing = false
        await store.update(sessions: [session], now: now)
        #expect(store.current(session.workoutID!)?.medianAccuracy == 6)
    }
}
