import Foundation
import Testing
@testable import PlayerPulse_Watch_App

// Phase 12.7 (E56): „Ein Tipp → eine Aktion“. Jede Aktion ist genau EIN Aufruf mit festem Zeitpunkt – kein Timer-Warten.
// Am Manager selbst, soweit ohne HealthKit-Session erreichbar (Startmenü, Countdown, Bewertung, Zusammenfassung);
// alles mit Session über die reinen Shared-Typen, die der Manager nutzt.

private let t0 = Date(timeIntervalSinceReferenceDate: 815_000_000)

private func at(_ seconds: TimeInterval) -> Date { t0.addingTimeInterval(seconds) }

private func summary(rpe: Int? = nil) -> WorkoutManager.Summary {
    // Ohne Workout-ID: keine Übertragung ans iPhone im Test (Outbox bleibt unberührt).
    WorkoutManager.Summary(workoutID: nil, startDate: t0, type: .training, duration: 3600, distance: 6000, energy: 500,
                           averageHR: 140, maxHR: 182, load: 120, timeline: nil, gpsPoints: 3600, gpsAllowed: true, rpe: rpe)
}

private func isIdle(_ phase: WorkoutManager.Phase) -> Bool {
    if case .idle = phase { true } else { false }
}

private func isCountdown(_ phase: WorkoutManager.Phase) -> Bool {
    if case .countdown = phase { true } else { false }
}

@MainActor
struct OneTapManagerTests {
    /// Fertig → Startmenü genau einmal; ein zweiter Tipp (Doppeltipp) tut nichts und startet keinen Countdown.
    @Test func doneThenDoubleTapStartsNothing() {
        let manager = WorkoutManager()
        manager.phase = .summary(summary())
        manager.reset(at: at(0))
        #expect(isIdle(manager.phase))
        manager.reset(at: at(0.1)) // zweiter Tipp auf „Fertig“
        manager.prepare(.training, at: at(0.2)) // zweiter Tipp trifft „Training“
        #expect(isIdle(manager.phase))
        #expect(manager.countdown == nil)
    }

    /// Nach der kurzen Frist startet ein bewusster Tipp sofort den Countdown – kein zweiter Tipp nötig.
    @Test func deliberateTapAfterReturnStarts() {
        let manager = WorkoutManager()
        manager.phase = .summary(summary())
        manager.reset(at: at(0))
        manager.prepare(.match, at: at(MenuLock.duration))
        defer { manager.cancelCountdown(at: .now.addingTimeInterval(1)) }
        #expect(isCountdown(manager.phase))
    }

    /// „Fertig“ wirkt nur in der Zusammenfassung – nicht im Countdown oder in der Bewertung.
    @Test func resetOnlyFromSummary() {
        let manager = WorkoutManager()
        manager.phase = .rating(summary())
        manager.reset(at: at(0))
        if case .rating = manager.phase {} else { Issue.record("reset verließ die Bewertung: \(manager.phase)") }
        #expect(manager.returnedAt == nil)
    }

    /// Bewertung: ein Tipp → Zusammenfassung; ein zweiter Tipp (anderer Wert oder Überspringen) ändert nichts.
    @Test func ratingActsExactlyOnce() {
        let manager = WorkoutManager()
        manager.phase = .rating(summary())
        manager.rate(nil) // Überspringen
        manager.rate(7) // Doppeltipp
        guard case .summary(let shown) = manager.phase else {
            Issue.record("Phase \(manager.phase)")
            return
        }
        #expect(shown.rpe == nil)
    }

    /// Kompletter Weg ab der Bewertung: Wert → Zusammenfassung → Fertig → Startmenü.
    @Test func rateThenDoneReturnsToStart() {
        let manager = WorkoutManager()
        manager.phase = .rating(summary())
        manager.rate(6)
        manager.reset(at: at(5))
        #expect(isIdle(manager.phase))
        #expect(manager.returnedAt == at(5))
    }

    /// Abbrechen im Countdown → Startmenü; ein Doppeltipp auf „Abbrechen“ (trifft unten eine Einheit) startet nichts.
    @Test func cancelThenDoubleTapStartsNothing() {
        let manager = WorkoutManager()
        let begin = Date.now
        manager.prepare(.training, at: begin)
        manager.cancelCountdown(at: begin.addingTimeInterval(1))
        #expect(isIdle(manager.phase))
        manager.prepare(.individual, at: begin.addingTimeInterval(1.2))
        #expect(isIdle(manager.phase))
        #expect(manager.countdown == nil)
    }

    /// Doppeltipp auf eine untere Einheit im Startmenü: Der zweite Tipp trifft „Abbrechen“ – innerhalb der Frist ohne
    /// Wirkung, der Countdown läuft weiter (Phase 12.9). Danach bricht ein bewusster Tipp sofort ab.
    @Test func doubleTapFromMenuDoesNotCancel() {
        let manager = WorkoutManager()
        let begin = Date.now
        manager.prepare(.individual, at: begin)
        defer { manager.cancelCountdown(at: begin.addingTimeInterval(10)) }
        manager.cancelCountdown(at: begin.addingTimeInterval(0.2))
        #expect(isCountdown(manager.phase))
        manager.cancelCountdown(at: begin.addingTimeInterval(StartCountdown.minimumTapDelay))
        #expect(isIdle(manager.phase))
    }

    /// Hinweis „Fehlstart“ bestätigt: „OK“ liegt über dem Startmenü – dieselbe Frist.
    @Test func noticeOkCountsAsReturn() {
        let manager = WorkoutManager()
        manager.noteReturn(at: at(0))
        manager.prepare(.training, at: at(0.3))
        #expect(isIdle(manager.phase))
    }
}

struct CountdownCancelTests {
    @Test func cancelOnlyAfterTapDelay() {
        var countdown = StartCountdown(begin: t0)
        #expect(!countdown.canCancel(at: at(0.49)))
        let early = countdown.cancel(at: at(0.2))
        #expect(!early && countdown.state == .counting)
        #expect(countdown.canCancel(at: at(0.5)))
        let deliberate = countdown.cancel(at: at(0.5))
        let again = countdown.cancel(at: at(1)) // genau einmal
        #expect(deliberate && !again)
    }

    /// Nach dem Start (Timer oder Sofortstart) ist Abbrechen sichtbar aus.
    @Test func noCancelAfterStart() {
        var countdown = StartCountdown(begin: t0)
        _ = countdown.startNow(at: at(1))
        #expect(!countdown.canCancel(at: at(1.5)))
    }
}

struct MenuLockTests {
    @Test func sameDelayAsInstantStart() {
        #expect(MenuLock.duration == StartCountdown.minimumTapDelay)
    }

    @Test(arguments: [0, 0.1, 0.49] as [TimeInterval])
    func blocksDoubleTap(seconds: TimeInterval) {
        #expect(!MenuLock.allowsStart(returnedAt: t0, now: at(seconds)))
    }

    @Test(arguments: [0.5, 1, 60] as [TimeInterval])
    func allowsDeliberateTap(seconds: TimeInterval) {
        #expect(MenuLock.allowsStart(returnedAt: t0, now: at(seconds)))
    }

    /// App-Start (keine Rückkehr) und zurückgesprungene Uhr: nie warten.
    @Test func noLockWithoutReturnOrClockJump() {
        #expect(MenuLock.allowsStart(returnedAt: nil, now: t0))
        #expect(MenuLock.allowsStart(returnedAt: at(10), now: t0))
    }
}

struct PauseDoubleTapTests {
    /// HealthKit bestätigt schneller als ein Doppeltipp: Der zweite Tipp hebt die Pause nicht sofort wieder auf.
    @Test func fastConfirmationDoubleTapIgnored() {
        var controls = WorkoutControls()
        let pause = controls.togglePause(at: at(0))
        _ = controls.confirm(paused: true) // nach ~0,2 s bestätigt
        let doubleTap = controls.togglePause(at: at(0.35))
        #expect(pause == .pause && doubleTap == nil)
        #expect(controls.displayedPaused(at: at(0.35)))
        let resume = controls.togglePause(at: at(StartCountdown.minimumTapDelay))
        #expect(resume == .resume)
    }

    /// Uhr springt zurück: kein Sperren auf unbestimmte Zeit.
    @Test func clockJumpDoesNotBlock() {
        var controls = WorkoutControls()
        _ = controls.togglePause(at: at(10))
        _ = controls.confirm(paused: true)
        #expect(controls.togglePause(at: at(5)) == .resume)
    }
}

struct WatchdogTests {
    /// Wächter speichert nur, solange DIESE Session noch speichert und niemand begonnen hat.
    @Test func onlyOwnSessionWhileEnding() {
        let gate = FinishGate()
        #expect(gate.watchdogMayFinish(isEnding: true, sameSession: true))
        #expect(!gate.watchdogMayFinish(isEnding: true, sameSession: false)) // neues Workout innerhalb von 10 s
        #expect(!gate.watchdogMayFinish(isEnding: false, sameSession: true)) // schon gespeichert/Fehlstart
        var started = FinishGate()
        _ = started.begin()
        #expect(!started.watchdogMayFinish(isEnding: true, sameSession: true)) // Delegate speichert schon
    }
}

struct FalseStartFlowTests {
    /// Fehlstart-Grenze unverändert (10 s aktive Dauer), auch mit Pausen – wie am iPhone.
    @Test func pausesDoNotCount() {
        func outcome(end: TimeInterval, _ events: [(TimeInterval, Bool)]) -> WorkoutLifecycle.Outcome {
            let pauses = WorkoutPauses.intervals(events.map { (date: at($0.0), isPause: $0.1) }, end: at(end))
            return WorkoutLifecycle.outcome(activeDuration: end - pauses.reduce(0) { $0 + $1.duration })
        }
        #expect(outcome(end: 0, []) == .discard) // Start → sofort Stopp
        #expect(outcome(end: 9, []) == .discard)
        #expect(outcome(end: 10, []) == .save) // genau an der Grenze
        #expect(outcome(end: 64, [(2, true), (62, false)]) == .discard)
        #expect(outcome(end: 70, [(5, true), (65, false)]) == .save)
    }
}

struct RatingLockFlowTests {
    /// Speichern kürzer als die Sperre: Rest; Uhr zurück: volle kurze Sperre; System-Ende: ab Erscheinen.
    @Test func edgeCases() {
        #expect(abs(RatingLock.remaining(endRequested: at(0), shown: at(0.4), now: at(0.4)) - 0.6) < 1e-6)
        #expect(RatingLock.remaining(endRequested: at(10), shown: at(0), now: at(0)) == RatingLock.duration)
        #expect(RatingLock.remaining(endRequested: nil, shown: at(5), now: at(6)) == 0)
        #expect(RatingLock.remaining(endRequested: at(0), shown: at(3), now: at(3)) == 0) // übliches Speichern > 1 s
    }
}

struct LiveAccessibilityTests {
    @Test func oneSentencePerValue() {
        #expect(LiveAccessibility.label("HF", value: "142", unit: "bpm") == "HF 142 bpm")
        #expect(LiveAccessibility.label("SPRINTS", value: "4", unit: "") == "SPRINTS 4")
        #expect(LiveAccessibility.label("TEMPO", value: "--", unit: "km/h") == "TEMPO kein Wert")
        #expect(LiveAccessibility.heartRate(0) == "Herzfrequenz kein Wert")
        #expect(LiveAccessibility.heartRate(141.6) == "Herzfrequenz 141 bpm")
    }
}

/// E59: Testspiel startet auf der Watch ohne Aufwärmen – die Spielseite zeigt sofort die 1. Halbzeit mit „Halbzeit“-Button.
struct FriendlyStartWatchTests {
    @Test func friendlyBeginsInFirstHalf() throws {
        let timeline = try #require(MatchTimeline.started(type: .friendly, at: t0))
        #expect(timeline.warmupStart == nil && timeline.kickoff == t0)
        #expect(timeline.phase(at: at(1)) == .firstHalf)
    }

    @Test func matchStillWarmsUp() throws {
        let timeline = try #require(MatchTimeline.started(type: .match, at: t0))
        #expect(timeline.phase(at: at(1)) == .warmup)
        #expect(MatchTimeline.started(type: .training, at: t0) == nil)
    }
}
