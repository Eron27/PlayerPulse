import HealthKit
import Observation

@Observable
final class TrainingStore {
    /// Neueste zuerst.
    private(set) var trainings: [Training] = []
    private(set) var isLoaded = false
    private(set) var errorMessage: String?

    private let healthStore = HKHealthStore()
    private var authorization: Task<Void, Error>?

    /// Liest alle PlayerPulse-Fußballeinheiten aus Apple Health und bleibt danach aktiv:
    /// neue Workouts (z. B. frisch von der Watch synchronisiert) und Löschungen kommen automatisch an.
    func observe() async {
        guard HKHealthStore.isHealthDataAvailable() else {
            errorMessage = String(localized: "Apple Health ist auf diesem Gerät nicht verfügbar.")
            return
        }
        errorMessage = nil
        do {
            try await authorize()
            // PlayerPulse-Workout: seit Phase 3.5 immer mit Art, davor immer mit Belastung. Ohne HF-Messung fehlt die Belastung.
            let predicate = NSCompoundPredicate(andPredicateWithSubpredicates: [
                HKQuery.predicateForWorkouts(with: .soccer),
                NSCompoundPredicate(orPredicateWithSubpredicates: [
                    HKQuery.predicateForObjects(withMetadataKey: PlayerPulseMetadata.sessionType),
                    HKQuery.predicateForObjects(withMetadataKey: PlayerPulseMetadata.load),
                ]),
            ])
            let query = HKAnchoredObjectQueryDescriptor(predicates: [.workout(predicate)], anchor: nil)
            var byID: [UUID: Training] = [:]
            for try await result in query.results(for: healthStore) {
                for workout in result.addedSamples { byID[workout.uuid] = Training(workout) }
                for deleted in result.deletedObjects { byID[deleted.uuid] = nil }
                trainings = byID.values.sorted { $0.date > $1.date }
                isLoaded = true
            }
        } catch {
            // Abgebrochen heißt: App ging in den Hintergrund, observe() startet beim nächsten Aktivieren neu.
            // Ein verspäteter Fehler des alten Tasks darf die Anzeige des neuen nicht blockieren.
            if !Task.isCancelled { errorMessage = error.localizedDescription }
        }
    }

    enum DeletionError: LocalizedError {
        case notOwn

        var errorDescription: String? { String(localized: "Nur Einheiten, die PlayerPulse aufgezeichnet hat, können gelöscht werden.") }
    }

    /// Löscht eine PlayerPulse-Einheit aus Apple Health: Workout + GPS-Route, danach die eigene Bewertung und Timeline.
    /// Herzfrequenz- und Energiewerte bleiben als Health-Messwerte erhalten. Fremde Workouts lehnt schon diese Prüfung ab
    /// (HealthKit selbst ebenfalls) – die werden nur ausgeblendet. Die Liste aktualisiert sich über observe().
    func delete(_ id: UUID) async throws {
        let found = try await HKSampleQueryDescriptor(predicates: [.workout(HKQuery.predicateForObject(with: id))], sortDescriptors: [])
            .result(for: healthStore)
        guard let workout = found.first else { return } // schon gelöscht
        guard PlayerPulseMetadata.isPlayerPulse(workout.metadata) else { throw DeletionError.notOwn }
        let routes = try await HKSampleQueryDescriptor(
            predicates: [.workoutRoute(HKQuery.predicateForObjects(from: workout))], sortDescriptors: []
        ).result(for: healthStore)
        // In einem Aufruf: Lehnt Health ab, bleibt alles unangetastet – nie eine unsichtbare Route ohne Workout.
        try await healthStore.delete([workout] + routes)
        FeedbackStore.shared.delete(id)
        MatchTimelineStore.shared.delete(id)
        if PitchStore.shared.assignments[id] != nil { PitchStore.shared.assign(id, to: nil) }
    }

    /// Höchstens eine laufende Anfrage: Startet observe() neu, während der Dialog offen ist, wartet es auf dieselbe.
    private func authorize() async throws {
        let request = authorization ?? Task { try await HealthAccess.requestIfNeeded(healthStore) }
        authorization = request
        do {
            try await request.value
        } catch {
            authorization = nil
            throw error
        }
    }
}
