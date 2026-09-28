import HealthKit
import Observation

@Observable
final class WorkoutManager: NSObject {
    static let shared = WorkoutManager()

    enum Phase {
        case idle, starting, running
        /// Workout ist gespeichert, jetzt fragt die Uhr nach der eigenen Einschätzung (RPE).
        case rating(Summary)
        case summary(Summary)
    }

    struct Summary {
        /// HealthKit-UUID des gespeicherten Workouts – Verbindung zur RPE-Bewertung.
        let workoutID: UUID?
        let startDate: Date
        let type: SessionType
        let duration: TimeInterval
        let distance: Double // m
        let energy: Double // kcal
        let averageHR: Double?
        let maxHR: Double?
        /// nil = keine HF-Messung.
        let load: Double?
        var rpe: Int?

        var averageSpeed: Double { duration > 0 ? distance / duration * 3.6 : 0 } // km/h
    }

    private(set) var phase = Phase.idle
    private(set) var sessionType = SessionType.training
    private(set) var heartRate: Double = 0
    private(set) var energy: Double = 0
    private(set) var distance: Double = 0
    private(set) var load: Double = 0
    var errorMessage: String?

    private(set) var builder: HKLiveWorkoutBuilder?
    private let healthStore = HKHealthStore()
    private var session: HKWorkoutSession?
    private let route = RouteRecorder()
    private var samples: [TrainingLoad.Sample] = []
    private var maxHR = TrainingLoad.maxHR(age: nil)

    func start(_ type: SessionType) async {
        guard case .idle = phase else { return }
        phase = .starting
        sessionType = type
        UserDefaults.standard.set(type.rawValue, forKey: PlayerPulseMetadata.sessionType)
        heartRate = 0; energy = 0; distance = 0; load = 0; samples = []
        do {
            try await HealthAccess.requestIfNeeded(healthStore)
            maxHR = TrainingLoad.maxHR(age: age())
            let configuration = HKWorkoutConfiguration()
            configuration.activityType = .soccer
            configuration.locationType = .outdoor
            let session = try HKWorkoutSession(healthStore: healthStore, configuration: configuration)
            attach(session)
            let start = Date()
            session.startActivity(with: start)
            try await builder?.beginCollection(at: start)
            // Schon jetzt am Workout speichern: übersteht einen App-Absturz (recover liest sie zurück).
            try await builder?.addMetadata(SessionMetadata(type: type).healthKitMetadata)
            if let builder { route.start(for: builder, at: start) }
            phase = .running
        } catch {
            errorMessage = error.localizedDescription
            route.stop()
            session?.end()
            session = nil
            builder = nil
            phase = .idle
        }
    }

    func end() {
        session?.end()
    }

    func reset() {
        phase = .idle
    }

    /// Bewertung (oder Überspringen mit nil) → über den Ausgang ans iPhone → Zusammenfassung.
    func rate(_ rpe: Int?) {
        guard case .rating(var summary) = phase else { return }
        if let rpe, let workoutID = summary.workoutID,
           let feedback = TrainingFeedback(workoutID: workoutID, rpe: rpe, date: summary.startDate, type: summary.type) {
            FeedbackOutbox.shared.send(feedback)
            summary.rpe = rpe
        }
        phase = .summary(summary)
    }

    /// Wird nach einem Absturz der App mitten im Training vom System aufgerufen.
    func recover() async {
        do {
            guard let session = try await healthStore.recoverActiveWorkoutSession() else { return }
            maxHR = TrainingLoad.maxHR(age: age())
            attach(session)
            // Primär aus dem wiederhergestellten Workout; lokal gemerkte Art als Rückfall (auf dem Gerät noch unbestätigt).
            let stored = builder?.metadata[PlayerPulseMetadata.sessionType] as? String
                ?? UserDefaults.standard.string(forKey: PlayerPulseMetadata.sessionType)
            sessionType = stored.flatMap(SessionType.init(rawValue:)) ?? .training
            // Route weiterführen: seriesBuilder liefert vermutlich die bestehende Route (auf dem Gerät prüfen).
            if let builder { route.start(for: builder, at: .now) }
            phase = .running
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func attach(_ session: HKWorkoutSession) {
        let builder = session.associatedWorkoutBuilder()
        builder.dataSource = HKLiveWorkoutDataSource(healthStore: healthStore, workoutConfiguration: session.workoutConfiguration)
        session.delegate = self
        builder.delegate = self
        self.session = session
        self.builder = builder
    }

    private func age() -> Int? {
        let calendar = Calendar(identifier: .gregorian)
        guard let components = try? healthStore.dateOfBirthComponents(),
              let birth = calendar.date(from: components) else { return nil }
        return calendar.dateComponents([.year], from: birth, to: .now).year
    }

    private func record(_ sample: TrainingLoad.Sample?, energy: Double?, distance: Double?) {
        // Nur Live-Anzeige: pro Callback kommt nur der letzte HF-Wert an. Der finale Wert entsteht in finish(at:).
        if let sample, sample.date > (samples.last?.date ?? .distantPast) {
            samples.append(sample)
            heartRate = sample.bpm
            load = TrainingLoad.edwards(samples, maxHR: maxHR)
        }
        if let energy { self.energy = energy }
        if let distance { self.distance = distance }
    }

    private func finish(at date: Date) async {
        guard let builder else { return }
        route.stop()
        do {
            try await builder.endCollection(at: date)
            var stored: [TrainingLoad.Sample] = []
            if let start = builder.startDate {
                stored = await heartRateSamples(from: start, to: date) ?? []
            }
            if !stored.isEmpty {
                load = TrainingLoad.edwards(stored, maxHR: maxHR)
            }
            // Ganz ohne HF-Messung keine Belastung schreiben: nil statt 0, damit „nicht gemessen“ erkennbar bleibt.
            let finalLoad = stored.isEmpty && samples.isEmpty ? nil : load.rounded()
            try await builder.addMetadata(SessionMetadata(type: sessionType, load: finalLoad).healthKitMetadata)
            let workout = try await builder.finishWorkout()
            let hr = builder.statistics(for: HKQuantityType(.heartRate))
            let summary = Summary(
                workoutID: workout?.uuid,
                startDate: builder.startDate ?? date,
                type: sessionType,
                duration: builder.elapsedTime,
                distance: distance,
                energy: energy,
                averageHR: hr?.averageQuantity()?.doubleValue(for: .bpm),
                maxHR: hr?.maximumQuantity()?.doubleValue(for: .bpm),
                load: finalLoad
            )
            // Ohne Workout-ID ließe sich eine Bewertung nicht zuordnen – dann direkt zur Zusammenfassung.
            phase = summary.workoutID == nil ? .summary(summary) : .rating(summary)
        } catch {
            errorMessage = "Training konnte nicht gespeichert werden: \(error.localizedDescription)"
            phase = .idle
        }
        session = nil
        self.builder = nil
    }

    /// Alle HF-Werte der Einheit aus Apple Health – vollständig auch nach gebündelten Callbacks oder recover().
    private func heartRateSamples(from start: Date, to end: Date) async -> [TrainingLoad.Sample]? {
        let query = HKSampleQueryDescriptor(
            predicates: [.quantitySample(type: HKQuantityType(.heartRate), predicate: HKQuery.predicateForSamples(withStart: start, end: end))],
            sortDescriptors: [SortDescriptor(\.startDate)]
        )
        return try? await query.result(for: healthStore).map {
            TrainingLoad.Sample(date: $0.startDate, bpm: $0.quantity.doubleValue(for: .bpm))
        }
    }
}

extension WorkoutManager: HKWorkoutSessionDelegate {
    nonisolated func workoutSession(_ session: HKWorkoutSession, didChangeTo toState: HKWorkoutSessionState, from fromState: HKWorkoutSessionState, date: Date) {
        guard toState == .ended else { return }
        Task { @MainActor in await finish(at: date) }
    }

    nonisolated func workoutSession(_ session: HKWorkoutSession, didFailWithError error: Error) {
        let message = error.localizedDescription
        Task { @MainActor in errorMessage = message }
    }
}

extension WorkoutManager: HKLiveWorkoutBuilderDelegate {
    nonisolated func workoutBuilderDidCollectEvent(_ workoutBuilder: HKLiveWorkoutBuilder) {}

    nonisolated func workoutBuilder(_ workoutBuilder: HKLiveWorkoutBuilder, didCollectDataOf collectedTypes: Set<HKSampleType>) {
        let hr = workoutBuilder.statistics(for: HKQuantityType(.heartRate))
        let sample = hr.flatMap { stats in
            stats.mostRecentQuantity().map { TrainingLoad.Sample(date: stats.mostRecentQuantityDateInterval()?.start ?? .now, bpm: $0.doubleValue(for: .bpm)) }
        }
        let energy = workoutBuilder.statistics(for: HKQuantityType(.activeEnergyBurned))?.sumQuantity()?.doubleValue(for: .kilocalorie())
        let distance = workoutBuilder.statistics(for: HKQuantityType(.distanceWalkingRunning))?.sumQuantity()?.doubleValue(for: .meter())
        Task { @MainActor in record(sample, energy: energy, distance: distance) }
    }
}
