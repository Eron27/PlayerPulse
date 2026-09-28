import Foundation

/// Ein Workout aus der kompletten Apple-Health-Historie (PlayerPulse, Apple-Watch-Apps, andere Apps) – nur gelesen.
nonisolated struct HistoricalWorkout: Equatable, Identifiable {
    enum Sport: String, CaseIterable {
        case football, running, other

        var title: String {
            switch self {
            case .football: "Fußball"
            case .running: "Laufen"
            case .other: "Sonstiges"
            }
        }
    }

    /// Bevorzugung bei Duplikaten: kleiner = besser.
    enum Source: Int, Comparable {
        case playerPulse = 0, appleWatch = 1, other = 2

        static func < (lhs: Source, rhs: Source) -> Bool { lhs.rawValue < rhs.rawValue }

        var title: String {
            switch self {
            case .playerPulse: "PlayerPulse"
            case .appleWatch: "Apple Watch"
            case .other: "andere App"
            }
        }

        /// Aus Apple Health löschen darf PlayerPulse nur, was es selbst erstellt hat – alles andere nur ausblenden.
        var canDelete: Bool { self == .playerPulse }
    }

    static let durationRange: ClosedRange<TimeInterval> = 5 * 60 ... 6 * 3600
    static let distanceRange = 0.0...100_000
    static let energyRange = 0.0...5000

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
    let source: Source

    var end: Date { start.addingTimeInterval(duration) }

    /// nil bei unplausibler Dauer (Fehlstart, vergessenes Beenden); unplausible Distanz/Energie werden nil – nie korrigiert.
    init?(id: UUID = UUID(), start: Date, duration: TimeInterval, sport: Sport, activityName: String, isIndoor: Bool = false,
          distance: Double? = nil, energy: Double? = nil, source: Source) {
        guard duration.isFinite, Self.durationRange.contains(duration) else { return nil }
        self.id = id
        self.start = start
        self.duration = duration
        self.sport = sport
        self.activityName = activityName
        self.isIndoor = isIndoor
        self.distance = distance.flatMap { Self.distanceRange.contains($0) ? $0 : nil }
        self.energy = energy.flatMap { Self.energyRange.contains($0) ? $0 : nil }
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

    var recovery: RecoveryData {
        RecoveryData(sleepHours: sleepHours, restingHR: restingHR, hrv: hrv, vo2max: vo2max.last)
    }

    var isEmpty: Bool {
        workouts.isEmpty && sleepHours.isEmpty && restingHR.isEmpty && hrv.isEmpty && vo2max.isEmpty && exerciseMinutes.isEmpty
    }

    /// Ohne ausgeblendete Workouts – sie zählen in PlayerPulse nirgends, bleiben aber in Apple Health.
    func excluding(_ hidden: Set<UUID>) -> HealthHistory {
        guard !hidden.isEmpty else { return self }
        var copy = self
        copy.workouts = workouts.filter { !hidden.contains($0.id) }
        return copy
    }

    /// Spiele ohne Watch (E20) als Workouts ergänzen – für Trainingsminuten und Basislinie. Nur mit Dauer inkl. Aufwärmen,
    /// ab Anstoß (Aufwärmbeginn unbekannt). Dieselbe Regel wie die Bereitschaft: überschneidet ein Workout
    /// Aufwärmen … Abpfiff, ist es dasselbe Spiel und das Workout zählt.
    func including(_ matches: [MatchRecord]) -> HealthHistory {
        let manual = matches.map(\.sanitized).filter { match in
            let window = DateInterval(start: match.date.addingTimeInterval(-Readiness.warmupBeforeKickoff),
                                      duration: Readiness.warmupBeforeKickoff + Readiness.manualMatchDuration)
            return match.workoutID == nil && !workouts.contains { window.intersects(DateInterval(start: $0.start, end: $0.end)) }
        }.compactMap { match in
            match.sessionMinutes.flatMap {
                HistoricalWorkout(id: match.id, start: match.date, duration: Double($0) * 60, sport: .football,
                                  activityName: "Spiel (ohne Uhr)", source: .other)
            }
        }
        var copy = self
        copy.workouts = (workouts + manual).sorted { $0.start < $1.start }
        return copy
    }

    /// Ausschnitt für die Bereitschaft (rechnet 8× pro Anzeige): Tageswerte der letzten `days` Tage, Workouts derselben Zeit
    /// plus das älteste Workout überhaupt – so bleibt die Länge der Belastungshistorie (historyDays) unverändert.
    func recent(days: Int = 50, now: Date = .now, calendar: Calendar = Calendar(identifier: .iso8601)) -> HealthHistory {
        let cutoff = calendar.date(byAdding: .day, value: -days, to: calendar.startOfDay(for: now)) ?? now
        func trim(_ values: [DayValue]) -> [DayValue] { values.filter { $0.date >= cutoff } }
        var copy = self
        copy.sleepHours = trim(sleepHours)
        copy.restingHR = trim(restingHR)
        copy.hrv = trim(hrv)
        copy.exerciseMinutes = trim(exerciseMinutes)
        copy.vo2max = vo2max.last.map { [$0] } ?? []
        let recentWorkouts = workouts.filter { $0.start >= cutoff }
        let oldest = workouts.min { $0.start < $1.start }
        copy.workouts = (oldest.map { recentWorkouts.contains($0) ? [] : [$0] } ?? []) + recentWorkouts
        return copy
    }
}
