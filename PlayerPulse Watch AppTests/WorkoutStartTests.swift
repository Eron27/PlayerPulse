import Foundation
import Testing
@testable import PlayerPulse_Watch_App

// Phase 9.9 (E42): Kerntests des Start-Countdowns und der Fehlstart-Regel im Watch-Ziel – dieselben Shared-Typen,
// die der WorkoutManager nutzt (ausführlich in PlayerPulseTests/WorkoutStartTests.swift).

private let t0 = Date(timeIntervalSinceReferenceDate: 815_000_000)

private func at(_ seconds: TimeInterval) -> Date { t0.addingTimeInterval(seconds) }

/// Wie der Countdown-Timer der Watch (alle 0,1 s): Zeitpunkte, zu denen gestartet wurde.
private func runTimer(_ countdown: inout StartCountdown, from: TimeInterval = 0, to: TimeInterval) -> [TimeInterval] {
    stride(from: from, through: to, by: 0.1).filter { countdown.tick(at: at($0)) }
}

struct WatchStartCountdownTests {
    @Test func countsThreeTwoOneThenGo() {
        let countdown = StartCountdown(begin: t0)
        #expect([0, 1, 2, 3].map { countdown.stage(at: at($0)) } == [.count(3), .count(2), .count(1), .go])
    }

    @Test func timerStartsExactlyOnceAfterThreeSeconds() throws {
        var countdown = StartCountdown(begin: t0)
        let starts = runTimer(&countdown, to: 10)
        #expect(starts.count == 1)
        #expect(try #require(starts.first) >= 3)
    }

    /// Tipp bei 3, 2 oder 1 startet sofort – genau einmal, der Timer danach nie mehr. Wie auf der Uhr mit Zeitpunkt
    /// (`startNow(at:)`, ab 0,5 s – Phase 12.7: vorher prüfte der Test die zeitlose Variante, die die Uhr nicht nutzt).
    @Test(arguments: [0.5, 1.5, 2.5] as [TimeInterval])
    func tapStartsOnceNoDoubleStart(seconds: TimeInterval) {
        var countdown = StartCountdown(begin: t0)
        do { let result = runTimer(&countdown, to: seconds - 0.1).isEmpty; #expect(result) }
        do { let result = countdown.startNow(at: at(seconds)); #expect(result) }
        do { let result = countdown.startNow(at: at(seconds + 0.1)); #expect(!result) }
        do { let result = runTimer(&countdown, from: seconds, to: 10).isEmpty; #expect(result) }
        do { let result = countdown.cancel(); #expect(!result) }
    }

    /// Abbrechen im Countdown: kein Start mehr, weder per Timer noch per Tipp.
    @Test func cancelPreventsAnyStart() {
        var countdown = StartCountdown(begin: t0)
        do { let result = countdown.cancel(); #expect(result) }
        do { let result = runTimer(&countdown, to: 10).isEmpty; #expect(result) }
        do { let result = countdown.startNow(); #expect(!result) }
        #expect(countdown.state == .cancelled)
    }
}

struct WatchWorkoutLifecycleTests {
    @Test(arguments: [1.0, 4, 5, 9, 9.99] as [TimeInterval])
    func falseStartIsDiscarded(seconds: TimeInterval) {
        #expect(WorkoutLifecycle.outcome(activeDuration: seconds) == .discard)
    }

    @Test(arguments: [10.0, 10.01, 45 * 60, 90 * 60] as [TimeInterval])
    func realWorkoutIsSaved(seconds: TimeInterval) {
        #expect(WorkoutLifecycle.outcome(activeDuration: seconds) == .save)
    }

    @Test func invalidDurationIsDiscarded() {
        #expect(WorkoutLifecycle.outcome(activeDuration: .nan) == .discard)
        #expect(WorkoutLifecycle.outcome(activeDuration: .infinity) == .discard)
        #expect(WorkoutLifecycle.outcome(activeDuration: -5) == .discard)
    }

    /// Frischer Manager: kein Countdown, nichts läuft (Startzustand des Lebenszyklus).
    @MainActor
    @Test func managerStartsIdleWithoutCountdown() {
        let manager = WorkoutManager()
        guard case .idle = manager.phase else {
            Issue.record("Phase \(manager.phase)")
            return
        }
        #expect(manager.countdown == nil)
        #expect(manager.builder == nil)
    }

    /// Countdown vorbereiten und abbrechen – ohne HealthKit: zweiter Tipp startet keinen zweiten Countdown, Abbrechen
    /// hinterlässt nichts, danach sind Sofortstart und erneutes Abbrechen wirkungslos.
    @MainActor
    @Test func prepareThenCancelLeavesNothing() throws {
        let manager = WorkoutManager()
        manager.prepare(.training)
        defer { manager.cancelCountdown(at: .now.addingTimeInterval(1)) } // auch wenn ein Check früh scheitert: kein Timer-Start mit HealthKit
        guard case .countdown(.training) = manager.phase else {
            Issue.record("Phase \(manager.phase)")
            return
        }
        let begin = try #require(manager.countdown?.begin)
        manager.prepare(.match)
        #expect(manager.countdown?.begin == begin)
        guard case .countdown(.training) = manager.phase else {
            Issue.record("zweiter prepare änderte die Phase: \(manager.phase)")
            return
        }

        manager.cancelCountdown(at: .now.addingTimeInterval(1))
        guard case .idle = manager.phase else {
            Issue.record("Phase nach Abbruch \(manager.phase)")
            return
        }
        #expect(manager.countdown == nil)
        #expect(manager.builder == nil)
        manager.cancelCountdown(at: .now.addingTimeInterval(1))
        manager.startNow()
        guard case .idle = manager.phase else {
            Issue.record("Phase nach Tipp im Leerlauf \(manager.phase)")
            return
        }
        #expect(manager.countdown == nil)
    }
}
