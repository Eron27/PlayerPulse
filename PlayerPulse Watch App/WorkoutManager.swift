import HealthKit
import Observation
import SwiftUI
import WatchConnectivity
import WatchKit

@Observable
final class WorkoutManager: NSObject {
    static let shared = WorkoutManager()

    enum Phase {
        case idle
        /// 3-2-1 vor dem Start (E42) – noch kein Workout, Abbrechen hinterlässt nichts.
        case countdown(SessionType)
        case starting, running
        /// Beenden bestätigt – HealthKit speichert noch (E46). Sichtbarer Zustand statt weiterlaufender Live-Seiten.
        case ending
        /// Workout ist gespeichert, jetzt fragt die Uhr nach der eigenen Einschätzung (RPE).
        case rating(Summary)
        case summary(Summary)
    }

    struct Summary {
        /// HealthKit-UUID des gespeicherten Workouts – Verbindung zur RPE-Bewertung.
        let workoutID: UUID?
        let startDate: Date
        let type: SessionType
        let duration: TimeInterval
        let distance: Double // m
        let energy: Double // kcal
        let averageHR: Double?
        let maxHR: Double?
        /// nil = keine HF-Messung.
        let load: Double?
        /// Nur bei Spielen: erfasste Zeitpunkte (Anzeige in der Zusammenfassung).
        let timeline: MatchTimeline?
        /// Gerätetest: GPS-Punkte der Route und ob Standortzugriff bestand.
        let gpsPoints: Int
        let gpsAllowed: Bool
        var rpe: Int?
        /// Leistungstest (E40): ohne RPE und ohne GPS; Auswertung sofort auf der Uhr, gespeichert am iPhone.
        var isTest = false
        var submax: SubmaxResult?
        /// Sensor-Prototyp (E41), nur im Messmodus.
        var motion: MotionRecording?

        /// m/s; nil ohne Distanz.
        var averageSpeed: Double? { WorkoutManager.averageSpeed(distance: distance, duration: duration) }
    }

    /// Nur der Manager wechselt die Phase; `internal(set)` allein, damit Tests Bewertung und Zusammenfassung ohne
    /// HealthKit-Session erreichen.
    internal(set) var phase = Phase.idle
    /// Angeforderte vs. bestätigte Pause und laufendes Beenden (E46) – ein Tipp wirkt sofort, ein zweiter macht nichts rückgängig.
    private(set) var controls = WorkoutControls()
    private(set) var finishGate = FinishGate()
    /// Zeitpunkt des bestätigten Beendens – die RPE-Sperre zählt ab hier (`RatingLock`); nil = Ende durch das System.
    private(set) var endRequestedAt: Date?
    /// Zeitpunkt der Rückkehr ins Startmenü (Fertig, OK) – kurze Doppeltipp-Frist (`MenuLock`, E56).
    private(set) var returnedAt: Date?
    /// Laufender Start-Countdown (E42).
    private(set) var countdown: StartCountdown?
    private var countdownTimer: Timer?
    private var countdownStage: StartCountdown.Stage?
    /// Hinweis ohne Fehler, z. B. „Fehlstart – nicht gespeichert“.
    var notice: String?
    private(set) var sessionType = SessionType.training
    /// Laufender Leistungstest (Protokoll-ID, E40); nil = normale Einheit.
    private(set) var test: String?
    private var testTimer: Timer?
    private var testElapsed: TimeInterval = 0
    private(set) var heartRate: Double = 0
    private(set) var energy: Double = 0
    private(set) var distance: Double = 0
    private(set) var load: Double = 0
    private(set) var isPaused = false
    /// m/s, live aus den GPS-Punkten (`SpeedAnalysis.live`); nil = kein GPS.
    private(set) var currentSpeed: Double?
    private(set) var topSpeed: Double?
    private var recentSpeeds: [SpeedSample] = []
    /// Live-Sprints (vorläufig, E36); nil ohne Bestgeschwindigkeit vom iPhone – dann keine Sprintwerte, nichts geschätzt.
    private(set) var sprints: LiveSprints?
    /// Pausen dieses Workouts – deren GPS-Punkte zählen live nirgends (wie am iPhone, `WorkoutPauses`).
    private var pauses: [DateInterval] = []
    private var pausedAt: Date?
    /// Welche Werte auf welcher Seite stehen – vom iPhone, lokal gesichert, sonst Standard. Darf sich im Training ändern.
    private(set) var display = WorkoutDisplay(context: PhoneContext.stored) ?? .standard
    /// Ausschnitt für die Live-Geschwindigkeit – lang genug für die Fahrzeugregel (> 10 s).
    static let liveSpeedWindow: TimeInterval = 30
    /// Laufende Match-Timeline (nur Spiel/Testspiel). Die ID der Einheit ist bis zum Speichern ein Platzhalter –
    /// die Workout-UUID gibt es erst nach finishWorkout.
    private(set) var timeline: MatchTimeline?
    var errorMessage: String?

    private(set) var builder: HKLiveWorkoutBuilder?
    private let healthStore = HKHealthStore()
    private var session: HKWorkoutSession?
    private let route = RouteRecorder()
    /// Sensor-Prototyp (E41): nur im Messmodus A/B aktiv, nie bei Leistungstests.
    private let motion = MotionRecorder()
    private var samples: [TrainingLoad.Sample] = []
    /// Zentrale HFmax (E35): vom iPhone aufgelöst (Test → gemessen → 220 − Alter), sonst hier 220 − Alter; nil = keine Zonen.
    private(set) var maxHRReference: Reference<Double>?
    private var maxHR: Double { TrainingLoad.maxHR(maxHRReference) }
    /// Laufende Timeline übersteht einen App-Absturz (recover liest sie zurück).
    private static let timelineKey = "matchTimelineInProgress"

    /// Countdown 3 → 2 → 1 → START, danach `start` (E42). Ein Tipp (`startNow`) startet sofort, `cancelCountdown` bricht ab.
    func prepare(_ type: SessionType, at now: Date = .now) {
        guard case .idle = phase, MenuLock.allowsStart(returnedAt: returnedAt, now: now) else { return }
        phase = .countdown(type)
        countdown = StartCountdown(begin: now)
        countdownStage = nil
        tickCountdown()
        countdownTimer?.invalidate()
        countdownTimer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tickCountdown() }
        }
    }

    /// Tipp auf die Countdown-Anzeige: sofort starten – derselbe Start wie nach 1-2-3.
    func startNow() {
        guard case .countdown(let type) = phase, countdown?.startNow(at: .now) == true else { return }
        launch(type)
    }

    /// Abbruch vor dem Start: kein Workout, keine Health-Einheit, keine RPE, nichts gespeichert.
    func cancelCountdown(at now: Date = .now) {
        guard case .countdown = phase, countdown?.cancel(at: now) == true else { return }
        stopCountdown()
        phase = .idle
        noteReturn(at: now)
    }

    /// Health-Freigabe schon im Startmenü anfragen (Phase 12.9) – nicht erst mitten in „Startet …“ nach dem Countdown.
    /// Ist sie schon erteilt oder abgelehnt, passiert nichts.
    func requestHealthAccess() async {
        try? await HealthAccess.requestIfNeeded(healthStore)
    }

    private func tickCountdown() {
        guard case .countdown(let type) = phase, var current = countdown else { return }
        let stage = current.stage(at: .now)
        if stage != countdownStage, case .count = stage {
            WKInterfaceDevice.current().play(.click)
        }
        countdownStage = stage
        if current.tick(at: .now) {
            countdown = current
            launch(type)
        } else {
            countdown = current
        }
    }

    private func launch(_ type: SessionType) {
        stopCountdown()
        WKInterfaceDevice.current().play(.start)
        Task { await start(type) }
    }

    private func stopCountdown() {
        countdownTimer?.invalidate()
        countdownTimer = nil
        countdown = nil
        countdownStage = nil
    }

    func start(_ type: SessionType, test: String? = nil) async {
        switch phase {
        case .idle, .countdown: break
        default: return
        }
        stopCountdown() // auch bei direktem Start: kein Countdown-Timer läuft weiter
        phase = .starting
        sessionType = type
        self.test = test
        UserDefaults.standard.set(type.rawValue, forKey: PlayerPulseMetadata.sessionType)
        heartRate = 0; energy = 0; distance = 0; load = 0; samples = []
        isPaused = false; currentSpeed = nil; topSpeed = nil; recentSpeeds = []; pauses = []; pausedAt = nil
        controls = WorkoutControls(); finishGate = FinishGate(); endRequestedAt = nil
        sprints = test == nil ? LiveSprints.best(context: PhoneContext.stored).map(LiveSprints.init(best:)) : nil
        do {
            try await HealthAccess.requestIfNeeded(healthStore)
            maxHRReference = resolveMaxHR()
            let configuration = HKWorkoutConfiguration()
            configuration.activityType = .soccer
            configuration.locationType = .outdoor
            let session = try HKWorkoutSession(healthStore: healthStore, configuration: configuration)
            attach(session)
            let start = Date()
            session.startActivity(with: start)
            try await builder?.beginCollection(at: start)
            // Schon jetzt am Workout speichern: übersteht einen App-Absturz (recover liest sie zurück).
            try await builder?.addMetadata(SessionMetadata(type: type, test: test).healthKitMetadata)
            // Phase 12.7: Endet oder scheitert die Session, während hier noch gewartet wurde, hat `finish` schon abgeschlossen
            // (verworfen bzw. gespeichert) – dann nicht als „läuft“ weitermachen: das wäre eine Live-Ansicht ohne Session,
            // in der sich nichts mehr beenden lässt.
            guard self.session === session, !finishGate.started else { return }
            // Test: kein GPS – der Takt kommt von der Uhr, Sprintzeiten nie aus GPS (E40).
            if let builder, test == nil { route.start(for: builder, at: start) }
            // Spiel: Workout-Start = Aufwärmbeginn, den Anpfiff setzt erst der Button (E31). Testspiel: kein Aufwärmen – der
            // Workout-Start ist der Anpfiff (E59).
            setTimeline(test == nil ? MatchTimeline.started(type: type, at: start) : nil)
            if test != nil { startTestTimer(from: 0) }
            motion.begin(mode: test == nil ? MotionRecorder.mode : .off, workoutStart: start)
            phase = .running
        } catch {
            errorMessage = error.localizedDescription
            stopTestTimer()
            motion.discard()
            self.test = nil
            setTimeline(nil)
            route.stop()
            session?.end()
            session = nil
            builder = nil
            phase = .idle
        }
    }

    /// Bestätigtes Beenden (E46): sofort „Wird gespeichert …“ und Haptik, genau einmal – weitere Tipps, ein zweiter Dialog
    /// oder das automatische Testende laufen ins Leere. HealthKit meldet das Ende danach per Delegate → `finish`.
    func end(haptic: Bool = true) {
        guard let session, case .running = phase, controls.requestEnd() != nil else { return }
        phase = .ending
        if haptic { WKInterfaceDevice.current().play(.click) }
        let requested = Date.now
        endRequestedAt = requested
        session.end()
        // Wächter: Meldet HealthKit kein „beendet“ (Fehler, verlorener Delegate), selbst speichern – nie hängen bleiben,
        // nie ein Workout ohne Speichern oder Verwerfen zurücklassen. FinishGate verhindert doppeltes Speichern.
        // Nur für DIESE Session (Phase 11.3): Endet ein nächstes Workout innerhalb von 10 s, darf der alte Wächter es nicht
        // mit seinem alten Zeitpunkt abschließen.
        Task {
            try? await Task.sleep(for: .seconds(Self.endWatchdog))
            if finishGate.watchdogMayFinish(isEnding: phase.isEnding, sameSession: self.session === session) { await finish(at: requested) }
        }
    }

    /// So lange wartet „Wird gespeichert …“ auf HealthKits „beendet“, bevor die Watch selbst abschließt.
    static let endWatchdog: TimeInterval = 10

    /// Angezeigter Pausenzustand: sofort der angeforderte, bis HealthKit bestätigt (höchstens `confirmationTimeout`).
    var displayedPaused: Bool { controls.displayedPaused(at: .now) }

    /// Pause/Fortsetzen wie in der Workout-App (Dauer und Messung ruhen). Im Spiel zusätzlich ein Pause-Marker in der
    /// Timeline (E30) – die Spieluhr richtet sich weiter nach Anpfiff/Halbzeit. Haptik sofort beim Tipp; ein zweiter Tipp,
    /// solange HealthKit noch nicht bestätigt hat, wird ignoriert statt den Wechsel rückgängig zu machen.
    func togglePause() {
        guard let session, case .running = phase, let command = controls.togglePause(at: .now) else { return }
        WKInterfaceDevice.current().play(command == .pause ? .stop : .start)
        AccessibilityNotification.Announcement(command == .pause ? String(localized: "Pausiert") : String(localized: "Fortgesetzt")).post()
        if command == .pause {
            session.pause()
            append(.pause)
        } else {
            session.resume()
        }
        // Bestätigt HealthKit nicht, gilt nach Ablauf wieder der bestätigte Zustand – Anzeige dann neu zeichnen.
        Task {
            try? await Task.sleep(for: .seconds(WorkoutControls.confirmationTimeout + 0.1))
            // Nicht bestätigt (Phase 12.9): spürbar und hörbar zurück – nie still „läuft“, obwohl man Pause erwartet.
            if controls.expire(at: .now) {
                WKInterfaceDevice.current().play(.failure)
                AccessibilityNotification.Announcement(command == .pause ? String(localized: "Pause nicht übernommen") : String(localized: "Fortsetzen nicht übernommen")).post()
            }
        }
    }

    /// Tipps kurz nach dem letzten Zeitpunkt gelten als Doppeltipp (Schweiß, Handschuh): Nach „Halbzeit“ liegt „2. Halbzeit“
    /// genau unter dem Finger – ohne Sperre stünde der Wiederanpfiff 0,3 s nach dem Halbzeitpfiff, und das ist gültig.
    static let doubleTapInterval: TimeInterval = 3

    /// Zeitpunkt im Spiel festhalten (Anpfiff, Halbzeit, 2. Halbzeit, Pause). Nur eine Markierung: Das Workout läuft weiter,
    /// Dauer und Belastung ändern sich nicht (E30). Unzulässige Tipps (z. B. doppelte Halbzeit) filtert die Auswertung.
    func mark(_ kind: MatchTimeline.Event.Kind) {
        guard let last = timeline?.events.last?.date, Date.now.timeIntervalSince(last) >= Self.doubleTapInterval else { return }
        append(kind)
        WKInterfaceDevice.current().play(.success)
        AccessibilityNotification.Announcement(String(localized: "Zeitpunkt erfasst")).post()
    }

    /// Abpfiff (bestätigt, daher ohne Doppeltipp-Sperre) → wie gewohnt beenden → speichern → RPE → Zusammenfassung.
    /// Ohne Abpfiff (Auswechslung, Verletzung, Abbruch): `end()` – die Timeline zeigt dann „Abpfiff nicht erfasst“.
    func endMatch() {
        // Nur während das Spiel läuft – kein zweiter Abpfiff hinter dem ersten, während gespeichert wird.
        guard case .running = phase, !controls.isEnding else { return }
        append(.matchEnd)
        end()
    }

    private func append(_ kind: MatchTimeline.Event.Kind) {
        guard var timeline else { return }
        timeline.events.append(.init(date: .now, kind: kind, source: .watch))
        setTimeline(timeline)
    }

    /// „Fertig“: zurück ins Startmenü – genau einmal, nur aus der Zusammenfassung (ein zweiter Tipp tut nichts).
    func reset(at now: Date = .now) {
        guard case .summary = phase else { return }
        phase = .idle
        noteReturn(at: now)
    }

    /// Startmenü wird wieder sichtbar (auch nach „OK“ eines Hinweises) – ab hier zählt die Doppeltipp-Frist.
    func noteReturn(at now: Date = .now) {
        returnedAt = now
    }

    /// Bewertung (oder Überspringen mit nil) → über den Ausgang ans iPhone → Zusammenfassung.
    func rate(_ rpe: Int?) {
        guard case .rating(var summary) = phase else { return }
        WKInterfaceDevice.current().play(.click) // Tipp angekommen – die Zusammenfassung folgt sofort
        if let rpe, let workoutID = summary.workoutID,
           let feedback = TrainingFeedback(workoutID: workoutID, rpe: rpe, date: summary.startDate, type: summary.type) {
            Outboxes.feedback.send(feedback)
            summary.rpe = rpe
        }
        phase = .summary(summary)
    }

    /// Wird nach einem Absturz der App mitten im Training vom System aufgerufen.
    func recover() async {
        do {
            guard let session = try await healthStore.recoverActiveWorkoutSession() else { return }
            stopCountdown() // ein gleichzeitig laufender Countdown darf kein zweites Workout starten
            maxHRReference = resolveMaxHR()
            sprints = LiveSprints.best(context: PhoneContext.stored).map(LiveSprints.init(best:))
            attach(session)
            controls = WorkoutControls(); finishGate = FinishGate(); endRequestedAt = nil
            setPaused(session.state == .paused, at: .now, haptic: false) // Pausenbeginn unbekannt → ab jetzt
            // Live-Belastung nach dem Neustart nicht bei 0 beginnen: bisherige HF-Werte aus Health nachladen.
            if let start = builder?.startDate, let stored = await heartRateSamples(from: start, to: .now), !stored.isEmpty {
                samples = stored
                load = TrainingLoad.edwards(stored, maxHR: maxHR)
            }
            // Primär aus dem wiederhergestellten Workout; lokal gemerkte Art als Rückfall (auf dem Gerät noch unbestätigt).
            let stored = builder?.metadata[PlayerPulseMetadata.sessionType] as? String
                ?? UserDefaults.standard.string(forKey: PlayerPulseMetadata.sessionType)
            sessionType = stored.flatMap(SessionType.init(rawValue:)) ?? .training
            test = builder?.metadata[PlayerPulseMetadata.testProtocol] as? String
            // Bis zum Absturz erfasste Spielzeitpunkte weiterführen.
            let saved = UserDefaults.standard.data(forKey: Self.timelineKey).flatMap { try? JSONDecoder().decode(MatchTimeline.self, from: $0) }
            // Absturz vor dem ersten Speichern: Aufwärmbeginn = Workout-Start, wie beim normalen Start (Anpfiff unbekannt).
            let started = builder?.startDate.flatMap { MatchTimeline.started(type: sessionType, at: $0) }
            setTimeline(sessionType.isMatch && test == nil ? saved ?? started : nil)
            // Route weiterführen: seriesBuilder liefert vermutlich die bestehende Route (auf dem Gerät prüfen).
            if let builder, test == nil { route.start(for: builder, at: .now) }
            if test != nil {
                sprints = nil
                // Takt ab jetzt weiter – verpasste Signale nicht nachholen.
                startTestTimer(from: builder?.startDate.map { Date.now.timeIntervalSince($0) } ?? 0)
            }
            phase = .running
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    /// Takt des Submax-Laufs (E40): 3-2-1, Start, jede Wende (alle 8 s), Laufende; nach der Erholungsminute endet das Workout
    /// von selbst. Zeitbasis ist der Workout-Start – derselbe Bezug wie die Auswertung, der Takt driftet nicht.
    private func startTestTimer(from elapsed: TimeInterval) {
        testElapsed = elapsed
        testTimer?.invalidate()
        testTimer = Timer.scheduledTimer(withTimeInterval: 0.2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tickTest() }
        }
    }

    private func stopTestTimer() {
        testTimer?.invalidate()
        testTimer = nil
    }

    private func tickTest() {
        guard let start = builder?.startDate else { return }
        let elapsed = Date.now.timeIntervalSince(start)
        let device = WKInterfaceDevice.current()
        for signal in SubmaxProtocol.signals(after: testElapsed, upTo: elapsed) {
            switch signal {
            case .countdownTick: device.play(.click)
            case .runStart: device.play(.start)
            case .turn: device.play(.directionUp)
            case .runEnd: device.play(.stop)
            case .finished:
                device.play(.success)
                stopTestTimer()
                end(haptic: false) // .success reicht – keine zweite Haptik
            }
        }
        testElapsed = max(testElapsed, elapsed) // Uhrzeit springt zurück → Signale nicht doppelt
    }

    private func setTimeline(_ timeline: MatchTimeline?) {
        self.timeline = timeline
        UserDefaults.standard.set(timeline.flatMap { try? JSONEncoder().encode($0) }, forKey: Self.timelineKey)
    }

    /// Punkte aus Pausen (auch verspätet gelieferte) fallen vorher weg – GPS läuft in der Pause weiter.
    private func recordSpeeds(_ new: [SpeedSample]) {
        let paused = pauses + [pausedAt.map { DateInterval(start: $0, end: .distantFuture) }].compactMap { $0 }
        let active = new.filter { !WorkoutPauses.isPaused($0.date, in: paused) }
        motion.note(active)
        guard let newest = active.map(\.date).max() else { return }
        recentSpeeds = (recentSpeeds + active).filter { newest.timeIntervalSince($0.date) <= Self.liveSpeedWindow }
        let live = SpeedAnalysis.live(recentSpeeds)
        currentSpeed = live.current
        if let top = live.top { topSpeed = max(topSpeed ?? 0, top) }
        sprints?.update(recentSpeeds)
    }

    /// Wechsel spürbar machen: Eine unbemerkte Pause kostet Sprintdaten (GPS-Punkte darin zählen nicht).
    private func setPaused(_ paused: Bool, at date: Date, haptic: Bool = true) {
        // Selbst angefordert → Haptik kam schon beim Tipp; nur fremde Wechsel (System) hier spürbar machen.
        let requested = controls.confirm(paused: paused)
        if haptic, paused != isPaused, !requested { WKInterfaceDevice.current().play(paused ? .stop : .start) }
        if paused, pausedAt == nil {
            pausedAt = date
            currentSpeed = nil
        } else if !paused, let start = pausedAt {
            pauses.append(DateInterval(start: start, end: max(start, date)))
            pausedAt = nil
        }
        isPaused = paused
    }

    /// Neuer Stand vom iPhone: lokal sichern; die Anzeige gilt sofort (auch im Training). HFmax und Sprintschwelle
    /// bleiben bis zum Ende des laufenden Workouts, damit sich Werte nicht mitten in der Einheit verschieben.
    func apply(_ context: [String: Any]) {
        guard !context.isEmpty else { return }
        PhoneContext.store(context)
        if let display = WorkoutDisplay(context: context) { self.display = display }
    }

    /// m/s aus HealthKit-Distanz und -Dauer (beide ohne Pausen); nil ohne Distanz – live und in der Zusammenfassung.
    static func averageSpeed(distance: Double, duration: TimeInterval) -> Double? {
        duration > 0 && distance > 0 ? distance / duration : nil
    }

    private func attach(_ session: HKWorkoutSession) {
        let builder = session.associatedWorkoutBuilder()
        builder.dataSource = HKLiveWorkoutDataSource(healthStore: healthStore, workoutConfiguration: session.workoutConfiguration)
        session.delegate = self
        builder.delegate = self
        route.onSamples = { [weak self] in self?.recordSpeeds($0) }
        self.session = session
        self.builder = builder
    }

    private func resolveMaxHR() -> Reference<Double>? {
        MaxHeartRate.reference(context: PhoneContext.stored)
            ?? MaxHeartRate.resolve(test: nil, testDate: nil, workoutMaxima: [], age: age())
    }

    private func age() -> Int? {
        let calendar = Calendar(identifier: .gregorian)
        guard let components = try? healthStore.dateOfBirthComponents(),
              let birth = calendar.date(from: components) else { return nil }
        return calendar.dateComponents([.year], from: birth, to: .now).year
    }

    private func record(_ sample: TrainingLoad.Sample?, energy: Double?, distance: Double?) {
        // Nur Live-Anzeige: pro Callback kommt nur der letzte HF-Wert an. Der finale Wert entsteht in finish(at:).
        if let sample, sample.date > (samples.last?.date ?? .distantPast) {
            samples.append(sample)
            heartRate = sample.bpm
            motion.note(heartRate: sample.bpm, at: sample.date)
            load = TrainingLoad.edwards(samples, maxHR: maxHR)
        }
        if let energy { self.energy = energy }
        if let distance { self.distance = distance }
    }

    private func finish(at date: Date) async {
        // Genau einmal speichern – auch wenn HealthKit „beendet“ mehrfach meldet.
        guard let builder, finishGate.begin() else { return }
        // Ende ohne eigenen Tipp (System, Wasser-Sperre o. Ä.) – auch schon während „Startet …“ (Phase 12.9).
        switch phase {
        case .running, .starting: phase = .ending
        default: break
        }
        route.stop()
        stopTestTimer()
        motion.stopSensors()
        // Fehlstart (E42): zu kurz für eine echte Einheit → verwerfen, ohne Workout, RPE, Belastung oder Timeline.
        // Gemessen am bestätigten Tipp (Phase 12.7), nicht an HealthKits verspäteter Meldung: Wer bei 9,8 s beendet, hat
        // einen Fehlstart – auch wenn „beendet“ erst bei 10,1 s ankommt. Ohne eigenen Tipp (System) zählt dessen Zeitpunkt.
        if WorkoutLifecycle.outcome(activeDuration: builder.elapsedTime(at: min(endRequestedAt ?? date, date))) == .discard {
            try? await builder.endCollection(at: date)
            builder.discardWorkout()
            motion.discard()
            // Ein Fehler-Hinweis hat Vorrang – nie zwei Hinweise übereinander.
            if errorMessage == nil {
                notice = endRequestedAt == nil
                    ? String(localized: "Workout vom System beendet – unter \(Int(WorkoutLifecycle.minimumDuration)) s, nicht gespeichert.")
                    : String(localized: "Fehlstart – unter \(Int(WorkoutLifecycle.minimumDuration)) s, nicht gespeichert.")
            }
            phase = .idle
            setTimeline(nil)
            test = nil
            session = nil
            self.builder = nil
            return
        }
        do {
            try await builder.endCollection(at: date)
            var stored: [TrainingLoad.Sample] = []
            if let start = builder.startDate {
                stored = await heartRateSamples(from: start, to: date) ?? []
            }
            if !stored.isEmpty {
                load = TrainingLoad.edwards(stored, maxHR: maxHR)
            }
            // Ganz ohne HF-Messung keine Belastung schreiben: nil statt 0, damit „nicht gemessen“ erkennbar bleibt.
            let finalLoad = stored.isEmpty && samples.isEmpty ? nil : load.rounded()
            try await builder.addMetadata(SessionMetadata(type: sessionType, load: finalLoad, test: test).healthKitMetadata)
            let workout = try await builder.finishWorkout()
            let hr = builder.statistics(for: HKQuantityType(.heartRate))
            let summary = Summary(
                workoutID: workout?.uuid,
                startDate: builder.startDate ?? date,
                type: sessionType,
                duration: builder.elapsedTime,
                distance: distance,
                energy: energy,
                averageHR: hr?.averageQuantity()?.doubleValue(for: .bpm),
                maxHR: hr?.maximumQuantity()?.doubleValue(for: .bpm),
                load: finalLoad,
                timeline: timeline,
                gpsPoints: route.pointCount,
                gpsAllowed: route.isAuthorized,
                isTest: test != nil,
                // Dieselbe Auswertung wie am iPhone (Shared) – dort wird aus Apple Health gespeichert.
                submax: test == SubmaxProtocol.id
                    ? SubmaxAnalysis.analyze(samples: (stored.isEmpty ? samples : stored).map { ($0.date, $0.bpm) }, start: builder.startDate ?? date)
                    : nil,
                motion: motion.end(workoutID: workout?.uuid,
                                   pauses: pauses + [pausedAt.map { DateInterval(start: $0, end: max($0, date)) }].compactMap { $0 },
                                   endDate: date)
            )
            // Timeline an die Einheit hängen (Workout-UUID) und wie die RPE über den Ausgang ans iPhone.
            if let timeline, let workoutID = workout?.uuid {
                Outboxes.timeline.send(MatchTimeline(id: timeline.id, activitySessionID: workoutID, events: timeline.events))
            }
            // Ohne Workout-ID ließe sich eine Bewertung nicht zuordnen – dann direkt zur Zusammenfassung. Tests ohne RPE.
            phase = summary.workoutID == nil || summary.isTest ? .summary(summary) : .rating(summary)
        } catch {
            errorMessage = String(localized: "Training konnte nicht gespeichert werden.")
            motion.discard()
            phase = .idle
        }
        setTimeline(nil)
        test = nil
        session = nil
        self.builder = nil
    }

    /// Alle HF-Werte der Einheit aus Apple Health – vollständig auch nach gebündelten Callbacks oder recover().
    private func heartRateSamples(from start: Date, to end: Date) async -> [TrainingLoad.Sample]? {
        let query = HKSampleQueryDescriptor(
            predicates: [.quantitySample(type: HKQuantityType(.heartRate), predicate: HKQuery.predicateForSamples(withStart: start, end: end))],
            sortDescriptors: [SortDescriptor(\.startDate)]
        )
        return try? await query.result(for: healthStore).map {
            TrainingLoad.Sample(date: $0.startDate, bpm: $0.quantity.doubleValue(for: .bpm))
        }
    }
}

extension WorkoutManager: HKWorkoutSessionDelegate {
    nonisolated func workoutSession(_ session: HKWorkoutSession, didChangeTo toState: HKWorkoutSessionState, from fromState: HKWorkoutSessionState, date: Date) {
        Task { @MainActor in
            // Nur die aktuelle Session – ein verspätetes „beendet“ einer gescheiterten Start-Session beendet kein neues Workout.
            guard session === self.session else { return }
            // Ende aus der Pause ist kein „Fortsetzen“ – keine .start-Haptik; die Ende-Haptik kam schon beim Tipp.
            setPaused(toState == .paused, at: date, haptic: toState != .ended)
            if toState == .ended { await finish(at: date) }
        }
    }

    nonisolated func workoutSession(_ session: HKWorkoutSession, didFailWithError error: Error) {
        let message = error.localizedDescription
        let id = ObjectIdentifier(session)
        Task { @MainActor in
            // Nur die aktuelle Session – der verspätete Fehler einer alten darf im neuen Training keinen Alert zeigen.
            guard self.session.map(ObjectIdentifier.init) == id else { return }
            // Im laufenden Training sagen, was zu tun ist – die Werte kommen danach nicht mehr (Phase 12.9).
            if case .running = phase { errorMessage = message + String(localized: " Bitte Training beenden.") } else { errorMessage = message }
            // Kein Abräumen hier: Beim Beenden schließt der Wächter in `end()` sauber ab (speichern oder Fehlstart).
        }
    }
}

extension WorkoutManager: HKLiveWorkoutBuilderDelegate {
    nonisolated func workoutBuilderDidCollectEvent(_ workoutBuilder: HKLiveWorkoutBuilder) {}

    nonisolated func workoutBuilder(_ workoutBuilder: HKLiveWorkoutBuilder, didCollectDataOf collectedTypes: Set<HKSampleType>) {
        let hr = workoutBuilder.statistics(for: HKQuantityType(.heartRate))
        let sample = hr.flatMap { stats in
            stats.mostRecentQuantity().map { TrainingLoad.Sample(date: stats.mostRecentQuantityDateInterval()?.start ?? .now, bpm: $0.doubleValue(for: .bpm)) }
        }
        let energy = workoutBuilder.statistics(for: HKQuantityType(.activeEnergyBurned))?.sumQuantity()?.doubleValue(for: .kilocalorie())
        let distance = workoutBuilder.statistics(for: HKQuantityType(.distanceWalkingRunning))?.sumQuantity()?.doubleValue(for: .meter())
        let id = ObjectIdentifier(workoutBuilder)
        Task { @MainActor in
            // Nur der aktuelle Builder – verspätete Summen einer alten Einheit gehören nicht ins neue Workout.
            guard builder.map(ObjectIdentifier.init) == id else { return }
            record(sample, energy: energy, distance: distance)
        }
    }
}

extension WorkoutManager.Phase {
    var isEnding: Bool {
        if case .ending = self { true } else { false }
    }
}

/// Letzter Stand vom iPhone (HFmax, Bestgeschwindigkeit, Anzeige – E35/E36), lokal gesichert: WatchConnectivity liefert
/// ihn erst nach der Aktivierung, und das iPhone ist beim Training oft nicht erreichbar.
enum PhoneContext {
    private static let key = "phoneContext"

    static var stored: [String: Any] {
        UserDefaults.standard.dictionary(forKey: key) ?? [:]
    }

    static func store(_ context: [String: Any]) {
        UserDefaults.standard.set(context, forKey: key)
    }
}
