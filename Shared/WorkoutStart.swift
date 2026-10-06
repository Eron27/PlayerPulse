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

    /// Ein Tipp gilt erst ab so viel Zeit nach Countdown-Beginn als Sofortstart – sonst überspringt der zweite Tipp eines
    /// Doppeltipps im Startmenü den Countdown (E46).
    static let minimumTapDelay: TimeInterval = 0.5

    /// Tipp auf die Countdown-Anzeige zum Zeitpunkt `now`: zu früh (Doppeltipp aus dem Menü) → ignoriert.
    mutating func startNow(at now: Date) -> Bool {
        guard now.timeIntervalSince(begin) >= Self.minimumTapDelay else { return false }
        return startNow()
    }

    /// Abbrechen ist nur vor dem Start möglich – danach gilt der normale, bestätigte Stop-Flow.
    mutating func cancel() -> Bool {
        guard state == .counting else { return false }
        state = .cancelled
        return true
    }

    /// Tipp auf „Abbrechen“ zum Zeitpunkt `now` (Phase 12.9, E58): dieselbe Frist wie der Sofortstart – der zweite Tipp
    /// eines Doppeltipps auf eine untere Einheit im Startmenü landet sonst genau auf „Abbrechen“. Die Taste ist so lange
    /// sichtbar gesperrt.
    mutating func cancel(at now: Date) -> Bool {
        guard canCancel(at: now) else { return false }
        return cancel()
    }

    func canCancel(at now: Date) -> Bool {
        state == .counting && now.timeIntervalSince(begin) >= Self.minimumTapDelay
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

/// Bedienzustand während eines Workouts (Phase 11): HealthKit meldet Pause, Fortsetzen und Ende erst asynchron per
/// Delegate. Damit ein Tipp sofort sichtbar wirkt und ein zweiter Tipp nichts rückgängig macht, merkt sich die Watch den
/// angeforderten Zustand, bis HealthKit ihn bestätigt (oder nach `confirmationTimeout` aufgibt). Reiner Werttyp, testbar.
nonisolated struct WorkoutControls: Equatable, Sendable {
    enum Command: Equatable, Sendable {
        case pause, resume, end
    }

    /// So lange gilt ein angeforderter Zustand als unterwegs; danach zählt wieder der bestätigte.
    static let confirmationTimeout: TimeInterval = 3

    /// Von HealthKit bestätigt.
    private(set) var isPaused = false
    /// Angefordert, noch nicht bestätigt.
    private(set) var pendingPause: Bool?
    private(set) var pendingSince: Date?
    /// Letzter angenommener Pause-Tipp (Phase 12.7, E56): Bestätigt HealthKit schneller als ein Doppeltipp dauert, darf der
    /// zweite Tipp die Pause nicht sofort wieder aufheben – dieselbe kurze Frist wie beim Sofortstart.
    private(set) var lastToggle: Date?
    /// Beenden ist angefordert – ab jetzt keine Pause/Fortsetzen und kein zweites Beenden.
    private(set) var isEnding = false

    /// Was die Anzeige zeigt: sofort der angeforderte Zustand, solange er unterwegs ist.
    func displayedPaused(at now: Date) -> Bool {
        isPending(at: now) ? pendingPause ?? isPaused : isPaused
    }

    /// Unterwegs nur innerhalb der Frist; springt die Uhr zurück (negative Zeit), gilt die Anforderung als abgelaufen.
    func isPending(at now: Date) -> Bool {
        guard pendingPause != nil, let since = pendingSince else { return false }
        let elapsed = now.timeIntervalSince(since)
        return elapsed >= 0 && elapsed < Self.confirmationTimeout
    }

    /// Abgelaufene, unbestätigte Anforderung verwerfen – eine echte Wertänderung, damit die Anzeige neu zeichnet
    /// (eine Selbstzuweisung desselben Werts meldet @Observable nicht). true = es gab etwas zu verwerfen.
    @discardableResult
    mutating func expire(at now: Date) -> Bool {
        guard pendingPause != nil, !isPending(at: now) else { return false }
        pendingPause = nil
        pendingSince = nil
        return true
    }

    /// Tipp auf Pause/Fortsetzen. nil = ignoriert (gleicher Wechsel noch unterwegs, oder Beenden läuft).
    mutating func togglePause(at now: Date) -> Command? {
        guard !isEnding, !isPending(at: now) else { return nil }
        if let lastToggle {
            let elapsed = now.timeIntervalSince(lastToggle)
            if elapsed >= 0 && elapsed < StartCountdown.minimumTapDelay { return nil }
        }
        let target = !isPaused
        pendingPause = target
        pendingSince = now
        lastToggle = now
        return target ? .pause : .resume
    }

    /// HealthKit-Delegate: neuer bestätigter Zustand. true = er war angefordert (Haptik kam schon beim Tipp).
    @discardableResult
    mutating func confirm(paused: Bool) -> Bool {
        let requested = pendingPause == paused
        isPaused = paused
        pendingPause = nil
        pendingSince = nil
        return requested
    }

    /// Bestätigtes Beenden. nil = läuft schon (Doppeltipp, zweiter Dialog, automatisches Ende).
    mutating func requestEnd() -> Command? {
        guard !isEnding else { return nil }
        isEnding = true
        pendingPause = nil
        pendingSince = nil
        return .end
    }
}

/// Speichern genau einmal: Der Delegate kann „beendet“ mehrfach melden – nur der erste Abschluss zählt.
nonisolated struct FinishGate: Equatable, Sendable {
    private(set) var started = false

    mutating func begin() -> Bool {
        guard !started else { return false }
        started = true
        return true
    }

    /// Wächter nach dem Beenden (E46): selbst speichern nur, wenn noch „Wird gespeichert …“ läuft, es dieselbe Session ist
    /// (ein neues Workout darf ein alter Wächter nie abschließen) und noch niemand mit dem Speichern begonnen hat.
    func watchdogMayFinish(isEnding: Bool, sameSession: Bool) -> Bool {
        isEnding && sameSession && !started
    }
}

/// Rückkehr zum Startmenü (Phase 12.7, E56): „Fertig“ bzw. „OK“ liegt dort, wo im Startmenü eine Einheit startet. Der
/// zweite Tipp eines Doppeltipps soll keinen Countdown auslösen – dieselbe kurze Frist wie beim Sofortstart, gemessen ab
/// der Rückkehr. Ohne bekannte Rückkehr (App-Start) oder bei zurückgesprungener Uhr kein Warten.
nonisolated enum MenuLock {
    static let duration = StartCountdown.minimumTapDelay

    static func allowsStart(returnedAt: Date?, now: Date) -> Bool {
        guard let returnedAt else { return true }
        let elapsed = now.timeIntervalSince(returnedAt)
        return elapsed < 0 || elapsed >= duration
    }
}

/// Sperre der RPE-Abfrage nach dem Beenden (Phase 11.2): Das Raster erscheint unter dem Finger, der gerade „Beenden“
/// bestätigt hat – ein Doppeltipp soll keine Bewertung setzen. Gemessen ab dem bestätigten Beenden, nicht ab dem
/// Erscheinen: Hat das Speichern schon länger gedauert, ist die Abfrage sofort bereit und kein Tipp geht verloren.
nonisolated enum RatingLock {
    static let duration: TimeInterval = 1

    /// Restliche Sperrzeit. Ohne bekannten Tipp (Ende durch das System) ab dem Erscheinen; springt die Uhr zurück,
    /// gilt die volle (kurze) Sperre statt einer unbegrenzten.
    static func remaining(endRequested: Date?, shown: Date, now: Date) -> TimeInterval {
        let elapsed = now.timeIntervalSince(endRequested ?? shown)
        guard elapsed >= 0 else { return duration }
        return max(0, duration - elapsed)
    }
}
