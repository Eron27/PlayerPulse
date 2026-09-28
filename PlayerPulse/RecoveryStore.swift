import HealthKit
import Observation
import OSLog

/// Liest Schlaf, Ruhepuls, HRV und Cardio-Fitness (VO₂max) aus Apple Health – nur am iPhone.
/// Ohne Freigabe oder ohne Daten bleiben die Listen leer; es wird nie etwas geschätzt.
@Observable
final class RecoveryStore {
    private(set) var data = RecoveryData()
    private(set) var isLoaded = false

    private let healthStore = HKHealthStore()

    func load() async {
        guard HKHealthStore.isHealthDataAvailable() else { return }
        do {
            // Ein Dialog für alles, was das iPhone nutzt – danach fragt TrainingStore nichts mehr nach.
            try await HealthAccess.requestIfNeeded(healthStore, scope: HealthAccess.phone)
            let calendar = Calendar(identifier: .iso8601)
            let recent = HKQuery.predicateForSamples(withStart: calendar.date(byAdding: .day, value: -60, to: .now), end: nil)
            let year = HKQuery.predicateForSamples(withStart: calendar.date(byAdding: .year, value: -1, to: .now), end: nil)

            let sleep = try await HKSampleQueryDescriptor(
                predicates: [.categorySample(type: HKCategoryType(.sleepAnalysis), predicate: recent)],
                sortDescriptors: []
            ).result(for: healthStore)
                .filter { HKCategoryValueSleepAnalysis(rawValue: $0.value).map(HKCategoryValueSleepAnalysis.allAsleepValues.contains) ?? false }
                .map { DateInterval(start: $0.startDate, end: max($0.startDate, $0.endDate)) }

            let restingHR = try await quantities(.restingHeartRate, unit: .bpm, recent)
            let hrv = try await quantities(.heartRateVariabilitySDNN, unit: .secondUnit(with: .milli), recent)
            let vo2max = try await quantities(.vo2Max, unit: HKUnit(from: "ml/kg*min"), year)

            data = RecoveryData(
                sleepHours: HealthCleaning.sleepNights(sleep, calendar: calendar),
                restingHR: HealthCleaning.dailyMeans(restingHR, valid: HealthCleaning.restingHRRange, calendar: calendar),
                hrv: HealthCleaning.dailyMeans(hrv, valid: HealthCleaning.hrvRange, calendar: calendar),
                vo2max: HealthCleaning.dailyMeans(vo2max, valid: HealthCleaning.vo2maxRange, calendar: calendar).last
            )
        } catch {
            Log.health.error("Erholungsdaten nicht lesbar: \(error.localizedDescription, privacy: .public)")
        }
        isLoaded = true
    }

    private func quantities(_ identifier: HKQuantityTypeIdentifier, unit: HKUnit, _ predicate: NSPredicate) async throws -> [(date: Date, value: Double)] {
        try await HKSampleQueryDescriptor(
            predicates: [.quantitySample(type: HKQuantityType(identifier), predicate: predicate)],
            sortDescriptors: []
        ).result(for: healthStore).map { (date: $0.startDate, value: $0.quantity.doubleValue(for: unit)) }
    }
}
