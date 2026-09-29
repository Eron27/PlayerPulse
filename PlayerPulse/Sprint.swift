import Foundation

/// Ein GPS-Punkt der Watch-Route, reduziert auf das, was die Sprintanalyse braucht (E33).
nonisolated struct SpeedSample: Equatable {
    let date: Date
    /// GPS-Geschwindigkeit von Core Location in m/s; negativ = nicht geliefert.
    let speed: Double
    /// m/s; nil oder negativ = unbekannt.
    let speedAccuracy: Double?
    /// m; negativ = ungültiger Punkt.
    let horizontalAccuracy: Double
}

/// Filter der Auswertung – die Rohdaten bleiben unverändert in Apple Health (E13), daher rückwirkend änderbar.
/// Geschwindigkeit nur aus der GPS-Geschwindigkeit (Core Location), nie aus Positionsabständen: 1-Hz-Positionsrauschen
/// (±5 m) ergäbe sonst genau die falschen Sprints, die hier ausgeschlossen werden sollen.
nonisolated enum SpeedCleaning {
    /// Bei jeder Änderung der Filter/Regeln erhöhen – dann rechnet der Cache neu.
    static let version = 1
    /// m/s (39,6 km/h): schneller läuft im Amateurfußball niemand – darüber GPS-Fehler.
    static let maxSpeed = 11.0
    static let maxHorizontalAccuracy = 20.0
    static let maxSpeedAccuracy = 2.0
    /// m/s²: ein Punkt, der gegenüber BEIDEN Nachbarn schneller springt, ist eine Einzelspitze.
    static let maxAcceleration = 6.0
    /// s: größere Lücken trennen – über eine Lücke hinweg wird nie gerechnet.
    static let maxGap: TimeInterval = 2.5
    /// Auto/Rad bei vergessenem Stopp: ab 7 m/s (25,2 km/h) länger als 10 s am Stück ist kein Fußball (Sprints dauern
    /// höchstens ~6 s) – sonst würde die Fahrt zur Bestgeschwindigkeit und löschte rückwirkend alle Sprints.
    static let vehicleSpeed = 7.0
    static let maxHighSpeedDuration: TimeInterval = 10
    /// Anfahren und Bremsen gehören zur Fahrt: angrenzende Punkte ab 5 m/s (18 km/h, Sprint-Untergrenze) fallen mit weg.
    static let vehicleShoulderSpeed = 5.0

    /// Sortiert, nur gültige Punkte, ohne Fahrzeug-Abschnitte, Werte über der Obergrenze und Einzelspitzen.
    /// Nichts wird ergänzt oder geglättet. Reihenfolge wichtig: Die Fahrzeugregel sieht auch Punkte über 11 m/s – sonst
    /// zerfiele eine schnelle Fahrt in kurze Stücke beim Anfahren/Bremsen, die als „Sprints“ übrig blieben.
    static func clean(_ samples: [SpeedSample]) -> [SpeedSample] {
        let accurate = samples.filter { sample in
            sample.speed.isFinite && sample.speed >= 0
                && sample.horizontalAccuracy.isFinite && sample.horizontalAccuracy >= 0 && sample.horizontalAccuracy <= maxHorizontalAccuracy
                && (sample.speedAccuracy.map { !$0.isFinite || $0 < 0 || $0 <= maxSpeedAccuracy } ?? true)
        }.sorted { $0.date < $1.date }
        // Gleicher Zeitstempel doppelt (z. B. zweimal gespeichert): nur der erste – sonst risse er einen Lauf auseinander.
        let unique = zip(accurate.indices, accurate).filter { $0.0 == 0 || accurate[$0.0 - 1].date != $0.1.date }.map(\.1)
        let plausible = withoutVehicle(unique).filter { $0.speed <= maxSpeed }
        return plausible.indices.filter { !isSpike($0, in: plausible) }.map { plausible[$0] }
    }

    private static func withoutVehicle(_ samples: [SpeedSample]) -> [SpeedSample] {
        var removed = Set<Int>()
        var start = 0
        while start < samples.count {
            guard samples[start].speed >= vehicleSpeed else {
                start += 1
                continue
            }
            var end = start
            while end + 1 < samples.count, samples[end + 1].speed >= vehicleSpeed, consecutive(samples[end], samples[end + 1]) { end += 1 }
            if samples[end].date.timeIntervalSince(samples[start].date) > maxHighSpeedDuration {
                var low = start, high = end
                while low > 0, samples[low - 1].speed >= vehicleShoulderSpeed, consecutive(samples[low - 1], samples[low]) { low -= 1 }
                while high + 1 < samples.count, samples[high + 1].speed >= vehicleShoulderSpeed, consecutive(samples[high], samples[high + 1]) {
                    high += 1
                }
                removed.formUnion(low...high)
            }
            start = end + 1
        }
        return samples.indices.filter { !removed.contains($0) }.map { samples[$0] }
    }

    /// Aufeinanderfolgend im Sinne der Auswertung: später und höchstens `maxGap` danach.
    static func consecutive(_ a: SpeedSample, _ b: SpeedSample) -> Bool {
        let gap = b.date.timeIntervalSince(a.date)
        return gap > 0 && gap <= maxGap
    }

    private static func isSpike(_ index: Int, in samples: [SpeedSample]) -> Bool {
        guard index > 0, index < samples.count - 1 else { return false }
        func jump(_ a: SpeedSample, _ b: SpeedSample) -> Bool {
            consecutive(a, b) && abs(b.speed - a.speed) / b.date.timeIntervalSince(a.date) > maxAcceleration
        }
        return jump(samples[index - 1], samples[index]) && jump(samples[index], samples[index + 1])
    }
}

/// Ein zusammenhängender schneller Lauf (Sprint oder – vorbereitet – intensiver Lauf).
nonisolated struct SprintEffort: Equatable {
    let start: Date
    let end: Date
    /// m, trapezförmig aus der Geschwindigkeit zwischen den Punkten.
    let distance: Double
    /// m/s, anhaltend (mind. zwei Punkte, siehe `SpeedAnalysis.maxSpeed`).
    let peakSpeed: Double

    var duration: TimeInterval { end.timeIntervalSince(start) }
    var averageSpeed: Double { distance / duration }
}

/// Geschwindigkeit über Zeit – bereinigt und optional auf Abschnitte beschränkt (Spielhälften, Aufwärmen).
/// Über Abschnittsgrenzen wird nie verbunden (kein Sprint über die Halbzeit).
nonisolated struct SpeedAnalysis {
    /// Bereinigte Punkte je Abschnitt.
    let segments: [[SpeedSample]]

    /// `intervals` halboffen [Start, Ende); nil = die ganze Aufzeichnung.
    init(samples: [SpeedSample], intervals: [DateInterval]? = nil) {
        let clean = SpeedCleaning.clean(samples)
        segments = intervals.map { intervals in
            intervals.map { interval in clean.filter { $0.date >= interval.start && $0.date < interval.end } }
        } ?? [clean]
    }

    /// Höchstgeschwindigkeit, die mindestens 1 s gehalten wurde (Maximum der Fenster-Minima über ≥ 1 s): ein einzelner
    /// Messpunkt allein ist nie eine Höchstgeschwindigkeit. nil ohne zusammenhängende Punkte über 1 s.
    var maxSpeed: Double? {
        segments.compactMap(Self.sustainedMax).max()
    }

    /// Zusammenhängend mindestens `threshold` (m/s), mindestens zwei Punkte und 1 s, Lücken höchstens `maxGap`;
    /// mit `maxDuration` fallen längere Läufe weg (ein „Sprint“ über 10 s ist kein Fußball, eher das Rad).
    func efforts(above threshold: Double, maxDuration: TimeInterval? = nil) -> [SprintEffort] {
        segments.flatMap { Self.efforts($0, above: threshold) }.filter { effort in maxDuration.map { effort.duration <= $0 } ?? true }
    }

    static func sustainedMax(_ samples: [SpeedSample]) -> Double? {
        var best: Double?
        for start in samples.indices {
            var lowest = samples[start].speed
            var index = start
            // Fenster wachsen lassen, bis es mindestens 1 s umfasst (bei 1 Hz genau ein Nachbar) – nie über Lücken.
            while index + 1 < samples.count, SpeedCleaning.consecutive(samples[index], samples[index + 1]) {
                index += 1
                lowest = min(lowest, samples[index].speed)
                if samples[index].date.timeIntervalSince(samples[start].date) >= 1 {
                    best = max(best ?? lowest, lowest)
                    break
                }
            }
        }
        return best
    }

    private static func efforts(_ samples: [SpeedSample], above threshold: Double) -> [SprintEffort] {
        var result: [SprintEffort] = []
        var run: [SpeedSample] = []
        func close() {
            if run.count >= 2, let first = run.first, let last = run.last, last.date.timeIntervalSince(first.date) >= 1,
               let peak = sustainedMax(run) {
                let distance = zip(run, run.dropFirst()).reduce(0.0) { $0 + ($1.0.speed + $1.1.speed) / 2 * $1.1.date.timeIntervalSince($1.0.date) }
                result.append(SprintEffort(start: first.date, end: last.date, distance: distance, peakSpeed: peak))
            }
            run = []
        }
        for sample in samples {
            guard sample.speed >= threshold else {
                close()
                continue
            }
            if let last = run.last, !SpeedCleaning.consecutive(last, sample) { close() }
            run.append(sample)
        }
        close()
        return result
    }
}

/// Persönliche Schwellen – relativ zur eigenen Bestgeschwindigkeit, keine Profiwerte. Die Untergrenzen verhindern nur,
/// dass bei einer (noch) niedrigen Bestleistung Traben als Sprint zählt.
nonisolated enum SprintThresholds {
    static let sprintFraction = 0.8
    /// m/s (18 km/h)
    static let minimumSprint = 5.0
    /// Intensive Läufe – vorbereitet, noch nicht angezeigt.
    static let intensiveFraction = 0.6
    /// m/s (14,4 km/h)
    static let minimumIntensive = 4.0

    static func sprint(best: Double) -> Double { max(best * sprintFraction, minimumSprint) }
    static func intensive(best: Double) -> Double { max(best * intensiveFraction, minimumIntensive) }
}

/// Sprintwerte eines Abschnitts (Spiel, Aufwärmen oder ganze Einheit).
nonisolated struct SprintSummary: Equatable {
    let maxSpeed: Double?
    let sprints: [SprintEffort]
    /// m/s, mit der die Sprints erkannt wurden.
    let threshold: Double

    init(analysis: SpeedAnalysis, threshold: Double) {
        maxSpeed = analysis.maxSpeed
        sprints = analysis.efforts(above: threshold, maxDuration: SpeedCleaning.maxHighSpeedDuration)
        self.threshold = threshold
    }

    var count: Int { sprints.count }
    var distance: Double { sprints.reduce(0) { $0 + $1.distance } }
    /// Gesamtdistanz durch Gesamtzeit aller Sprints; nil ohne Sprint.
    var averageSpeed: Double? {
        let duration = sprints.reduce(0) { $0 + $1.duration }
        return duration > 0 ? distance / duration : nil
    }
    var longest: SprintEffort? { sprints.max { $0.distance < $1.distance } }
    var fastest: SprintEffort? { sprints.max { $0.peakSpeed < $1.peakSpeed } }
}

/// Sprintauswertung einer Einheit gegen die persönliche Bestgeschwindigkeit. Aufwärmen und Spiel bleiben getrennt (E31):
/// Mit Timeline und Anpfiff zählt als Spiel nur 1. + 2. Halbzeit (ohne Aufwärmen, Halbzeitpause, nach dem Abpfiff);
/// ohne Abpfiff läuft die letzte Hälfte bis zum Workout-Ende. Ohne Timeline: ganze Aufzeichnung, nicht getrennt.
nonisolated struct SprintReport: Equatable {
    let session: ActivitySession
    let best: Double
    let main: SprintSummary
    let warmup: SprintSummary?
    let isSeparated: Bool

    init(session: ActivitySession, samples: [SpeedSample], best: Double) {
        self.session = session
        self.best = best
        let threshold = SprintThresholds.sprint(best: best)
        let end = session.end ?? .distantFuture
        guard let timeline = session.timeline, let kickoff = timeline.kickoff else {
            main = SprintSummary(analysis: SpeedAnalysis(samples: samples), threshold: threshold)
            warmup = nil
            isSeparated = false
            return
        }
        let matchEnd = timeline.matchEnd ?? end
        var halves = [Self.interval(kickoff, timeline.firstHalfEnd ?? matchEnd)]
        if let secondHalfStart = timeline.secondHalfStart { halves.append(Self.interval(secondHalfStart, matchEnd)) }
        main = SprintSummary(analysis: SpeedAnalysis(samples: samples, intervals: halves.compactMap { $0 }), threshold: threshold)
        let warmupInterval = Self.interval(timeline.warmupStart ?? session.start, kickoff)
        warmup = warmupInterval.map { SprintSummary(analysis: SpeedAnalysis(samples: samples, intervals: [$0]), threshold: threshold) }
        isSeparated = true
    }

    /// Anteil der Höchstgeschwindigkeit dieser Einheit an der persönlichen Bestleistung.
    var shareOfBest: Double? {
        guard best > 0 else { return nil }
        return main.maxSpeed.map { $0 / best }
    }

    private static func interval(_ start: Date, _ end: Date) -> DateInterval? {
        start < end ? DateInterval(start: start, end: end) : nil
    }
}
