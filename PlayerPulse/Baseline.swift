import Foundation

nonisolated enum BaselineWindow: CaseIterable, Hashable {
    case days30, days90, months12, all

    var title: String {
        switch self {
        case .days30: String(localized: "30 T")
        case .days90: String(localized: "90 T")
        case .months12: String(localized: "12 M")
        case .all: String(localized: "Alle")
        }
    }

    /// Kalendertage inkl. heute; nil = komplette Historie.
    var days: Int? {
        switch self {
        case .days30: 30
        case .days90: 90
        case .months12: 365
        case .all: nil
        }
    }
}

/// „Was ist für diesen Spieler normal?“ – aus der Apple-Health-Historie, für ein Zeitfenster.
/// Nur Tage mit Daten zählen (fehlende Tage sind nie 0); Raten erst ab 14 Trainingstagen, Bereiche erst ab 7 Messtagen.
nonisolated struct AthleteBaseline {
    /// Mittel und üblicher Bereich (10.–90. Perzentil, nearest rank) über die Tage mit Daten.
    struct Range: Equatable {
        let mean: Double
        let low: Double
        let high: Double
        let days: Int
    }

    struct Month: Equatable {
        let month: Date
        let sessions: Int
        let minutes: Double
    }

    static let minimumTrainingDays = 14
    static let minimumRangeDays = 7

    /// nil = freier Zeitraum (E43).
    let window: BaselineWindow?
    /// Tage vom ersten Datenpunkt im Fenster bis heute (höchstens die Fensterlänge); 0 ohne Daten.
    let coveredDays: Int
    /// Tage vom ersten WORKOUT im Fenster bis heute – Basis der Raten, damit Zeit ohne Workout-Aufzeichnung nicht verwässert.
    let trainingDays: Int
    let sessions: Int
    let sessionsBySport: [HistoricalWorkout.Sport: Int]
    let sessionsPerWeek: Double?
    let minutesPerWeek: Double?
    let averageSessionMinutes: Double?
    /// Kalendermonate mit Einheiten, ältester zuerst.
    let months: [Month]
    let sleep: Range?
    let restingHR: Range?
    let hrv: Range?
    let exerciseMinutes: Range?
    let vo2maxLatest: DayValue?
    /// Mittel der letzten bis zu 3 minus Mittel der ersten bis zu 3 VO₂max-Werte (Einzelwerte sind Schätzrauschen);
    /// nil im 30-Tage-Fenster oder mit weniger als 2 Werten.
    let vo2maxChange: Double?

    /// `sessions` = alle Einheiten (ActivitySession.merge), `health` = Tagesreihen aus Apple Health.
    init(sessions all: [ActivitySession], health: HealthHistory, window: BaselineWindow,
         now: Date = .now, calendar: Calendar = Calendar(identifier: .iso8601)) {
        self.init(sessions: all, health: health, window: window, length: window.days, now: now, calendar: calendar)
    }

    /// Freier Zeitraum (E43): Kalendertage `start` … `end`, beide inklusive. Gerechnet wie ein Fenster, das am Ende-Tag
    /// endet – Daten danach zählen nicht.
    init(sessions all: [ActivitySession], health: HealthHistory, from first: Date, through last: Date,
         calendar: Calendar = Calendar(identifier: .iso8601)) {
        let start = min(first, last), end = max(first, last)
        let length = (calendar.dateComponents([.day], from: calendar.startOfDay(for: start), to: calendar.startOfDay(for: end)).day ?? 0) + 1
        self.init(sessions: all, health: health, window: nil, length: max(1, length), now: end, calendar: calendar)
    }

    private init(sessions all: [ActivitySession], health: HealthHistory, window: BaselineWindow?, length: Int?,
                 now: Date, calendar: Calendar) {
        let days = DayCounter(now: now, calendar: calendar)
        let inWindow = { (date: Date) -> Bool in
            guard let age = days.age(date) else { return false } // Zukunft zählt nie
            return length.map { age < $0 } ?? true
        }
        let workouts = all.filter { inWindow($0.start) }
        let series = [health.sleepHours, health.restingHR, health.hrv, health.exerciseMinutes, health.vo2max]
            .map { $0.filter { inWindow($0.date) && $0.value.isFinite } }
        let oldest = (workouts.map(\.start) + series.flatMap { $0.map(\.date) }).compactMap(days.age).max()

        self.window = window
        coveredDays = oldest.map { $0 + 1 } ?? 0
        trainingDays = workouts.compactMap { days.age($0.start) }.max().map { $0 + 1 } ?? 0
        sessions = workouts.count
        sessionsBySport = Dictionary(grouping: workouts, by: \.sport).mapValues(\.count)
        // Minuten nur aus bekannter Dauer (Spiel ohne Uhr ohne Dauer zählt als Einheit, nicht als 0 Minuten).
        let timed = workouts.compactMap(\.minutes)
        let totalMinutes = timed.reduce(0, +)
        let weeks = Double(trainingDays) / 7
        let enoughHistory = trainingDays >= Self.minimumTrainingDays
        sessionsPerWeek = enoughHistory ? Double(sessions) / weeks : nil
        minutesPerWeek = enoughHistory ? totalMinutes / weeks : nil
        averageSessionMinutes = timed.isEmpty ? nil : totalMinutes / Double(timed.count)
        months = Dictionary(grouping: workouts) { calendar.dateInterval(of: .month, for: $0.start)?.start ?? $0.start }
            .map { Month(month: $0.key, sessions: $0.value.count, minutes: $0.value.compactMap(\.minutes).reduce(0, +)) }
            .sorted { $0.month < $1.month }
        sleep = Self.range(series[0])
        restingHR = Self.range(series[1])
        hrv = Self.range(series[2])
        exerciseMinutes = Self.range(series[3])
        let vo2max = series[4].sorted { $0.date < $1.date }
        vo2maxLatest = vo2max.last
        let k = min(3, vo2max.count / 2)
        vo2maxChange = (length ?? .max) <= 30 || k == 0 ? nil
            : vo2max.suffix(k).map(\.value).reduce(0, +) / Double(k) - vo2max.prefix(k).map(\.value).reduce(0, +) / Double(k)
    }

    static func range(_ values: [DayValue]) -> Range? {
        let sorted = values.map(\.value).filter(\.isFinite).sorted()
        guard sorted.count >= minimumRangeDays else { return nil }
        func percentile(_ p: Double) -> Double { sorted[max(0, Int((p * Double(sorted.count)).rounded(.up)) - 1)] }
        return Range(mean: sorted.reduce(0, +) / Double(sorted.count), low: percentile(0.1), high: percentile(0.9), days: sorted.count)
    }

}

/// Letzte 7 Tage (rollierend) gegen den eigenen Durchschnitt – zurückhaltend formuliert, keine Bewertung „gut/schlecht“.
nonisolated struct WeekComparison: Equatable {
    enum Level {
        case above, usual, below
    }

    /// ±15 % gelten als üblich.
    static let tolerance = 0.15

    let minutes: Double
    let usual: Double

    var ratio: Double { minutes / usual }

    /// Angezeigte Abweichung in ganzen Prozent; die Stufe folgt daraus, damit „+15 %“ nie als „über“ erscheint.
    var percent: Int { Int((abs(ratio - 1) * 100).rounded()) }

    var level: Level {
        percent <= Int((Self.tolerance * 100).rounded()) ? .usual : ratio > 1 ? .above : .below
    }

    /// Trainingsminuten der letzten 7 Tage (alle Workouts) gegen die 90 Tage DAVOR – unabhängig vom gewählten Fenster,
    /// die aktuelle Woche verwässert ihren eigenen Vergleichswert nicht.
    static func current(sessions: [ActivitySession], now: Date = .now, calendar: Calendar = Calendar(identifier: .iso8601)) -> WeekComparison? {
        guard let weekAgo = calendar.date(byAdding: .day, value: -7, to: now),
              let usual = AthleteBaseline(sessions: sessions, health: HealthHistory(), window: .days90, now: weekAgo, calendar: calendar).minutesPerWeek,
              usual > 0 else { return nil }
        let days = DayCounter(now: now, calendar: calendar)
        let minutes = sessions.filter { days.age($0.start).map { $0 < 7 } ?? false }.compactMap(\.minutes).reduce(0, +)
        return WeekComparison(minutes: minutes, usual: usual)
    }

    /// „Trainingszeit“ statt „Belastung“: In PlayerPulse meint Belastung RPE oder HF (E4/E5), das hier ist reiner Umfang.
    var text: String {
        switch level {
        case .above: String(localized: "In den letzten 7 Tagen liegt deine Trainingszeit über deinem Durchschnitt (+\(percent) %).")
        case .below: String(localized: "In den letzten 7 Tagen liegt deine Trainingszeit unter deinem Durchschnitt (−\(percent) %).")
        case .usual: String(localized: "In den letzten 7 Tagen liegt deine Trainingszeit im üblichen Bereich.")
        }
    }
}
