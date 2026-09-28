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

/// Umfang der laufenden Kalenderwoche (Mo–So) aus ALLEN Einheiten – funktioniert ohne PlayerPulse-Einheit.
/// Pro Tag Minuten (neutraler Umfang, keine Belastung); Belastung und Status: siehe FootballLoad.
nonisolated struct WeekSummary {
    struct Day {
        let date: Date
        let minutes: Double
    }

    let sessions: Int
    let duration: TimeInterval
    /// Summe der gemessenen Distanzen; Workouts ohne Distanz zählen nicht (nie als 0 geschätzt).
    let distance: Double
    let days: [Day]

    /// Zeit nur aus bekannter Dauer, Distanz nur aus gemessener – nie geschätzt.
    init(sessions all: [ActivitySession], now: Date = .now, calendar: Calendar = Calendar(identifier: .iso8601)) {
        let start = calendar.dateInterval(of: .weekOfYear, for: now)!.start
        let end = calendar.date(byAdding: .weekOfYear, value: 1, to: start)!
        let current = all.filter { $0.start >= start && $0.start < end }

        sessions = current.count
        duration = current.compactMap(\.minutes).reduce(0, +) * 60
        distance = current.compactMap(\.distance).reduce(0, +)
        days = (0..<7).map { offset in
            let day = calendar.date(byAdding: .day, value: offset, to: start)!
            return Day(date: day, minutes: current.filter { calendar.isDate($0.start, inSameDayAs: day) }.compactMap(\.minutes).reduce(0, +))
        }
    }
}
