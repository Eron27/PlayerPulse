import Foundation

/// Submaximaler Lauftest, Protokoll v1 (E40) – angelehnt an Buchheit et al. 2012 (hochtrainierte 15-jährige Fußballer:
/// 5 min bei 9 km/h, Belastungs-HF am Ende, Erholung im Sitzen). Feldvariante als 20-m-Pendellauf im Takt der Watch: ohne
/// Laufbahn und ohne GPS machbar (Pendelformate sind bei Team-Submax-Tests üblich, Shushan et al. 2023). Ein anderes Tempo
/// oder eine andere Dauer wäre ein neues Protokoll – nie in dieselbe Linie mischen. Persönlicher Trend, keine Gesundheitsaussage.
nonisolated enum SubmaxProtocol {
    static let id = "submax.v1"
    static let version = 1
    /// Zeit, um sich am ersten Hütchen aufzustellen.
    static let countdown: TimeInterval = 10
    static let run: TimeInterval = 300
    /// Direkt nach dem Lauf hinsetzen und sitzen bleiben – länger als das Erholungsfenster, damit Aufstehen nicht hineinfällt.
    static let recovery: TimeInterval = 75
    /// m/s (9 km/h)
    static let speed = 9.0 / 3.6
    /// m zwischen den Hütchen.
    static let shuttle = 20.0
    /// s je Strecke – im Takt der Watch-Haptik (8 s).
    static var beat: TimeInterval { shuttle / speed }
    static var total: TimeInterval { countdown + run + recovery }
    /// Belastungs-HF = Ø der letzten 60 s des Laufs (HF im Gleichgewicht nach 3–4 min).
    static let exerciseWindow: TimeInterval = 60
    /// HF-Erholung = Belastungs-HF − Ø HF 55–65 s nach Laufende.
    static let recoveryWindow: ClosedRange<TimeInterval> = 55...65
    /// Mindestens so viele HF-Werte im Erholungsfenster, sonst keine HF-Erholung.
    static let minimumRecoverySamples = 2
}

nonisolated extension SubmaxProtocol {
    enum Stage: Equatable {
        case countdown(remaining: TimeInterval)
        /// Strecke 1…38 (20 m je 8 s) und Restzeit des Laufs.
        case run(shuttle: Int, remaining: TimeInterval)
        case recovery(remaining: TimeInterval)
        case done
    }

    enum Signal: Equatable {
        /// 3-2-1 vor dem Start.
        case countdownTick
        case runStart, turn, runEnd, finished
    }

    /// Abschnitt zum Zeitpunkt seit Workout-Start.
    static func stage(at elapsed: TimeInterval) -> Stage {
        if elapsed < countdown { return .countdown(remaining: countdown - elapsed) }
        let running = elapsed - countdown
        if running < run { return .run(shuttle: Int(running / beat) + 1, remaining: run - running) }
        let resting = running - run
        return resting < recovery ? .recovery(remaining: recovery - resting) : .done
    }

    /// Signale im Intervall (previous, current] – jedes genau einmal, auch wenn der Timer einmal verspätet feuert.
    static func signals(after previous: TimeInterval, upTo current: TimeInterval) -> [Signal] {
        var marks: [(time: TimeInterval, signal: Signal)] = (1...3).map { (countdown - Double($0), .countdownTick) }
        marks.append((countdown, .runStart))
        marks += (1..<Int((run / beat).rounded(.up))).map { (countdown + Double($0) * beat, .turn) }
        marks += [(countdown + run, .runEnd), (total, .finished)]
        return marks.sorted { $0.time < $1.time }.filter { $0.time > previous && $0.time <= current }.map(\.signal)
    }
}

nonisolated struct SubmaxResult: Equatable, Sendable {
    /// bpm, Ø der letzten 60 s des Laufs.
    let exerciseHR: Double
    /// bpm-Abfall 60 s nach Laufende; nil ohne HF-Werte in diesem Fenster.
    let recoveryDrop: Double?
    /// HF-Werte im Belastungsfenster.
    let samples: Int
}

/// Auswertung aus den HF-Werten des Test-Workouts – eine Stelle für Watch (Sofortanzeige) und iPhone (gespeicherter Test).
nonisolated enum SubmaxAnalysis {
    /// Die Watch misst im Workout etwa alle 5 s – unter 6 Werten in 60 s ist die Belastungs-HF nicht belastbar.
    static let minimumSamples = 6
    static let validBPM = 30.0...230

    /// `start` = Workout-Beginn (inklusive Countdown). nil bei zu wenigen HF-Werten.
    static func analyze(samples: [(date: Date, bpm: Double)], start: Date) -> SubmaxResult? {
        let runEnd = start.addingTimeInterval(SubmaxProtocol.countdown + SubmaxProtocol.run)
        let valid = samples.filter { validBPM.contains($0.bpm) }
        let exercise = valid.filter { $0.date >= runEnd.addingTimeInterval(-SubmaxProtocol.exerciseWindow) && $0.date < runEnd }
        guard exercise.count >= minimumSamples else { return nil }
        let exerciseHR = exercise.reduce(0) { $0 + $1.bpm } / Double(exercise.count)
        let window = SubmaxProtocol.recoveryWindow
        let recovery = valid.filter {
            $0.date >= runEnd.addingTimeInterval(window.lowerBound) && $0.date <= runEnd.addingTimeInterval(window.upperBound)
        }
        let drop = recovery.count < SubmaxProtocol.minimumRecoverySamples
            ? nil : exerciseHR - recovery.reduce(0) { $0 + $1.bpm } / Double(recovery.count)
        return SubmaxResult(exerciseHR: exerciseHR, recoveryDrop: drop, samples: exercise.count)
    }
}
