import HealthKit

/// Eine PlayerPulse-Einheit, gelesen aus einem HKWorkout.
nonisolated struct Training: Identifiable {
    let id: UUID
    let date: Date
    let duration: TimeInterval
    let distance: Double // m
    let energy: Double // kcal
    let averageHR: Double?
    let maxHR: Double?
    /// Art, Belastung und optionale Angaben aus den Workout-Metadaten.
    let session: SessionMetadata

    var type: SessionType { session.type }
    /// HF-basierte Belastung; nil ohne HF-Messung (z. B. Spiel ohne Uhr, externe Workouts).
    var load: Double? { session.load }
}

extension Training {
    nonisolated init(_ workout: HKWorkout) {
        let hr = workout.statistics(for: HKQuantityType(.heartRate))
        self.init(
            id: workout.uuid,
            date: workout.startDate,
            duration: workout.duration,
            distance: workout.statistics(for: HKQuantityType(.distanceWalkingRunning))?.sumQuantity()?.doubleValue(for: .meter()) ?? 0,
            energy: workout.statistics(for: HKQuantityType(.activeEnergyBurned))?.sumQuantity()?.doubleValue(for: .kilocalorie()) ?? 0,
            averageHR: hr?.averageQuantity()?.doubleValue(for: .bpm),
            maxHR: hr?.maximumQuantity()?.doubleValue(for: .bpm),
            session: SessionMetadata(healthKit: workout.metadata)
        )
    }
}

/// Kennzahlen der laufenden Kalenderwoche (Mo–So). Belastungsvergleich und Status: siehe LoadAnalysis.
nonisolated struct WeekSummary {
    struct Day {
        let date: Date
        let load: Double
    }

    let sessions: Int
    let duration: TimeInterval
    let distance: Double
    let days: [Day]

    init(_ trainings: [Training], now: Date = .now, calendar: Calendar = Calendar(identifier: .iso8601)) {
        let start = calendar.dateInterval(of: .weekOfYear, for: now)!.start
        let end = calendar.date(byAdding: .weekOfYear, value: 1, to: start)!
        let current = trainings.filter { $0.date >= start && $0.date < end }

        sessions = current.count
        duration = current.sum(\.duration)
        distance = current.sum(\.distance)
        days = (0..<7).map { offset in
            let day = calendar.date(byAdding: .day, value: offset, to: start)!
            return Day(date: day, load: current.filter { calendar.isDate($0.date, inSameDayAs: day) }.compactMap(\.load).reduce(0, +))
        }
    }
}

private extension Array where Element == Training {
    nonisolated func sum(_ value: KeyPath<Training, Double>) -> Double {
        reduce(0) { $0 + $1[keyPath: value] }
    }
}
