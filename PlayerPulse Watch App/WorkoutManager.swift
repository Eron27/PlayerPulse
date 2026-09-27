import HealthKit
import Observation

@Observable
final class WorkoutManager: NSObject {
    static let shared = WorkoutManager()

    enum Phase {
        case idle, starting, running
        case summary(Summary)
    }

    struct Summary {
        let title: String
        let duration: TimeInterval
        let distance: Double // m
        let energy: Double // kcal
        let averageHR: Double?
        let maxHR: Double?
        let load: Double

        var averageSpeed: Double { duration > 0 ? distance / duration * 3.6 : 0 } // km/h
    }

    enum MetadataKey {
        static let title = "PlayerPulseTitle"
        static let load = "PlayerPulseLoad"
    }

    private(set) var phase = Phase.idle
    private(set) var heartRate: Double = 0
    private(set) var energy: Double = 0
    private(set) var distance: Double = 0
    private(set) var load: Double = 0
    var errorMessage: String?

    private(set) var builder: HKLiveWorkoutBuilder?
    private let healthStore = HKHealthStore()
    private var session: HKWorkoutSession?
    private var samples: [TrainingLoad.Sample] = []
    private var maxHR = TrainingLoad.maxHR(age: nil)

    func start() async {
        guard case .idle = phase else { return }
        phase = .starting
        heartRate = 0; energy = 0; distance = 0; load = 0; samples = []
        do {
            try await requestAuthorization()
            maxHR = TrainingLoad.maxHR(age: age())
            let configuration = HKWorkoutConfiguration()
            configuration.activityType = .soccer
            configuration.locationType = .outdoor
            let session = try HKWorkoutSession(healthStore: healthStore, configuration: configuration)
            attach(session)
            let start = Date()
            session.startActivity(with: start)
            try await builder?.beginCollection(at: start)
            phase = .running
        } catch {
            errorMessage = error.localizedDescription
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

    /// Wird nach einem Absturz der App mitten im Training vom System aufgerufen.
    func recover() async {
        do {
            guard let session = try await healthStore.recoverActiveWorkoutSession() else { return }
            maxHR = TrainingLoad.maxHR(age: age())
            attach(session)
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

    private func requestAuthorization() async throws {
        let quantities: Set<HKSampleType> = [
            HKQuantityType(.heartRate),
            HKQuantityType(.activeEnergyBurned),
            HKQuantityType(.distanceWalkingRunning),
        ]
        try await healthStore.requestAuthorization(
            toShare: quantities.union([HKObjectType.workoutType()]),
            read: Set<HKObjectType>(quantities).union([HKCharacteristicType(.dateOfBirth)])
        )
    }

    private func age() -> Int? {
        guard let components = try? healthStore.dateOfBirthComponents(),
              let birth = Calendar.current.date(from: components) else { return nil }
        return Calendar.current.dateComponents([.year], from: birth, to: .now).year
    }

    private func record(_ sample: TrainingLoad.Sample?, energy: Double?, distance: Double?) {
        // ponytail: nach recover() fehlen die HF-Werte vor dem Absturz → Belastung zu niedrig.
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
        do {
            try await builder.endCollection(at: date)
            let title = Self.title(for: builder.startDate ?? date)
            try await builder.addMetadata([MetadataKey.title: title, MetadataKey.load: load.rounded()])
            _ = try await builder.finishWorkout()
            let hr = builder.statistics(for: HKQuantityType(.heartRate))
            phase = .summary(Summary(
                title: title,
                duration: builder.elapsedTime,
                distance: distance,
                energy: energy,
                averageHR: hr?.averageQuantity()?.doubleValue(for: .bpm),
                maxHR: hr?.maximumQuantity()?.doubleValue(for: .bpm),
                load: load.rounded()
            ))
        } catch {
            errorMessage = "Training konnte nicht gespeichert werden: \(error.localizedDescription)"
            phase = .idle
        }
        session = nil
        self.builder = nil
    }

    static func title(for date: Date) -> String {
        date.formatted(Date.FormatStyle(locale: Locale(identifier: "de_DE")).weekday(.wide)) + "straining"
    }
}

extension HKUnit {
    nonisolated static let bpm = HKUnit.count().unitDivided(by: .minute())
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
