import Foundation
import Observation
import Testing
@testable import PlayerPulse_Watch_App

// Phase 11 (E46): Kerntests der Watch-Bedienung im Watch-Ziel – dieselben Shared-Typen, die der WorkoutManager nutzt
// (ausführlich in PlayerPulseTests/WorkoutControlsTests.swift). Dazu der Manager selbst, soweit ohne HealthKit-Session
// erreichbar: Bedienung außerhalb von .running und die Doppeltipp-Sperre des Countdowns.

private let t0 = Date(timeIntervalSinceReferenceDate: 815_000_000)

private func at(_ seconds: TimeInterval) -> Date { t0.addingTimeInterval(seconds) }

struct WatchWorkoutControlsTests {
    /// Pause sofort sichtbar, Doppeltipp innerhalb 3 s ignoriert, danach wieder möglich.
    @Test func pauseActsOnceUntilTimeout() {
        var controls = WorkoutControls()
        let first = controls.togglePause(at: at(0))
        let doubleTap = controls.togglePause(at: at(0.4))
        let late = controls.togglePause(at: at(2.99))
        #expect(first == .pause && doubleTap == nil && late == nil)
        #expect(controls.displayedPaused(at: at(2.99)))
        #expect(!controls.displayedPaused(at: at(3)))
        let again = controls.togglePause(at: at(3))
        #expect(again == .pause)
    }

    /// Haptik-Flag: angefordert → true (Haptik kam beim Tipp), vom System → false (Manager macht ihn spürbar).
    @Test func confirmReportsWhetherRequested() {
        var controls = WorkoutControls()
        _ = controls.togglePause(at: at(0))
        let requested = controls.confirm(paused: true)
        let foreign = controls.confirm(paused: false)
        #expect(requested && !foreign)
        #expect(!controls.isPaused)
    }

    /// Bestätigung nach Ablauf: bis dahin wieder der bestätigte Zustand, danach der neue – ohne zweite Haptik.
    @Test func lateConfirmation() {
        var controls = WorkoutControls()
        _ = controls.togglePause(at: at(0))
        #expect(controls.displayedPaused(at: at(1)) && !controls.displayedPaused(at: at(4)))
        let requested = controls.confirm(paused: true)
        #expect(requested && controls.displayedPaused(at: at(4)))
    }

    @Test func endExactlyOnceThenNoPause() {
        var controls = WorkoutControls()
        _ = controls.togglePause(at: at(0))
        let ends = [controls.requestEnd(), controls.requestEnd(), controls.requestEnd()]
        let toggle = controls.togglePause(at: at(10))
        #expect(ends == [.end, nil, nil] && toggle == nil)
        #expect(controls.pendingPause == nil)
    }
}

struct WatchFinishGateTests {
    @Test func savesOnlyOnce() {
        var gate = FinishGate()
        let results = (0..<3).map { _ in gate.begin() }
        #expect(results == [true, false, false])
    }
}

struct WatchFalseStartTests {
    @Test(arguments: [0, 0.5, 9.99] as [TimeInterval])
    func quickEndIsDiscarded(seconds: TimeInterval) {
        #expect(WorkoutLifecycle.outcome(activeDuration: seconds) == .discard)
    }

    @Test(arguments: [10, 45 * 60] as [TimeInterval])
    func tenSecondsAndMoreIsSaved(seconds: TimeInterval) {
        #expect(WorkoutLifecycle.outcome(activeDuration: seconds) == .save)
    }
}

struct WatchStartTapDelayTests {
    @Test func tapBeforeHalfSecondIsIgnored() {
        var countdown = StartCountdown(begin: t0)
        let early = countdown.startNow(at: at(0.49))
        #expect(!early && countdown.state == .counting)
    }

    /// Ab 0,5 s – also bei 3, 2 und 1 – startet ein Tipp genau einmal.
    @Test(arguments: [0.5, 1.5, 2.5] as [TimeInterval])
    func tapStartsOnce(seconds: TimeInterval) {
        var countdown = StartCountdown(begin: t0)
        let first = countdown.startNow(at: at(seconds))
        let second = countdown.startNow(at: at(seconds + 0.2))
        let timer = countdown.tick(at: at(3))
        #expect(first && !second && !timer)
    }
}

/// Phase 11.2: RPE-Sperre ab dem bestätigten Beenden (ausführlich in PlayerPulseTests).
struct WatchRatingLockTests {
    @Test func lockCountsFromEndNotFromAppearance() {
        #expect(RatingLock.remaining(endRequested: at(0), shown: at(0), now: at(0)) == RatingLock.duration)
        #expect(RatingLock.remaining(endRequested: at(0), shown: at(2), now: at(2)) == 0)
        #expect(RatingLock.remaining(endRequested: nil, shown: at(2), now: at(2)) == RatingLock.duration)
    }
}

/// Phase 11.3: der ganze Ablauf über die reinen Typen, die der WorkoutManager nutzt – je Schritt genau ein Tipp.
/// (HealthKit selbst ist im Simulator ohne Freigabe nicht testbar; Gerätetest-Checkliste in ARCHITECTURE.md.)
struct WatchFlowScenarioTests {
    @Test func countdownStartEndSaveRateEachOnce() {
        // Start: Tipp in den Countdown startet sofort, der Timer startet danach nicht noch einmal.
        var countdown = StartCountdown(begin: at(0))
        let tap = countdown.startNow(at: at(1))
        let timer = countdown.tick(at: at(3))
        #expect(tap && !timer)
        // Beenden: ein bestätigter Tipp; zweiter Dialog/Doppeltipp/Testende laufen ins Leere, Pause danach gesperrt.
        var controls = WorkoutControls()
        let ends = [controls.requestEnd(), controls.requestEnd()]
        let pause = controls.togglePause(at: at(600))
        #expect(ends == [.end, nil] && pause == nil)
        // Speichern: Delegate „beendet“ und Wächter – nur der erste Abschluss speichert.
        var gate = FinishGate()
        let saves = [gate.begin(), gate.begin()]
        #expect(saves == [true, false])
        #expect(WorkoutLifecycle.outcome(activeDuration: 45 * 60) == .save)
        // Bewertung nach 1,5 s Speichern: sofort bereit, der erste Tipp zählt.
        #expect(RatingLock.remaining(endRequested: at(600), shown: at(601.5), now: at(601.5)) == 0)
    }

    /// Fehlstart bleibt verworfen – unabhängig von Countdown und Sofortstart.
    @Test func falseStartStillDiscarded() {
        var countdown = StartCountdown(begin: at(0))
        let started = countdown.startNow(at: at(0.6))
        var controls = WorkoutControls()
        let end = controls.requestEnd()
        #expect(started && end == .end)
        #expect(WorkoutLifecycle.outcome(activeDuration: 9.9) == .discard)
    }
}

// MARK: - WorkoutManager ohne HealthKit-Session

@MainActor
private func isIdle(_ phase: WorkoutManager.Phase) -> Bool {
    if case .idle = phase { true } else { false }
}

@MainActor
private func isCountdown(_ phase: WorkoutManager.Phase) -> Bool {
    if case .countdown = phase { true } else { false }
}

@MainActor
struct WatchWorkoutManagerControlsTests {
    @Test func freshManagerHasCleanControls() {
        let manager = WorkoutManager()
        #expect(manager.controls == WorkoutControls())
        #expect(!manager.finishGate.started)
        #expect(!manager.displayedPaused)
        #expect(manager.notice == nil)
        #expect(manager.endRequestedAt == nil)
    }

    /// Kein Workout: Pause, Beenden und Abpfiff laufen ins Leere – kein Zustand, keine Timeline.
    @Test func controlsWithoutWorkoutDoNothing() {
        let manager = WorkoutManager()
        manager.togglePause()
        manager.end()
        manager.endMatch()
        manager.rate(7)
        #expect(isIdle(manager.phase))
        #expect(manager.controls == WorkoutControls())
        #expect(manager.timeline == nil)
        #expect(manager.endRequestedAt == nil) // Beenden ohne Workout setzt keinen Zeitpunkt
    }

    /// Doppeltipp aus dem Startmenü: Der zweite Tipp (sofort) überspringt den Countdown nicht. Pause/Beenden wirken im
    /// Countdown nicht; Abbrechen hinterlässt nichts.
    @Test func secondTapFromMenuKeepsCountdown() {
        let manager = WorkoutManager()
        manager.prepare(.training)
        defer { manager.cancelCountdown(at: .now.addingTimeInterval(1)) }
        manager.startNow()
        #expect(isCountdown(manager.phase))
        #expect(manager.countdown?.state == .counting)

        manager.togglePause()
        manager.end()
        manager.endMatch()
        #expect(isCountdown(manager.phase))
        #expect(manager.controls == WorkoutControls())

        manager.cancelCountdown(at: .now.addingTimeInterval(1))
        #expect(isIdle(manager.phase))
        #expect(manager.countdown == nil && manager.builder == nil)
    }

    /// „Fertig“ in der Zusammenfassung: zurück zur Startseite, ohne Rest eines Workouts.
    @Test func resetReturnsToStart() {
        let manager = WorkoutManager()
        manager.reset()
        #expect(isIdle(manager.phase))
        #expect(manager.builder == nil && manager.endRequestedAt == nil)
        manager.rate(5) // keine Bewertung außerhalb der Abfrage
        #expect(isIdle(manager.phase))
    }
}

// MARK: - Anzeige nach Ablauf der Bestätigungsfrist

/// Nachbau der Zeile in `WorkoutManager.togglePause()`: Nach `confirmationTimeout + 0.1` s soll `controls.expire(at:)`
/// die Anzeige neu zeichnen, damit sie ohne HealthKit-Bestätigung zum bestätigten Zustand zurückkehrt.
@Observable
private final class ControlsHolder {
    var controls = WorkoutControls()

    /// Wie `WorkoutManager.togglePause()` nach der Frist: abgelaufene Anforderung verwerfen (echte Änderung).
    func redrawAfterTimeout() {
        controls.expire(at: t0.addingTimeInterval(WorkoutControls.confirmationTimeout + 0.1))
    }
}

private final class Flag: @unchecked Sendable {
    var fired = false
}

struct WatchControlsObservationTests {
    /// Gegenprobe: Eine echte Änderung (Bestätigung) benachrichtigt die Anzeige.
    @Test func realChangeNotifiesDisplay() {
        let holder = ControlsHolder()
        _ = holder.controls.togglePause(at: t0)
        let flag = Flag()
        withObservationTracking { _ = holder.controls.displayedPaused(at: t0) } onChange: { flag.fired = true }
        holder.controls.confirm(paused: true)
        #expect(flag.fired)
    }

    /// Regression: Nach Ablauf der Frist muss die Anzeige („Fortsetzen“ → „Pause“) neu gezeichnet werden. Eine
    /// Selbstzuweisung desselben Werts meldete @Observable nicht – deshalb verwirft `expire(at:)` die Anforderung echt.
    @Test func timeoutRedrawNotifiesDisplay() {
        let holder = ControlsHolder()
        _ = holder.controls.togglePause(at: t0)
        let flag = Flag()
        withObservationTracking { _ = holder.controls.displayedPaused(at: t0) } onChange: { flag.fired = true }
        holder.redrawAfterTimeout()
        #expect(flag.fired, "controls = controls benachrichtigt nicht – Anzeige bleibt nach dem Timeout veraltet")
    }
}
