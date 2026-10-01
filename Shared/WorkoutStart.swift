import Foundation

/// Start-Countdown 3 → 2 → 1 → START vor einem Workout (Phase 9.9, E42). Während des Countdowns gibt es noch KEIN
/// Workout: keine HealthKit-Session, kein GPS, keine Timeline – Abbrechen hinterlässt nichts. Ein Tipp startet sofort.
/// Reiner Werttyp (testbar); der Timer der Watch fragt nur `tick`.
nonisolated struct StartCountdown: Equatable, Sendable {
    enum State: Equatable, Sendable {
        case counting, started, cancelled
    }

    enum Stage: Equatable, Sendable {
        /// 3, 2, 1
        case count(Int)
        case go
    }

    static let steps = 3

    let begin: Date
    private(set) var state = State.counting

    init(begin: Date) {
        self.begin = begin
    }

    /// Anzeige zum Zeitpunkt: je Sekunde eine Zahl, danach START.
    func stage(at now: Date) -> Stage {
        let elapsed = max(0, now.timeIntervalSince(begin))
        let remaining = Self.steps - Int(elapsed.rounded(.down))
        return remaining > 0 && state == .counting ? .count(remaining) : .go
    }

    /// Timer-Tick: true genau einmal – wenn der Countdown abgelaufen ist und noch niemand gestartet/abgebrochen hat.
    mutating func tick(at now: Date) -> Bool {
        guard state == .counting, now.timeIntervalSince(begin) >= Double(Self.steps) else { return false }
        state = .started
        return true
    }

    /// Tipp während des Countdowns: sofort starten. true genau einmal (danach zählt kein Tick mehr).
    mutating func startNow() -> Bool {
        guard state == .counting else { return false }
        state = .started
        return true
    }

    /// Abbrechen ist nur vor dem Start möglich – danach gilt der normale, bestätigte Stop-Flow.
    mutating func cancel() -> Bool {
        guard state == .counting else { return false }
        state = .cancelled
        return true
    }
}

/// Fehlstart-Regel (E42): Endet ein Workout mit weniger aktiver Dauer (ohne Pausen) als `minimumDuration`, wird es
/// verworfen – kein Workout in Health, keine RPE-Abfrage, keine Belastung, keine Historie. 10 s: kürzer ist kein
/// Training, sondern ein versehentlicher Start; ab 10 s bleibt jede bewusst kurze Einheit erhalten.
nonisolated enum WorkoutLifecycle {
    enum Outcome: Equatable, Sendable {
        case save, discard
    }

    static let minimumDuration: TimeInterval = 10

    static func outcome(activeDuration: TimeInterval) -> Outcome {
        activeDuration.isFinite && activeDuration >= minimumDuration ? .save : .discard
    }
}
