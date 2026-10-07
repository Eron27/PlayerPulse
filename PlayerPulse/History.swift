import Foundation

/// Ein Workout aus der kompletten Apple-Health-Historie (PlayerPulse, Apple-Watch-Apps, andere Apps) – nur gelesen.
nonisolated struct HistoricalWorkout: Equatable, Identifiable {
    enum Sport: String, CaseIterable {
        case football, running, other

        var title: String {
            switch self {
            case .football: String(localized: "Fußball")
            case .running: String(localized: "Laufen")
            case .other: String(localized: "Sonstiges")
            }
        }
    }

    /// Bevorzugung bei Duplikaten: kleiner = besser.
    enum Source: Int, Comparable {
        case playerPulse = 0, appleWatch = 1, other = 2

        static func < (lhs: Source, rhs: Source) -> Bool { lhs.rawValue < rhs.rawValue }
    }

    static let durationRange: ClosedRange<TimeInterval> = 5 * 60 ... 6 * 3600
    static let distanceRange = 0.0...100_000
    static let energyRange = 0.0...5000
    static let heartRateRange = 30.0...250

    let id: UUID
    let start: Date
    let duration: TimeInterval
    let sport: Sport
    /// z. B. „Fußball“, „Laufen (drinnen)“, „Radfahren“.
    let activityName: String
    let isIndoor: Bool
    /// m, nil wenn nicht gemessen oder unplausibel.
    let distance: Double?
    /// kcal, nil wenn nicht gemessen oder unplausibel.
    let energy: Double?
    /// bpm aus den Workout-Statistiken, nil wenn nicht gemessen oder unplausibel.
    let averageHR: Double?
    let maxHR: Double?
    let source: Source

    var end: Date { start.addingTimeInterval(duration) }

    /// nil bei unplausibler Dauer (Fehlstart, vergessenes Beenden); unplausible Distanz/Energie werden nil – nie korrigiert.
    init?(id: UUID = UUID(), start: Date, duration: TimeInterval, sport: Sport, activityName: String, isIndoor: Bool = false,
          distance: Double? = nil, energy: Double? = nil, averageHR: Double? = nil, maxHR: Double? = nil, source: Source) {
        guard duration.isFinite, Self.durationRange.contains(duration) else { return nil }
        self.id = id
        self.start = start
        self.duration = duration
        self.sport = sport
        self.activityName = activityName
        self.isIndoor = isIndoor
        self.distance = distance.flatMap { Self.distanceRange.contains($0) ? $0 : nil }
        self.energy = energy.flatMap { Self.energyRange.contains($0) ? $0 : nil }
        self.averageHR = averageHR.flatMap { Self.heartRateRange.contains($0) ? $0 : nil }
        self.maxHR = maxHR.flatMap { Self.heartRateRange.contains($0) ? $0 : nil }
        self.source = source
    }
}

/// Dieselbe Einheit aus mehreren Quellen (z. B. PlayerPulse + Workout-App, Watch + importierende App) nur einmal zählen.
nonisolated enum WorkoutDeduplication {
    /// Anteil der kürzeren Dauer, ab dem zwei Workouts dieselbe Einheit sind.
    static let minimumOverlap = 0.5

    /// Behalten wird die bevorzugte Quelle (PlayerPulse > Apple Watch > andere), bei Gleichstand die längere. Nach Start sortiert.
    static func deduplicated(_ workouts: [HistoricalWorkout]) -> [HistoricalWorkout] {
        var kept: [HistoricalWorkout] = []
        for workout in workouts.sorted(by: { ($0.source, -$0.duration) < ($1.source, -$1.duration) })
        where !kept.contains(where: { overlaps($0, workout) }) {
            kept.append(workout)
        }
        return kept.sorted { $0.start < $1.start }
    }

    static func overlaps(_ a: HistoricalWorkout, _ b: HistoricalWorkout) -> Bool {
        let overlap = min(a.end, b.end).timeIntervalSince(max(a.start, b.start))
        let shorter = min(a.duration, b.duration)
        return shorter > 0 && overlap / shorter >= minimumOverlap
    }
}

/// Health-Wert mit Herkunft – für „Apple Watch bevorzugen“.
nonisolated struct SourcedInterval {
    let interval: DateInterval
    let isWatch: Bool
}

nonisolated struct SourcedValue {
    let date: Date
    let value: Double
    let isWatch: Bool
}

nonisolated extension HealthCleaning {
    /// Pro Aufwachtag nur Apple-Watch-Schlaf, falls vorhanden (andere Apps messen anders), sonst alle Quellen – dann vereinigen.
    static func sleepNights(sourced samples: [SourcedInterval], calendar: Calendar) -> [DayValue] {
        let nights = Dictionary(grouping: samples) { calendar.startOfDay(for: $0.interval.end.addingTimeInterval(nightShift)) }
        return sleepNights(nights.values.flatMap(preferringWatch).map(\.interval), calendar: calendar)
    }

    /// Zeitraum, in dem Watch-Werte vorhanden sein müssen, damit die ganze Reihe nur Watch-Werte nutzt.
    static let sourceDecisionDays = 30

    /// Quelle PRO REIHE statt pro Tag: Andere Ringe/Uhren schreiben oft anders berechnete Werte in denselben Typ
    /// (z. B. RMSSD als „HRV“) – ein täglicher Wechsel würde Veränderungen vortäuschen. Gibt es in den letzten 30 Tagen
    /// gültige Watch-Werte, zählt nur die Watch (ganze Reihe), sonst alle gültigen Werte. Dann Tagesmittel.
    static func dailyMeans(sourced samples: [SourcedValue], valid: ClosedRange<Double>, calendar: Calendar, now: Date = .now) -> [DayValue] {
        let validSamples = samples.filter { valid.contains($0.value) }
        let cutoff = now.addingTimeInterval(-Double(sourceDecisionDays) * 86_400)
        let watchRecently = validSamples.contains { $0.isWatch && $0.date >= cutoff && $0.date <= now }
        let chosen = watchRecently ? validSamples.filter(\.isWatch) : validSamples
        return dailyMeans(chosen.map { (date: $0.date, value: $0.value) }, valid: valid, calendar: calendar)
    }

    private static func preferringWatch(_ day: [SourcedInterval]) -> [SourcedInterval] {
        day.contains(where: \.isWatch) ? day.filter(\.isWatch) : day
    }
}

/// Die komplette gelesene Apple-Health-Historie, bereinigt. Wird nie gespeichert – Apple Health bleibt die Quelle (E1).
nonisolated struct HealthHistory {
    /// Bereinigt und dedupliziert, alle relevanten Sportarten, nach Start sortiert.
    var workouts: [HistoricalWorkout] = []
    var sleepHours: [DayValue] = []
    var restingHR: [DayValue] = []
    var hrv: [DayValue] = []
    var vo2max: [DayValue] = []
    /// Trainingsminuten pro Tag laut Apple Health (grüner Ring).
    var exerciseMinutes: [DayValue] = []
    /// Profilwerte aus Health (E35) – haben Vorrang vor dem manuellen Profil; nil = nicht in Health oder nicht freigegeben.
    var birthDate: Date?
    /// cm bzw. kg, jüngste Messung.
    var height: Reference<Double>?
    var weight: Reference<Double>?

    var recovery: RecoveryData {
        RecoveryData(sleepHours: sleepHours, restingHR: restingHR, hrv: hrv, vo2max: vo2max.last)
    }

    var isEmpty: Bool {
        workouts.isEmpty && sleepHours.isEmpty && restingHR.isEmpty && hrv.isEmpty && vo2max.isEmpty && exerciseMinutes.isEmpty
    }

    /// Ausschnitt für die Tagesform (rechnet 8× pro Anzeige): nur die Tageswerte der letzten `days` Tage.
    /// Workouts bleiben unberührt – Einheiten kommen als `ActivitySession` (E29).
    func recent(days: Int = 50, now: Date = .now, calendar: Calendar = Calendar(identifier: .iso8601)) -> HealthHistory {
        let cutoff = calendar.date(byAdding: .day, value: -days, to: calendar.startOfDay(for: now)) ?? now
        func trim(_ values: [DayValue]) -> [DayValue] { values.filter { $0.date >= cutoff } }
        var copy = self
        copy.sleepHours = trim(sleepHours)
        copy.restingHR = trim(restingHR)
        copy.hrv = trim(hrv)
        copy.exerciseMinutes = trim(exerciseMinutes)
        copy.vo2max = vo2max.last.map { [$0] } ?? []
        return copy
    }
}
