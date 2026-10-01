import Foundation
import Testing
@testable import PlayerPulse

// Phase 9.9 (E42): Start-Countdown 3-2-1 und Fehlstart-Regel (Shared, hier im iOS-Ziel mitkompiliert).
// Der WorkoutManager der Watch fragt nur `stage`/`tick`/`startNow`/`cancel` und `WorkoutLifecycle.outcome` – die
// HealthKit-Teile (elapsedTime, discardWorkout) sind nur am Gerät prüfbar.

private let t0 = Date(timeIntervalSinceReferenceDate: 815_000_000)

private func at(_ seconds: TimeInterval) -> Date { t0.addingTimeInterval(seconds) }

/// Timer der Watch (alle 0,1 s) von `from` bis `to`: Zeitpunkte, zu denen `tick` true lieferte.
private func runTimer(_ countdown: inout StartCountdown, from: TimeInterval = 0, to: TimeInterval) -> [TimeInterval] {
    stride(from: from, through: to, by: 0.1).filter { countdown.tick(at: at($0)) }
}

struct StartCountdownTests {
    /// Je Sekunde eine Zahl: [0,1) → 3, [1,2) → 2, [2,3) → 1, ab 3 → START.
    @Test func stagesPerSecond() {
        let countdown = StartCountdown(begin: t0)
        let expected: [(TimeInterval, StartCountdown.Stage)] = [
            (0, .count(3)), (0.5, .count(3)), (0.999, .count(3)),
            (1, .count(2)), (1.999, .count(2)),
            (2, .count(1)), (2.999, .count(1)),
            (3, .go), (3.5, .go), (60, .go),
        ]
        for (seconds, stage) in expected {
            #expect(countdown.stage(at: at(seconds)) == stage, "\(seconds) s")
        }
    }

    /// Uhr springt zurück (vor den Beginn): weiter 3, kein Start.
    @Test func clockBeforeBeginShowsThreeAndNeverStarts() {
        var countdown = StartCountdown(begin: t0)
        #expect(countdown.stage(at: at(-5)) == .count(3))
        do { let result = countdown.tick(at: at(-5)); #expect(!result) }
        #expect(countdown.state == .counting)
    }

    /// Vollständig 3-2-1: Der Timer startet genau einmal, frühestens bei 3 s.
    @Test func fullCountdownStartsExactlyOnce() throws {
        var countdown = StartCountdown(begin: t0)
        let starts = runTimer(&countdown, to: 10)
        #expect(starts.count == 1)
        let first = try #require(starts.first)
        #expect(first >= 3 && first < 3.1 + 1e-9)
        #expect(countdown.state == .started)
        #expect(countdown.stage(at: at(1)) == .go) // gestartet → keine Zahl mehr
    }

    /// Kurz vor 3 s noch kein Start, genau bei 3 s schon.
    @Test func tickBoundary() {
        var countdown = StartCountdown(begin: t0)
        do { let result = countdown.tick(at: at(2.999)); #expect(!result) }
        do { let result = countdown.tick(at: at(3)); #expect(result) }
        do { let result = countdown.tick(at: at(3)); #expect(!result) }
        do { let result = countdown.tick(at: at(100)); #expect(!result) }
    }

    /// Sofortstart bei 3, 2 und 1: einmal true, danach weder Tick noch zweiter Tipp startet erneut (kein Doppelstart).
    @Test(arguments: [0.2, 1.5, 2.5] as [TimeInterval])
    func startNowDuringCountdown(seconds: TimeInterval) {
        var countdown = StartCountdown(begin: t0)
        do { let result = runTimer(&countdown, to: seconds).isEmpty; #expect(result) }
        #expect(countdown.stage(at: at(seconds)) != .go)
        do { let result = countdown.startNow(); #expect(result) }
        #expect(countdown.state == .started)
        do { let result = countdown.startNow(); #expect(!result) }
        do { let result = runTimer(&countdown, from: seconds, to: 10).isEmpty; #expect(result) }
        #expect(countdown.stage(at: at(seconds)) == .go)
        do { let result = countdown.cancel(); #expect(!result) } // nach dem Start nur noch der normale, bestätigte Stop-Flow
        #expect(countdown.state == .started)
    }

    /// Tipp, nachdem der Timer schon gestartet hat: kein zweiter Start.
    @Test func startNowAfterTimerStartIsIgnored() {
        var countdown = StartCountdown(begin: t0)
        do { let result = countdown.tick(at: at(3.05)); #expect(result) }
        do { let result = countdown.startNow(); #expect(!result) }
    }

    /// Abbruch während 3, 2 oder 1: nichts startet mehr – weder Timer noch Tipp; ein zweites Abbrechen ändert nichts.
    @Test(arguments: [0.0, 1.2, 2.9] as [TimeInterval])
    func cancelDuringCountdown(seconds: TimeInterval) {
        var countdown = StartCountdown(begin: t0)
        do { let result = runTimer(&countdown, to: seconds).isEmpty; #expect(result) }
        do { let result = countdown.cancel(); #expect(result) }
        #expect(countdown.state == .cancelled)
        do { let result = runTimer(&countdown, from: seconds, to: 10).isEmpty; #expect(result) }
        do { let result = countdown.startNow(); #expect(!result) }
        do { let result = countdown.cancel(); #expect(!result) }
        #expect(countdown.state == .cancelled)
    }

    /// Nach dem automatischen Start ist Abbrechen nicht mehr möglich.
    @Test func cancelAfterStartIsImpossible() {
        var countdown = StartCountdown(begin: t0)
        _ = runTimer(&countdown, to: 4)
        do { let result = countdown.cancel(); #expect(!result) }
        #expect(countdown.state == .started)
    }

    @Test func stepsAreThree() {
        #expect(StartCountdown.steps == 3)
        #expect(StartCountdown(begin: t0).state == .counting)
    }
}

// MARK: - Fehlstart-Regel

struct WorkoutLifecycleTests {
    @Test func minimumIsTenSeconds() {
        #expect(WorkoutLifecycle.minimumDuration == 10)
    }

    /// Versehentlicher Start: 1–4 s und 5–9,99 s → verwerfen.
    @Test(arguments: [0.0, 0.5, 1, 2, 3, 4, 5, 6, 7, 8, 9, 9.5, 9.99, 9.999_999] as [TimeInterval])
    func shortWorkoutIsDiscarded(seconds: TimeInterval) {
        #expect(WorkoutLifecycle.outcome(activeDuration: seconds) == .discard)
    }

    /// Ab genau 10 s bleibt jede bewusst kurze Einheit erhalten.
    @Test(arguments: [10.0, 10.01, 11, 30, 60] as [TimeInterval])
    func atThresholdIsSaved(seconds: TimeInterval) {
        #expect(WorkoutLifecycle.outcome(activeDuration: seconds) == .save)
    }

    /// Echte Workouts werden weiterhin vollständig gespeichert: Training, Spiel, langer Turniertag.
    @Test(arguments: [5 * 60.0, 45 * 60, 90 * 60, 120 * 60, 6 * 3600, 12 * 3600] as [TimeInterval])
    func realWorkoutIsSaved(seconds: TimeInterval) {
        #expect(WorkoutLifecycle.outcome(activeDuration: seconds) == .save)
    }

    /// Ungültige Dauer (negativ, NaN, ∞) speichert nie.
    @Test func invalidDurationIsDiscarded() {
        for value in [-1, -.infinity, .infinity, .nan, -.nan] as [TimeInterval] {
            #expect(WorkoutLifecycle.outcome(activeDuration: value) == .discard, "\(value)")
        }
    }

    /// Pause → Fortsetzen → Beenden: Es zählt die aktive Dauer ohne Pausen (wie `builder.elapsedTime(at:)`).
    /// Hier aus Start, Ende und Pausen-Ereignissen nachgebildet (`WorkoutPauses.intervals`, dieselbe Pausenlogik wie die Watch).
    @Test func pausesDoNotCount() {
        func outcome(end: TimeInterval, _ events: [(TimeInterval, Bool)]) -> WorkoutLifecycle.Outcome {
            let pauses = WorkoutPauses.intervals(events.map { (date: at($0.0), isPause: $0.1) }, end: at(end))
            let active = end - pauses.reduce(0) { $0 + $1.duration }
            return WorkoutLifecycle.outcome(activeDuration: active)
        }
        // 2 s aktiv, 60 s Pause, 2 s aktiv → 4 s aktiv → verwerfen, obwohl 64 s vergangen sind.
        #expect(outcome(end: 64, [(2, true), (62, false)]) == .discard)
        // In der Pause beendet: Pause läuft bis zum Ende → 4 s aktiv.
        #expect(outcome(end: 64, [(4, true)]) == .discard)
        // 30 s aktiv mit Pause dazwischen → speichern.
        #expect(outcome(end: 90, [(10, true), (70, false)]) == .save)
        // Genau 10 s aktiv um eine Pause herum → speichern.
        #expect(outcome(end: 70, [(5, true), (65, false)]) == .save)
    }
}
