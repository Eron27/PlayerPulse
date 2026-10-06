import CoreLocation
import HealthKit
import Observation
import OSLog

/// Persönliche Sprintbasis (E33). Speichert je Einheit nur die Höchstgeschwindigkeit (`speeds.json`) – ein verwerfbarer,
/// versionierter Cache, nie Quelle: Die Route bleibt in Apple Health. Sprintwerte hängen von der aktuellen Bestleistung
/// ab und werden deshalb bei Bedarf aus der Route gerechnet (`latest`).
@Observable
final class SprintStore {
    struct Entry: Codable, Equatable {
        let workoutID: UUID
        /// `SpeedCleaning.version` der Berechnung – ältere werden neu gerechnet.
        let version: Int
        /// m/s; nil = keine GPS-Geschwindigkeit in dieser Einheit (nie geschätzt).
        let maxSpeed: Double?
        let date: Date
        /// m, Median der Positionsgenauigkeit der Route – GPS-Qualität für die Performance-Auswertung (E39). Neu in
        /// Phase 8 (nur angehängt): Ältere Einträge mit Geschwindigkeit, aber ohne diesen Wert werden einmal nachgerechnet.
        var medianAccuracy: Double? = nil
        /// m/s, Sprintbasis (`SpeedAnalysis.sprintBase`, E62) – neu ab Version 5, nur angehängt; nil = kein gehaltenes Tempo.
        var sprintBase: Double? = nil
    }

    struct Best: Equatable {
        /// m/s – angezeigte Bestgeschwindigkeit (höchster bestätigter Punkt).
        let speed: Double
        /// m/s – höchstes gehaltenes Tempo über alle Einheiten; daraus die Sprintschwelle (E62). nil = noch keins.
        var sprintBase: Double? = nil
        let sessionID: UUID
        let date: Date
        /// Fußball-Einheiten mit GPS-Geschwindigkeit – unter `minimumSessions` ist die Basis vorläufig.
        let sessions: Int

        var isProvisional: Bool { sessions < SprintStore.minimumSessions }
    }

    static let shared = SprintStore()
    /// Routen je Block – nach jedem Block wird gespeichert, ein Abbruch verliert nichts.
    /// ponytail: ganze Routen lesen; bei sehr vielen Einheiten eine Hintergrundverarbeitung.
    static let batchSize = 10
    /// Unter so vielen GPS-Einheiten ist die Bestgeschwindigkeit „vorläufig“ (wie E25).
    static let minimumSessions = 3
    /// Die Route kann nach dem Workout nachkommen: „keine GPS-Daten“ erst nach einem Tag dauerhaft merken.
    static let noRouteGracePeriod: TimeInterval = 24 * 3600

    private(set) var entries: [UUID: Entry] = [:]
    /// Auswertung der neuesten Fußball-Einheit mit GPS-Geschwindigkeit (nicht gespeichert).
    private(set) var latest: SprintReport?
    @ObservationIgnored private let file: JSONFile
    @ObservationIgnored private let read: (UUID) async throws -> [SpeedSample]
    @ObservationIgnored private var canPersist = true
    @ObservationIgnored private var unsaved = false

    init(fileURL: URL = .applicationSupportDirectory.appending(path: "speeds.json"),
         read: @escaping (UUID) async throws -> [SpeedSample] = RouteReader.samples) {
        file = JSONFile(url: fileURL)
        self.read = read
        load()
    }

    /// Bestgeschwindigkeit über die übergebenen Fußball-Einheiten (sichtbar, aus merge) – ausgeblendete zählen nicht,
    /// Werte einer älteren Algorithmus-Version auch nicht (bis sie neu gerechnet sind).
    func best(sessions: [ActivitySession]) -> Best? {
        let measured = sessions.filter(\.kind.isFootball).compactMap { session -> (speed: Double, session: ActivitySession)? in
            guard let id = session.workoutID, let speed = current(id)?.maxSpeed else { return nil }
            return (speed, session)
        }
        let base = measured.compactMap { $0.session.workoutID.flatMap { current($0)?.sprintBase } }.max()
        return measured.max { $0.speed < $1.speed }.map {
            Best(speed: $0.speed, sprintBase: base, sessionID: $0.session.id, date: $0.session.start, sessions: measured.count)
        }
    }

    /// Alle fehlenden Höchstgeschwindigkeiten nachrechnen (neueste zuerst, in Blöcken mit Speichern dazwischen) und die
    /// neueste Einheit mit GPS auswerten. Wird bei jeder Änderung der Einheiten neu gestartet (auch späte Timeline) –
    /// ein abgebrochener Lauf endet nach dem laufenden Lesen, Gerechnetes bleibt gespeichert.
    func update(sessions: [ActivitySession], now: Date = .now) async {
        let football = sessions.filter { $0.kind.isFootball && $0.workoutID != nil }
        // Nur die Samples der neuesten Einheit mit GPS behalten (für `latest`) – nicht alle Routen im Speicher.
        var newest: (id: UUID, samples: [SpeedSample])?
        var changed = false
        let missing = Array(football.filter { needsUpdate($0.workoutID!) }.reversed())
        for start in stride(from: 0, to: missing.count, by: Self.batchSize) {
            for session in missing[start..<min(start + Self.batchSize, missing.count)] {
                guard let id = session.workoutID else { continue }
                do {
                    let samples = try await read(id)
                    let analysis = SpeedAnalysis(samples: samples)
                    let maxSpeed = analysis.maxSpeed
                    if maxSpeed == nil, now.timeIntervalSince(session.start) < Self.noRouteGracePeriod { continue }
                    entries[id] = Entry(workoutID: id, version: SpeedCleaning.version, maxSpeed: maxSpeed, date: session.start,
                                        medianAccuracy: DeviceCheck.RouteStats(samples: samples).medianAccuracy,
                                        sprintBase: analysis.sprintBase)
                    changed = true
                    if newest == nil, maxSpeed != nil { newest = (id, samples) }
                } catch {
                    // Nicht merken (z. B. iPhone gesperrt) – beim nächsten Mal erneut.
                    Log.health.error("Route nicht lesbar: \(error.localizedDescription, privacy: .public)")
                }
                if Task.isCancelled { break }
            }
            if changed { save() }
            if Task.isCancelled { return }
        }

        guard let best = best(sessions: football),
              let last = football.last(where: { $0.workoutID.flatMap { current($0)?.maxSpeed } != nil }),
              let id = last.workoutID else {
            latest = nil
            return
        }
        guard latest?.session != last || latest?.best != best.speed || latest?.sprintBase != best.sprintBase else { return }
        let samples: [SpeedSample]
        if let newest, newest.id == id {
            samples = newest.samples
        } else {
            do {
                samples = try await read(id)
            } catch {
                return
            }
        }
        guard !Task.isCancelled else { return }
        latest = SprintReport(session: last, samples: samples, best: best.speed, sprintBase: best.sprintBase)
    }

    /// Cache-Eintrag der aktuellen Algorithmus-Version; ältere gelten als fehlend.
    func current(_ workoutID: UUID) -> Entry? {
        entries[workoutID].flatMap { $0.version == SpeedCleaning.version ? $0 : nil }
    }

    /// Fehlt, veraltet – oder mit Geschwindigkeit, aber noch ohne GPS-Genauigkeit (Einträge vor Phase 8).
    private func needsUpdate(_ workoutID: UUID) -> Bool {
        guard let entry = current(workoutID) else { return true }
        return entry.maxSpeed != nil && entry.medianAccuracy == nil
    }

    /// Beim Aktivieren: gesperrte Datei nachladen, ungesicherte Änderungen schreiben.
    func flush() {
        guard unsaved || !canPersist else { return }
        load()
        if unsaved { save() }
    }

    private func save() {
        if !canPersist { load() }
        unsaved = !(canPersist && file.write(entries.values.sorted { $0.date < $1.date }))
    }

    /// Datei unter den Speicher mischen: im Speicher Berechnetes ist aktueller.
    private func load() {
        switch file.read([Entry].self) {
        case .unreadable:
            canPersist = false
        case .loaded(let stored):
            canPersist = true
            entries = Dictionary(stored.map { ($0.workoutID, $0) }, uniquingKeysWith: { _, last in last }).merging(entries) { _, current in current }
        case .missing, .corrupt:
            canPersist = true
        }
    }
}

/// Liest die GPS-Route eines Workouts aus Apple Health (Berechtigung besteht schon: Workout-Routen, E13/E15).
nonisolated enum RouteReader {
    private static let healthStore = HKHealthStore()

    /// Alle Routenpunkte als Geschwindigkeits-Samples; [] ohne Route. Wirft, wenn Health nicht lesbar ist.
    /// Abseits des Main Threads: eine 2-h-Route hat ~7000 Punkte.
    @concurrent static func samples(workoutID: UUID) async throws -> [SpeedSample] {
        try await locations(workoutID: workoutID).map {
            SpeedSample(date: $0.timestamp, speed: $0.speed, speedAccuracy: $0.speedAccuracy, horizontalAccuracy: $0.horizontalAccuracy)
        }
    }

    /// Routenpunkte ohne Pausen (auch Positionen – für den Vergleich im Gerätetest). In der Pause zeichnet GPS weiter; diese
    /// Punkte fallen hier für ALLE Auswertungen weg (Sprints, Bestwert, Details, Gerätetest, Heatmap).
    @concurrent static func locations(workoutID: UUID) async throws -> [CLLocation] {
        try await route(workoutID: workoutID)?.locations ?? []
    }

    /// Gespeicherte Route mit den Pausen und dem tatsächlichen Beginn/Ende des Workouts (für die GPS-Abdeckung).
    struct StoredRoute: Sendable {
        let locations: [CLLocation]
        let pauses: [DateInterval]
        let start: Date
        let end: Date
    }

    /// nil = Workout nicht (mehr) in Health; Route ohne Punkte = leere `locations`.
    @concurrent static func route(workoutID: UUID) async throws -> StoredRoute? {
        let workouts = try await HKSampleQueryDescriptor(
            predicates: [.workout(HKQuery.predicateForObject(with: workoutID))], sortDescriptors: []
        ).result(for: healthStore)
        guard let workout = workouts.first else { return nil }
        let routes = try await HKSampleQueryDescriptor(
            predicates: [.workoutRoute(HKQuery.predicateForObjects(from: workout))], sortDescriptors: []
        ).result(for: healthStore)
        var locations: [CLLocation] = []
        for route in routes {
            for try await location in HKWorkoutRouteQueryDescriptor(route).results(for: healthStore) {
                locations.append(location)
            }
        }
        let pauses = WorkoutPauses.intervals((workout.workoutEvents ?? []).compactMap { event in
            switch event.type {
            case .pause: (date: event.dateInterval.start, isPause: true)
            case .resume: (date: event.dateInterval.start, isPause: false)
            default: nil
            }
        }, end: workout.endDate)
        return StoredRoute(locations: locations.filter { !WorkoutPauses.isPaused($0.timestamp, in: pauses) }, pauses: pauses,
                           start: workout.startDate, end: workout.endDate)
    }
}
