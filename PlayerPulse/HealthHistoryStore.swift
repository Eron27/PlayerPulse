import HealthKit
import Observation
import OSLog

/// Liest die komplette verfügbare Apple-Health-Historie (nur iPhone): Workouts aller relevanten Sportarten, Schlaf, Ruhepuls,
/// HRV, VO₂max, Trainingsminuten. Nur gelesen und im Speicher gehalten – nichts wird kopiert, nichts geschätzt.
@Observable
final class HealthHistoryStore {
    private(set) var history = HealthHistory()
    private(set) var isLoaded = false
    /// Letztes Laden gescheitert (gesperrt, keine Freigabe) – Leerzustände dürfen dann nicht „keine Daten“ behaupten.
    private(set) var loadFailed = false
    /// Stand der Daten für „Gesundheit & Daten“.
    private(set) var lastLoaded: Date?

    /// ponytail: lädt bei jedem Aktivieren (höchstens stündlich, sofort bei Tageswechsel oder neuer Einheit) alles neu;
    /// Anker-Abfragen bzw. zweistufiges Laden, wenn das bei langer Historie messbar langsam wird.
    static let reloadInterval: TimeInterval = 3600

    @ObservationIgnored private var loadedAt: Date?
    /// Neuestes Workout in Health beim letzten Laden – ändert es sich (neues Workout einer anderen App, Löschung),
    /// wird sofort neu geladen statt erst nach einer Stunde.
    @ObservationIgnored private var newestWorkout: UUID?
    private let healthStore = HKHealthStore()

    /// Ein Dialog für alles, was das iPhone nutzt – vor allen Abfragen, damit parallele Abfragen nicht doppelt fragen.
    func authorize() async {
        guard HKHealthStore.isHealthDataAvailable() else { return }
        do {
            try await HealthAccess.requestIfNeeded(healthStore, scope: HealthAccess.phone)
        } catch {
            Log.health.error("Health-Freigabe fehlgeschlagen: \(error.localizedDescription, privacy: .public)")
        }
    }

    func load(force: Bool = false) async {
        guard HKHealthStore.isHealthDataAvailable() else { return }
        if !force, let loadedAt, Calendar.current.isDateInToday(loadedAt), Date.now.timeIntervalSince(loadedAt) < Self.reloadInterval,
           (try? await newestWorkoutID()) == newestWorkout { return }
        do {
            try await HealthAccess.requestIfNeeded(healthStore, scope: HealthAccess.phone)
            newestWorkout = try await newestWorkoutID()
            let calendar = Calendar(identifier: .iso8601)

            let sleep = try await HKSampleQueryDescriptor(
                predicates: [.categorySample(type: HKCategoryType(.sleepAnalysis))], sortDescriptors: []
            ).result(for: healthStore)
                .filter { HKCategoryValueSleepAnalysis(rawValue: $0.value).map(HKCategoryValueSleepAnalysis.allAsleepValues.contains) ?? false }
                .map { SourcedInterval(interval: DateInterval(start: $0.startDate, end: max($0.startDate, $0.endDate)), isWatch: Self.isWatch($0)) }
            let workouts = try await HKSampleQueryDescriptor(predicates: [.workout()], sortDescriptors: [])
                .result(for: healthStore)
                .compactMap(Self.historical)

            history = HealthHistory(
                workouts: WorkoutDeduplication.deduplicated(workouts),
                sleepHours: HealthCleaning.sleepNights(sourced: sleep, calendar: calendar),
                restingHR: HealthCleaning.dailyMeans(sourced: try await quantities(.restingHeartRate, unit: .bpm),
                                                     valid: HealthCleaning.restingHRRange, calendar: calendar),
                hrv: HealthCleaning.dailyMeans(sourced: try await quantities(.heartRateVariabilitySDNN, unit: .secondUnit(with: .milli)),
                                               valid: HealthCleaning.hrvRange, calendar: calendar),
                vo2max: HealthCleaning.dailyMeans(sourced: try await quantities(.vo2Max, unit: HKUnit(from: "ml/kg*min")),
                                                  valid: HealthCleaning.vo2maxRange, calendar: calendar),
                exerciseMinutes: try await dailySums(.appleExerciseTime, unit: .minute(), calendar: calendar),
                birthDate: (try? healthStore.dateOfBirthComponents()).flatMap(Calendar(identifier: .gregorian).date(from:)),
                height: try await latest(.height, unit: .meterUnit(with: .centi)),
                weight: try await latest(.bodyMass, unit: .gramUnit(with: .kilo))
            )
            loadedAt = .now
            lastLoaded = loadedAt
            loadFailed = false
        } catch {
            Log.health.error("Health-Historie nicht lesbar: \(error.localizedDescription, privacy: .public)")
            loadFailed = true
        }
        isLoaded = true
    }

    /// Apple Watch als Quelle – wird bei mehreren Quellen bevorzugt.
    nonisolated static func isWatch(_ sample: HKSample) -> Bool {
        sample.sourceRevision.productType?.hasPrefix("Watch") == true || sample.device?.model == "Watch"
    }

    /// Relevante Sportarten; alles andere (Gehen, Yoga, Mind & Body …) zählt nicht als Training.
    nonisolated static func kind(_ type: HKWorkoutActivityType) -> (HistoricalWorkout.Sport, String)? {
        switch type {
        case .soccer: (.football, String(localized: "Fußball"))
        case .running: (.running, String(localized: "Laufen"))
        case .cycling: (.other, String(localized: "Radfahren"))
        case .highIntensityIntervalTraining: (.other, "HIIT")
        case .functionalStrengthTraining, .traditionalStrengthTraining: (.other, String(localized: "Krafttraining"))
        case .crossTraining, .mixedCardio: (.other, String(localized: "Ausdauertraining"))
        case .swimming: (.other, String(localized: "Schwimmen"))
        case .rowing: (.other, String(localized: "Rudern"))
        case .elliptical: (.other, String(localized: "Crosstrainer"))
        case .hiking: (.other, String(localized: "Wandern"))
        case .tennis, .squash, .badminton, .basketball, .handball, .volleyball, .hockey: (.other, String(localized: "Ballsport"))
        default: nil
        }
    }

    nonisolated static func historical(_ workout: HKWorkout) -> HistoricalWorkout? {
        guard let (sport, name) = kind(workout.workoutActivityType) else { return nil }
        let metadata = workout.metadata ?? [:]
        let indoor = metadata[HKMetadataKeyIndoorWorkout] as? Bool ?? false
        let heartRate = workout.statistics(for: HKQuantityType(.heartRate))
        let distance = [HKQuantityType(.distanceWalkingRunning), HKQuantityType(.distanceCycling), HKQuantityType(.distanceSwimming)]
            .lazy.compactMap { workout.statistics(for: $0)?.sumQuantity()?.doubleValue(for: .meter()) }.first
        return HistoricalWorkout(
            id: workout.uuid,
            start: workout.startDate,
            duration: workout.duration,
            sport: sport,
            activityName: sport == .running && indoor ? String(localized: "Laufen (drinnen)") : name,
            isIndoor: indoor,
            distance: distance,
            energy: workout.statistics(for: HKQuantityType(.activeEnergyBurned))?.sumQuantity()?.doubleValue(for: .kilocalorie()),
            averageHR: heartRate?.averageQuantity()?.doubleValue(for: .bpm),
            maxHR: heartRate?.maximumQuantity()?.doubleValue(for: .bpm),
            source: PlayerPulseMetadata.isPlayerPulse(metadata) ? .playerPulse : isWatch(workout) ? .appleWatch : .other
        )
    }

    private func newestWorkoutID() async throws -> UUID? {
        try await HKSampleQueryDescriptor(predicates: [.workout()], sortDescriptors: [SortDescriptor(\.endDate, order: .reverse)], limit: 1)
            .result(for: healthStore).first?.uuid
    }

    private func quantities(_ identifier: HKQuantityTypeIdentifier, unit: HKUnit) async throws -> [SourcedValue] {
        try await HKSampleQueryDescriptor(predicates: [.quantitySample(type: HKQuantityType(identifier))], sortDescriptors: [])
            .result(for: healthStore)
            .map { SourcedValue(date: $0.startDate, value: $0.quantity.doubleValue(for: unit), isWatch: Self.isWatch($0)) }
    }

    /// Jüngste Messung mit Datum (Größe, Gewicht).
    private func latest(_ identifier: HKQuantityTypeIdentifier, unit: HKUnit) async throws -> Reference<Double>? {
        try await HKSampleQueryDescriptor(predicates: [.quantitySample(type: HKQuantityType(identifier))],
                                          sortDescriptors: [SortDescriptor(\.startDate, order: .reverse)], limit: 1)
            .result(for: healthStore).first
            .map { Reference(value: $0.quantity.doubleValue(for: unit), source: .health, date: $0.startDate) }
    }

    /// Tagessummen; Health führt die Quellen dabei nach seiner eigenen Priorität zusammen (Watch vor iPhone).
    private func dailySums(_ identifier: HKQuantityTypeIdentifier, unit: HKUnit, calendar: Calendar) async throws -> [DayValue] {
        let collection = try await HKStatisticsCollectionQueryDescriptor(
            predicate: .quantitySample(type: HKQuantityType(identifier)),
            options: .cumulativeSum,
            anchorDate: calendar.startOfDay(for: .now),
            intervalComponents: DateComponents(day: 1)
        ).result(for: healthStore)
        return collection.statistics().compactMap { statistics in
            statistics.sumQuantity().map { DayValue(date: calendar.startOfDay(for: statistics.startDate), value: $0.doubleValue(for: unit)) }
        }.filter { $0.value > 0 && $0.value <= 24 * 60 }
    }
}
