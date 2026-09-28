import Foundation
@testable import PlayerPulse

// Phase 5.6 (E29): Alle Auswertungen rechnen nur noch mit `[ActivitySession]`. Die bestehenden Tests beschreiben ihre Fälle
// weiter in der Sprache der Quellen (PlayerPulse-Trainings, Bewertungen, Spiele ohne Uhr, Health-Historie). Diese Brücken
// setzen die Quellen genau wie die App über `ActivitySession.merge` zusammen – so läuft der merge in jedem dieser Tests mit,
// und die fachlichen Aussagen der Tests bleiben unverändert. Nur im Testziel; die App kennt diese Inits nicht mehr.

/// Wie Übersicht und Historie: jede Einheit genau einmal (PlayerPulse aus `trainings`, andere Workouts aus `history`).
/// PlayerPulse-Workouts in `history` fallen weg – in der App kommen sie live aus dem TrainingStore.
func merged(_ trainings: [Training] = [], ratings: [UUID: TrainingFeedback] = [:], matches: [MatchRecord] = [],
            history: [HistoricalWorkout] = [], hidden: Set<UUID> = []) -> [ActivitySession] {
    ActivitySession.merge(trainings: trainings, workouts: history, matches: matches, ratings: ratings, hidden: hidden)
}

extension LoadAnalysis {
    /// Früher `LoadAnalysis(trainings)`: HF-Belastung der PlayerPulse-Einheiten.
    init(_ trainings: [Training], now: Date = .now, calendar: Calendar = Calendar(identifier: .iso8601)) {
        self.init(sessions: merged(trainings), metric: .heartRate, now: now, calendar: calendar)
    }

    /// Früher `LoadAnalysis(sessionRPE:ratings:matches:)`: Session-RPE aus Einheiten und Spielen ohne Uhr.
    init(sessionRPE trainings: [Training], ratings: [UUID: TrainingFeedback], matches: [MatchRecord] = [],
         now: Date = .now, calendar: Calendar = Calendar(identifier: .iso8601)) {
        self.init(sessions: merged(trainings, ratings: ratings, matches: matches), metric: .sessionRPE, now: now, calendar: calendar)
    }
}

extension FootballLoad {
    init(trainings: [Training], ratings: [UUID: TrainingFeedback], matches: [MatchRecord], history: [HistoricalWorkout],
         now: Date = .now, calendar: Calendar = Calendar(identifier: .iso8601)) {
        self.init(sessions: merged(trainings, ratings: ratings, matches: matches, history: history), now: now, calendar: calendar)
    }
}

extension Readiness {
    init(trainings: [Training], ratings: [UUID: TrainingFeedback], health: RecoveryData, wellness: [WellnessEntry] = [],
         matches: [MatchRecord] = [], history: [HistoricalWorkout] = [],
         now: Date = .now, calendar: Calendar = Calendar(identifier: .iso8601)) {
        self.init(sessions: merged(trainings, ratings: ratings, matches: matches, history: history), health: health,
                  wellness: wellness, now: now, calendar: calendar)
    }
}

extension AthleteBaseline {
    /// Früher alles aus `HealthHistory`: Workouts → Einheiten, Tagesreihen bleiben `health`.
    init(history: HealthHistory, window: BaselineWindow, now: Date = .now, calendar: Calendar = Calendar(identifier: .iso8601)) {
        self.init(sessions: merged(history: history.workouts), health: history, window: window, now: now, calendar: calendar)
    }
}

extension WeekComparison {
    static func current(history: HealthHistory, now: Date = .now, calendar: Calendar = Calendar(identifier: .iso8601)) -> WeekComparison? {
        current(sessions: merged(history: history.workouts), now: now, calendar: calendar)
    }
}

extension WeekSummary {
    init(workouts: [HistoricalWorkout], now: Date = .now, calendar: Calendar = Calendar(identifier: .iso8601)) {
        self.init(sessions: merged(history: workouts), now: now, calendar: calendar)
    }
}

extension TrainingFeedback {
    /// Gültige Bewertung einer Einheit (Tests scheitern am Ergebnis, nicht am Aufbau).
    static func rating(_ id: UUID, _ rpe: Int, date: Date = .now, type: SessionType = .training, source: Source = .watch) -> TrainingFeedback {
        TrainingFeedback(workoutID: id, rpe: rpe, date: date, type: type, source: source)!
    }
}
