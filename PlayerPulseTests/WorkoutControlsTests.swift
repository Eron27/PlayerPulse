import Foundation
import Testing
@testable import PlayerPulse

// Phase 11 (E46): Watch-Bedienung als reine Werttypen (Shared, hier im iOS-Ziel mitkompiliert). Start-Countdown mit
// Doppeltipp-Sperre, Pause/Fortsetzen mit angefordertem vs. bestätigtem Zustand, Beenden genau einmal, Speichern genau
// einmal (`FinishGate`) und Fehlstart-Regel. HealthKit selbst (Delegate-Reihenfolge, elapsedTime) ist nur am Gerät prüfbar.

private let t0 = Date(timeIntervalSinceReferenceDate: 815_000_000)

private func at(_ seconds: TimeInterval) -> Date { t0.addingTimeInterval(seconds) }

// MARK: - Start: Doppeltipp-Sperre im Countdown

struct StartCountdownTapDelayTests {
    @Test func minimumTapDelayIsHalfASecond() {
        #expect(StartCountdown.minimumTapDelay == 0.5)
    }

    /// Zweiter Tipp eines Doppeltipps aus dem Startmenü: überspringt den Countdown nicht – der läuft normal weiter.
    @Test(arguments: [0.0, 0.1, 0.3, 0.49, 0.499] as [TimeInterval])
    func tapBeforeHalfSecondIsIgnored(seconds: TimeInterval) {
        var countdown = StartCountdown(begin: t0)
        let started = countdown.startNow(at: at(seconds))
        #expect(!started)
        #expect(countdown.state == .counting)
        #expect(countdown.stage(at: at(seconds)) == .count(3))
        let ticked = countdown.tick(at: at(3))
        #expect(ticked)
    }

    @Test(arguments: [0.5, 0.51] as [TimeInterval])
    func tapFromHalfSecondStarts(seconds: TimeInterval) {
        var countdown = StartCountdown(begin: t0)
        let started = countdown.startNow(at: at(seconds))
        #expect(started)
        #expect(countdown.state == .started)
    }

    /// Sofortstart bei 3, 2 und 1: genau einmal; weder zweiter Tipp noch Timer starten erneut, Abbrechen geht nicht mehr.
    @Test(arguments: [(0.5, 3), (1.0, 2), (1.5, 2), (2.0, 1), (2.99, 1)] as [(TimeInterval, Int)])
    func tapDuringThreeTwoOneStartsOnce(seconds: TimeInterval, shown: Int) {
        var countdown = StartCountdown(begin: t0)
        #expect(countdown.stage(at: at(seconds)) == .count(shown))
        let first = countdown.startNow(at: at(seconds))
        let second = countdown.startNow(at: at(seconds + 0.1))
        #expect(first && !second)
        let timerStarts = stride(from: seconds, through: 10, by: 0.1).filter { countdown.tick(at: at($0)) }
        #expect(timerStarts.isEmpty)
        let cancelled = countdown.cancel()
        #expect(!cancelled)
        #expect(countdown.state == .started)
    }

    /// Ein zu früher Tipp verbraucht nichts: Ein späterer Tipp startet sofort.
    @Test func earlyTapThenLaterTapStarts() {
        var countdown = StartCountdown(begin: t0)
        let early = countdown.startNow(at: at(0.2))
        let later = countdown.startNow(at: at(0.7))
        #expect(!early && later)
    }

    /// Uhr springt vor den Countdown-Beginn: kein Sofortstart.
    @Test func clockBeforeBeginNeverStarts() {
        var countdown = StartCountdown(begin: t0)
        let started = countdown.startNow(at: at(-5))
        #expect(!started)
        #expect(countdown.state == .counting)
    }

    @Test func tapAfterCancelOrTimerStartDoesNothing() {
        var cancelled = StartCountdown(begin: t0)
        _ = cancelled.cancel()
        let afterCancel = cancelled.startNow(at: at(1))
        #expect(!afterCancel)
        #expect(cancelled.state == .cancelled)

        var timed = StartCountdown(begin: t0)
        _ = timed.tick(at: at(3))
        let afterTimer = timed.startNow(at: at(3.2))
        #expect(!afterTimer)
    }

    /// Abbrechen bei 3, 2, 1: kein Start mehr – weder Tipp noch Timer.
    @Test(arguments: [0.2, 1.4, 2.8] as [TimeInterval])
    func cancelDuringCountdownLeavesNothing(seconds: TimeInterval) {
        var countdown = StartCountdown(begin: t0)
        let cancelled = countdown.cancel()
        #expect(cancelled)
        let tapped = countdown.startNow(at: at(seconds + 0.6))
        let timerStarts = stride(from: seconds, through: 10, by: 0.1).filter { countdown.tick(at: at($0)) }
        #expect(!tapped && timerStarts.isEmpty)
    }
}

// MARK: - Pause / Fortsetzen

struct WorkoutControlsPauseTests {
    @Test func freshControlsShowRunning() {
        let controls = WorkoutControls()
        #expect(!controls.isPaused && !controls.isEnding && controls.pendingPause == nil)
        #expect(!controls.displayedPaused(at: t0) && !controls.isPending(at: t0))
        #expect(WorkoutControls.confirmationTimeout == 3)
    }

    /// Tipp auf Pause: sofort „pausiert“ angezeigt, bevor HealthKit bestätigt.
    @Test func pauseIsShownImmediately() {
        var controls = WorkoutControls()
        let command = controls.togglePause(at: at(0))
        #expect(command == .pause)
        #expect(controls.displayedPaused(at: at(0)))
        #expect(controls.displayedPaused(at: at(2.9)))
        #expect(!controls.isPaused) // bestätigt ist noch nichts
    }

    /// Doppeltipp innerhalb von 3 s: ignoriert – und verlängert die Wartezeit nicht.
    @Test func doubleTapWithinTimeoutIsIgnored() {
        var controls = WorkoutControls()
        _ = controls.togglePause(at: at(0))
        for seconds in [0.2, 1, 2.5, 2.999] as [TimeInterval] {
            let command = controls.togglePause(at: at(seconds))
            #expect(command == nil, "\(seconds) s")
        }
        #expect(controls.displayedPaused(at: at(2.999)))
        #expect(!controls.isPending(at: at(3))) // Frist zählt ab dem ersten Tipp
    }

    /// Ohne Bestätigung gilt nach 3 s wieder der bestätigte Zustand – und ein neuer Tipp ist möglich. Er fordert, was die
    /// Anzeige verspricht („Pause“), also erneut Pause.
    @Test func afterTimeoutTapIsPossibleAgain() {
        var controls = WorkoutControls()
        _ = controls.togglePause(at: at(0))
        #expect(!controls.displayedPaused(at: at(3)))
        let command = controls.togglePause(at: at(3))
        #expect(command == .pause)
        #expect(controls.displayedPaused(at: at(3)))
    }

    /// Fortsetzen aus bestätigter Pause: sofort „läuft“, Doppeltipp ignoriert, Bestätigung war angefordert.
    @Test func resumeFromConfirmedPause() {
        var controls = WorkoutControls()
        _ = controls.togglePause(at: at(0))
        _ = controls.confirm(paused: true)
        let resume = controls.togglePause(at: at(10))
        let doubleTap = controls.togglePause(at: at(10.3))
        #expect(resume == .resume && doubleTap == nil)
        #expect(!controls.displayedPaused(at: at(10)))
        let requested = controls.confirm(paused: false)
        #expect(requested)
        #expect(!controls.isPaused && !controls.displayedPaused(at: at(11)))
    }

    /// Bestätigung beendet die Wartezeit: Der nächste Tipp wirkt sofort, nicht erst nach 3 s.
    @Test func confirmationEndsWaitingImmediately() {
        var controls = WorkoutControls()
        _ = controls.togglePause(at: at(0))
        let requested = controls.confirm(paused: true)
        #expect(requested) // Haptik kam schon beim Tipp → keine zweite
        #expect(controls.isPaused && controls.pendingPause == nil && !controls.isPending(at: at(0.5)))
        let next = controls.togglePause(at: at(0.5))
        #expect(next == .resume)
    }

    /// Wechsel ohne eigenen Tipp (System, Wasser-Sperre): nicht angefordert → der Manager macht ihn spürbar.
    @Test func unrequestedConfirmationIsReportedAsForeign() {
        var controls = WorkoutControls()
        let paused = controls.confirm(paused: true)
        #expect(!paused)
        #expect(controls.isPaused && controls.displayedPaused(at: t0))
        let resumed = controls.confirm(paused: false)
        #expect(!resumed)
        #expect(!controls.isPaused)
    }

    /// HealthKit bestätigt verspätet, aber innerhalb der Frist: Die Anzeige zeigt durchgehend den angeforderten Zustand.
    @Test func lateConfirmationWithinTimeoutShowsRequestedThroughout() {
        var controls = WorkoutControls()
        _ = controls.togglePause(at: at(0))
        for seconds in stride(from: 0.0, to: 2.9, by: 0.1) {
            #expect(controls.displayedPaused(at: at(seconds)), "\(seconds) s")
        }
        let requested = controls.confirm(paused: true)
        #expect(requested)
        #expect(controls.displayedPaused(at: at(2.9)) && controls.displayedPaused(at: at(60)))
    }

    /// Bestätigung erst nach der Frist (E46: dann gilt bis dahin wieder der bestätigte Zustand). Sie zählt trotzdem als
    /// angefordert – keine zweite Haptik.
    @Test func confirmationAfterTimeoutStillCountsAsRequested() {
        var controls = WorkoutControls()
        _ = controls.togglePause(at: at(0))
        #expect(!controls.displayedPaused(at: at(3.5)))
        let requested = controls.confirm(paused: true)
        #expect(requested)
        #expect(controls.displayedPaused(at: at(3.5)))
    }

    /// Doppeltipp nach Ablauf, dann kommt die erste Bestätigung doch noch: angefordert, Zustand pausiert.
    @Test func retapAfterTimeoutThenLateConfirmation() {
        var controls = WorkoutControls()
        _ = controls.togglePause(at: at(0))
        let retry = controls.togglePause(at: at(4))
        #expect(retry == .pause)
        let requested = controls.confirm(paused: true)
        #expect(requested && controls.isPaused)
    }

    /// HealthKit bestätigt einen anderen Zustand als angefordert: Er gilt sofort (nicht angefordert), die Wartezeit endet.
    @Test func confirmationOfOtherStateWins() {
        var controls = WorkoutControls()
        _ = controls.togglePause(at: at(0))
        let requested = controls.confirm(paused: false)
        #expect(!requested)
        #expect(!controls.isPaused && !controls.displayedPaused(at: at(0.5)) && !controls.isPending(at: at(0.5)))
        let next = controls.togglePause(at: at(0.5))
        #expect(next == .pause)
    }

    @Test func resumeRequestedButStillPausedConfirmed() {
        var controls = WorkoutControls()
        _ = controls.confirm(paused: true)
        _ = controls.togglePause(at: at(0))
        #expect(!controls.displayedPaused(at: at(0)))
        let requested = controls.confirm(paused: true)
        #expect(!requested)
        #expect(controls.displayedPaused(at: at(0.5)))
        let next = controls.togglePause(at: at(0.5))
        #expect(next == .resume)
    }
}

// MARK: - Beenden

struct WorkoutControlsEndTests {
    /// Doppeltipp, zweiter Dialog, automatisches Testende: nur das erste Beenden zählt.
    @Test func requestEndExactlyOnce() {
        var controls = WorkoutControls()
        let commands = (0..<4).map { _ in controls.requestEnd() }
        #expect(commands == [.end, nil, nil, nil])
        #expect(controls.isEnding)
    }

    @Test func noPauseOrResumeAfterEnd() {
        var controls = WorkoutControls()
        _ = controls.requestEnd()
        for seconds in [0, 0.5, 3, 100] as [TimeInterval] {
            let command = controls.togglePause(at: at(seconds))
            #expect(command == nil, "\(seconds) s")
        }
    }

    /// Beenden, während eine Pause unterwegs ist: die Anforderung verfällt, es bleibt beim Beenden.
    @Test func endWhilePauseIsPending() {
        var controls = WorkoutControls()
        _ = controls.togglePause(at: at(0))
        let end = controls.requestEnd()
        #expect(end == .end)
        #expect(controls.pendingPause == nil && !controls.isPending(at: at(0.1)))
        #expect(!controls.displayedPaused(at: at(0.1)))
    }

    /// Beenden aus der Pause: HealthKit meldet danach „beendet“ (= nicht pausiert). Das öffnet nichts wieder.
    @Test func endFromPauseThenEndedConfirmation() {
        var controls = WorkoutControls()
        _ = controls.confirm(paused: true)
        _ = controls.requestEnd()
        let requested = controls.confirm(paused: false)
        #expect(!requested)
        #expect(controls.isEnding)
        let toggle = controls.togglePause(at: at(5))
        let end = controls.requestEnd()
        #expect(toggle == nil && end == nil)
    }

    /// Bestätigungsdialog abgebrochen: kein requestEnd → alles wie vorher, Pause und späteres Beenden gehen weiter.
    @Test func cancelledConfirmationChangesNothing() {
        var controls = WorkoutControls()
        _ = controls.togglePause(at: at(0))
        // Dialog „Training beenden?“ → Abbrechen: kein requestEnd. Die laufende Pause-Anforderung bleibt bestehen.
        #expect(!controls.isEnding && controls.displayedPaused(at: at(1)))
        _ = controls.confirm(paused: true)
        let resume = controls.togglePause(at: at(5))
        let end = controls.requestEnd()
        #expect(resume == .resume && end == .end)
    }
}

// MARK: - Speichern genau einmal

struct FinishGateTests {
    @Test func onlyFirstFinishCounts() {
        var gate = FinishGate()
        #expect(!gate.started)
        let results = (0..<5).map { _ in gate.begin() }
        #expect(results == [true, false, false, false, false])
        #expect(gate.started)
    }

    /// HealthKit meldet „beendet“ mehrfach → genau eine Speicherung; das nächste Workout hat ein frisches Tor.
    @Test func repeatedEndedSavesOncePerWorkout() {
        var saves = 0
        var gate = FinishGate()
        for _ in 0..<3 where gate.begin() { saves += 1 }
        #expect(saves == 1)
        gate = FinishGate()
        for _ in 0..<2 where gate.begin() { saves += 1 }
        #expect(saves == 2)
    }
}

// MARK: - Fehlstart

struct FalseStartTests {
    /// Sehr schnelles Beenden (sofort, Doppeltipp, knapp unter 10 s) → verwerfen.
    @Test(arguments: [0, 0.5, 9.99] as [TimeInterval])
    func quickEndIsDiscarded(activeSeconds: TimeInterval) {
        #expect(WorkoutLifecycle.outcome(activeDuration: activeSeconds) == .discard)
    }

    @Test(arguments: [10, 10.5, 45 * 60, 90 * 60] as [TimeInterval])
    func tenSecondsAndRealWorkoutsAreSaved(activeSeconds: TimeInterval) {
        #expect(WorkoutLifecycle.outcome(activeDuration: activeSeconds) == .save)
    }

    /// Ablauf wie auf der Uhr: Sofortstart, sofort Beenden (Doppeltipp + zweites „beendet“), Dauer → Ergebnis.
    @Test(arguments: [(0, .discard), (0.5, .discard), (9.99, .discard), (10, .save), (5400, .save)]
          as [(TimeInterval, WorkoutLifecycle.Outcome)])
    func startEndAndFinishOnce(activeSeconds: TimeInterval, expected: WorkoutLifecycle.Outcome) {
        var countdown = StartCountdown(begin: t0)
        let started = countdown.startNow(at: at(0.6))
        #expect(started)
        var controls = WorkoutControls()
        let ends = [controls.requestEnd(), controls.requestEnd()]
        #expect(ends == [.end, nil])
        var gate = FinishGate()
        let outcomes = (0..<2).compactMap { _ in gate.begin() ? WorkoutLifecycle.outcome(activeDuration: activeSeconds) : nil }
        #expect(outcomes == [expected])
    }
}

// MARK: - Ganzer Ablauf

struct WorkoutControlsScenarioTests {
    /// Countdown → Tipp bei „2“ → Pause (Doppeltipp ignoriert) → Fortsetzen → Beenden doppelt → „beendet“ zweimal:
    /// genau ein Start, ein Beenden, eine Speicherung; aktive Dauer ohne Pause entscheidet.
    @Test func fullWorkoutTapsActExactlyOnce() {
        var countdown = StartCountdown(begin: t0)
        let start = countdown.startNow(at: at(1.5))
        let timerStarts = stride(from: 1.5, through: 5, by: 0.1).filter { countdown.tick(at: at($0)) }
        #expect(start && timerStarts.isEmpty)

        var controls = WorkoutControls()
        var commands: [WorkoutControls.Command?] = []
        commands.append(controls.togglePause(at: at(600)))
        commands.append(controls.togglePause(at: at(600.3))) // Doppeltipp
        _ = controls.confirm(paused: true)
        commands.append(controls.togglePause(at: at(720)))
        _ = controls.confirm(paused: false)
        commands.append(controls.requestEnd())
        commands.append(controls.requestEnd())
        commands.append(controls.togglePause(at: at(900)))
        #expect(commands == [.pause, nil, .resume, .end, nil, nil])

        var gate = FinishGate()
        let saves = (0..<2).filter { _ in gate.begin() }.count
        #expect(saves == 1)
        // Workout von 1,5 s bis 900 s, davon 120 s Pause.
        #expect(WorkoutLifecycle.outcome(activeDuration: 900 - 1.5 - 120) == .save)
    }
}

struct WorkoutControlsExpiryTests {
    private let t0 = Date(timeIntervalSinceReferenceDate: 815_000_000)

    /// Abgelaufene Anforderung wird echt verworfen (Anzeige zeichnet neu); unterwegs bleibt sie.
    @Test func expireDropsOnlyStaleRequests() {
        var controls = WorkoutControls()
        let command = controls.togglePause(at: t0)
        #expect(command == .pause)
        let early = controls.expire(at: t0.addingTimeInterval(1))
        #expect(!early && controls.pendingPause == true)
        let stale = controls.expire(at: t0.addingTimeInterval(WorkoutControls.confirmationTimeout))
        #expect(stale && controls.pendingPause == nil && !controls.displayedPaused(at: t0.addingTimeInterval(4)))
        let again = controls.expire(at: t0.addingTimeInterval(10))
        #expect(!again)
    }

    /// Springt die Uhr zurück, sperrt eine alte Anforderung Pause nicht bis zum Aufholen.
    @Test func clockJumpBackExpiresRequest() {
        var controls = WorkoutControls()
        _ = controls.togglePause(at: t0)
        #expect(!controls.isPending(at: t0.addingTimeInterval(-60)))
        let command = controls.togglePause(at: t0.addingTimeInterval(-60))
        #expect(command == .pause)
    }
}

/// Phase 11.2: Die RPE-Sperre zählt ab dem bestätigten Beenden – nach längerem Speichern geht kein Tipp verloren.
struct RatingLockTests {
    @Test func fullLockWhenRatingAppearsRightAfterEnd() {
        #expect(RatingLock.remaining(endRequested: at(0), shown: at(0), now: at(0)) == RatingLock.duration)
    }

    @Test func partialLockWhenSavingWasQuick() {
        #expect(abs(RatingLock.remaining(endRequested: at(0), shown: at(0.4), now: at(0.4)) - 0.6) < 1e-6) // Date-Rundung um 8e8 s
    }

    /// „Wird gespeichert …“ dauerte länger als die Sperre: Die Bewertung ist sofort bereit.
    @Test(arguments: [1, 2.5, 10] as [TimeInterval])
    func noLockAfterLongerSaving(seconds: TimeInterval) {
        #expect(RatingLock.remaining(endRequested: at(0), shown: at(seconds), now: at(seconds)) == 0)
    }

    /// Ende durch das System (kein Tipp): Sperre ab dem Erscheinen.
    @Test func systemEndLocksFromAppearance() {
        #expect(RatingLock.remaining(endRequested: nil, shown: at(5), now: at(5)) == RatingLock.duration)
        #expect(RatingLock.remaining(endRequested: nil, shown: at(5), now: at(6)) == 0)
    }

    /// Uhr springt zurück: kurze, begrenzte Sperre statt einer endlosen.
    @Test func clockJumpBackKeepsLockBounded() {
        #expect(RatingLock.remaining(endRequested: at(10), shown: at(0), now: at(0)) == RatingLock.duration)
    }
}
