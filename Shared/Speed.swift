import Foundation

/// Ein GPS-Punkt der Watch-Route, reduziert auf das, was die Sprintanalyse braucht (E33). Gemeinsam für iPhone (Auswertung)
/// und Watch (Live-Anzeige) – beide rechnen mit exakt denselben Regeln.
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
    /// 2: Höchstwert = höchster Punkt mit Nachbar (statt Fenster-Minimum), Spitzenregel gegen jeden vorhandenen Nachbarn.
    /// 3: Höchstpunkte strenger (3 m/s²) – ein Ausreißer 6,0 → 10,5 → 6,2 wird nicht mehr Bestgeschwindigkeit.
    /// 4: Pausen des Workouts zählen nicht (GPS läuft in der Pause weiter, `WorkoutPauses`).
    /// 5 (E62): Höchstwert und Sprint nur mit gemessenem Abbremsen danach; Sprintbasis = gehaltenes Tempo (2 Punkte).
    static let version = 5

    /// Warum ein Punkt nicht zählt – für die Diagnose im Gerätetest.
    enum Reason: String, CaseIterable {
        case noSpeed, horizontalAccuracy, speedAccuracy, duplicate, vehicle, aboveCap, spike, isolated

        var title: String {
            switch self {
            case .noSpeed: String(localized: "ohne Geschwindigkeit")
            case .horizontalAccuracy: String(localized: "Positionsgenauigkeit > 20 m")
            case .speedAccuracy: String(localized: "Geschwindigkeitsgenauigkeit > 2 m/s")
            case .duplicate: String(localized: "doppelter Zeitstempel")
            case .vehicle: "Fahrzeug-Abschnitt"
            case .aboveCap: String(localized: "über 39,6 km/h")
            case .spike: String(localized: "Einzelspitze")
            case .isolated: String(localized: "ohne Nachbarpunkt")
            }
        }
    }
    /// m/s (39,6 km/h): schneller läuft im Amateurfußball niemand – darüber GPS-Fehler.
    static let maxSpeed = 11.0
    static let maxHorizontalAccuracy = 20.0
    static let maxSpeedAccuracy = 2.0
    /// m/s²: ein Punkt, der gegenüber BEIDEN Nachbarn schneller springt, ist eine Einzelspitze.
    static let maxAcceleration = 6.0
    /// m/s²: für einen Punkt ÜBER allen Nachbarn (möglicher Höchstwert) – oberhalb Sprinttempo sind mehr als 3 m/s² Zuwachs
    /// kaum möglich. Kalibrierknopf: am Gerät gegen gemessene fliegende 20 m prüfen (Feldtest).
    static let maxPeakAcceleration = 3.0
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
    /// Isolierte Punkte bleiben hier drin; sie zählen nur nie als Höchstwert oder Sprint (siehe `SpeedAnalysis`).
    static func clean(_ samples: [SpeedSample]) -> [SpeedSample] {
        process(samples).kept
    }

    /// Dieselbe Pipeline wie `clean`, mit Zählung, was aus welchem Grund wegfiel (Gerätetest, Bug-Suche).
    static func diagnose(_ samples: [SpeedSample]) -> SpeedDiagnostics {
        let (kept, rejected) = process(samples)
        let isolated = kept.indices.filter { index in
            !(index > 0 && consecutive(kept[index - 1], kept[index])) && !(index + 1 < kept.count && consecutive(kept[index], kept[index + 1]))
        }.map { kept[$0] }
        let all = rejected + isolated.map { ($0, Reason.isolated) }
        let finite = samples.map(\.speed).filter { $0.isFinite && $0 >= 0 }
        return SpeedDiagnostics(
            rawCount: samples.count,
            rawMax: finite.max(),
            rejected: Dictionary(grouping: all, by: \.1).mapValues(\.count),
            highestRejected: all.filter { $0.0.speed.isFinite && $0.0.speed >= 0 }.max { $0.0.speed < $1.0.speed }
                .map { SpeedDiagnostics.Rejection(speed: $0.0.speed, reason: $0.1) },
            highestCandidate: accurateOnly(samples).map(\.speed).max(),
            topSpeed: SpeedAnalysis(samples: samples).maxSpeed,
            topRaw: topRaw(samples, rejected: all)
        )
    }

    private static func topRaw(_ samples: [SpeedSample], rejected: [(SpeedSample, Reason)]) -> [SpeedDiagnostics.RawPoint] {
        let sorted = samples.sorted { $0.date < $1.date }
        return sorted.indices.filter { sorted[$0].speed.isFinite && sorted[$0].speed >= 0 }
            .sorted { sorted[$0].speed > sorted[$1].speed }.prefix(3).map { index in
                SpeedDiagnostics.RawPoint(sample: sorted[index], previous: index > 0 ? sorted[index - 1] : nil,
                                          next: index + 1 < sorted.count ? sorted[index + 1] : nil,
                                          reason: rejected.first { $0.0 == sorted[index] }?.1)
            }
    }

    /// Nach Genauigkeit und Duplikaten – vor Fahrzeug, Obergrenze und Spitzen.
    private static func accurateOnly(_ samples: [SpeedSample]) -> [SpeedSample] {
        var result: [SpeedSample] = []
        for sample in samples.sorted(by: { $0.date < $1.date }) where reason(sample, after: result.last) == nil {
            result.append(sample)
        }
        return result
    }

    private static func reason(_ sample: SpeedSample, after previous: SpeedSample?) -> Reason? {
        if !(sample.speed.isFinite && sample.speed >= 0) { return .noSpeed }
        if !(sample.horizontalAccuracy.isFinite && sample.horizontalAccuracy >= 0 && sample.horizontalAccuracy <= maxHorizontalAccuracy) {
            return .horizontalAccuracy
        }
        if let accuracy = sample.speedAccuracy, accuracy.isFinite, accuracy >= 0, accuracy > maxSpeedAccuracy { return .speedAccuracy }
        // Gleicher Zeitstempel doppelt (z. B. zweimal gespeichert): nur der erste – sonst risse er einen Lauf auseinander.
        if previous?.date == sample.date { return .duplicate }
        return nil
    }

    private static func process(_ samples: [SpeedSample]) -> (kept: [SpeedSample], rejected: [(SpeedSample, Reason)]) {
        var rejected: [(SpeedSample, Reason)] = []
        var accurate: [SpeedSample] = []
        for sample in samples.sorted(by: { $0.date < $1.date }) {
            if let reason = reason(sample, after: accurate.last) {
                rejected.append((sample, reason))
            } else {
                accurate.append(sample)
            }
        }
        let (noVehicle, vehicle) = withoutVehicle(accurate)
        rejected += vehicle.map { ($0, .vehicle) }
        var plausible: [SpeedSample] = []
        for sample in noVehicle {
            if sample.speed > maxSpeed { rejected.append((sample, .aboveCap)) } else { plausible.append(sample) }
        }
        // Erst Höchstpunkt-Spitzen, dann die übrigen gegen die bereinigten Nachbarn – sonst risse eine Spitze den Punkt
        // daneben mit (dessen einziger Nachbar wäre die Spitze selbst).
        var withoutPeaks: [SpeedSample] = []
        for index in plausible.indices {
            if isSpike(index, in: plausible, peak: true) { rejected.append((plausible[index], .spike)) } else { withoutPeaks.append(plausible[index]) }
        }
        var kept: [SpeedSample] = []
        for index in withoutPeaks.indices {
            if isSpike(index, in: withoutPeaks, peak: false) { rejected.append((withoutPeaks[index], .spike)) } else { kept.append(withoutPeaks[index]) }
        }
        return (kept, rejected)
    }

    private static func withoutVehicle(_ samples: [SpeedSample]) -> (kept: [SpeedSample], removed: [SpeedSample]) {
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
        return (samples.indices.filter { !removed.contains($0) }.map { samples[$0] }, removed.sorted().map { samples[$0] })
    }

    /// Aufeinanderfolgend im Sinne der Auswertung: später und höchstens `maxGap` danach.
    static func consecutive(_ a: SpeedSample, _ b: SpeedSample) -> Bool {
        let gap = b.date.timeIntervalSince(a.date)
        return gap > 0 && gap <= maxGap
    }

    /// Einzelspitze: springt gegenüber JEDEM aufeinanderfolgenden Nachbarn (einem oder beiden) schneller als 6 m/s² –
    /// auch der erste Punkt nach einer GPS-Lücke. `peak`: nur Punkte über allen Nachbarn, dort gilt schon mehr als 3 m/s².
    /// Ohne Nachbarn keine Spitze (isoliert, zählt ohnehin nie).
    private static func isSpike(_ index: Int, in samples: [SpeedSample], peak: Bool) -> Bool {
        let sample = samples[index]
        let neighbours = [index > 0 ? samples[index - 1] : nil, index + 1 < samples.count ? samples[index + 1] : nil]
            .compactMap { $0 }.filter { consecutive($0, sample) || consecutive(sample, $0) }
        guard !neighbours.isEmpty, !peak || neighbours.allSatisfy({ $0.speed < sample.speed }) else { return false }
        let limit = peak ? maxPeakAcceleration : maxAcceleration
        return neighbours.allSatisfy { abs(sample.speed - $0.speed) / abs(sample.date.timeIntervalSince($0.date)) > limit }
    }
}

/// Was die Filter mit einer Route gemacht haben – nur Diagnose, die normale Anzeige bleibt einfach.
nonisolated struct SpeedDiagnostics: Equatable {
    struct Rejection: Equatable {
        let speed: Double
        let reason: SpeedCleaning.Reason
    }

    let rawCount: Int
    /// Höchster Rohwert überhaupt (m/s, ungefiltert).
    let rawMax: Double?
    let rejected: [SpeedCleaning.Reason: Int]
    let highestRejected: Rejection?
    /// Höchster Wert nach Genauigkeit/Duplikaten, vor Fahrzeug-, Obergrenzen- und Spitzenregel.
    let highestCandidate: Double?
    /// Validierte Höchstgeschwindigkeit (wie in der App angezeigt).
    let topSpeed: Double?
    /// Die drei höchsten Rohpunkte mit Nachbarn und Grund – für den Feldtest (Rohwert gegen gemessene Zeit).
    let topRaw: [RawPoint]

    struct RawPoint: Equatable {
        let sample: SpeedSample
        let previous: SpeedSample?
        let next: SpeedSample?
        /// nil = zählt.
        let reason: SpeedCleaning.Reason?
    }
}

/// Ein zusammenhängender schneller Lauf (Sprint oder – vorbereitet – intensiver Lauf).
nonisolated struct SprintEffort: Equatable {
    let start: Date
    let end: Date
    /// m, trapezförmig aus der Geschwindigkeit zwischen den Punkten.
    let distance: Double
    /// m/s, höchster Punkt des Laufs – immer ≥ `averageSpeed`.
    let peakSpeed: Double
    /// Zeitpunkt dieses höchsten Punkts (bei Gleichstand der erste) – nur für die Darstellung (E63), ändert keine Erkennung.
    var peakDate: Date? = nil

    var duration: TimeInterval { end.timeIntervalSince(start) }
    /// Trapezförmige Distanz durch Dauer: ein Mittel der Punkte, daher nie über `peakSpeed`.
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

    /// Höchster bereinigter Punkt, der einen Nachbarn im selben Abschnitt hat (innerhalb 2,5 s) – ein einzelner, isolierter
    /// Messpunkt zählt nie. Core Location liefert bereits geglättete ~1-s-Werte; ein Fenster-Minimum (Version 1) drückte
    /// echte Spitzen und konnte unter dem Ø Sprinttempo liegen.
    var maxSpeed: Double? {
        segments.compactMap(Self.topSpeed).max()
    }

    /// Zusammenhängend mindestens `threshold` (m/s), mindestens zwei Punkte und 1 s, Lücken höchstens `maxGap`, und danach
    /// gemessenes Abbremsen unter die Schwelle (E62) – ein Lauf in eine GPS-Lücke oder bis zum Abschnittsende zählt nicht;
    /// mit `maxDuration` fallen längere Läufe weg (ein „Sprint“ über 10 s ist kein Fußball, eher das Rad).
    func efforts(above threshold: Double, maxDuration: TimeInterval? = nil) -> [SprintEffort] {
        segments.flatMap { Self.efforts($0, above: threshold) }.filter { effort in maxDuration.map { effort.duration <= $0 } ?? true }
    }

    /// Live auf der Watch, dieselben Regeln wie am iPhone (E33) auf den jüngsten Punkten. Der neueste Punkt zählt erst, wenn
    /// sein Nachfolger da ist – sonst stünde eine Einzelspitze kurz als Höchstwert da. Endgültige Werte rechnet das iPhone.
    /// `current` nil, wenn der letzte gültige Punkt über eine Lücke zurückliegt (GPS weg).
    static func live(_ recent: [SpeedSample]) -> (current: Double?, top: Double?) {
        guard let newest = recent.map(\.date).max() else { return (nil, nil) }
        let settled = SpeedCleaning.clean(recent).filter { $0.date < newest }
        let current = settled.last.flatMap { newest.timeIntervalSince($0.date) <= SpeedCleaning.maxGap ? $0.speed : nil }
        return (current, topSpeed(settled))
    }

    /// Höchster BESTÄTIGTER Punkt (E62): Im selben lückenlosen Stück folgt danach ein langsamerer Punkt – GPS hat das
    /// Abbremsen gemessen. Steigt das Tempo bis in eine GPS-Lücke oder bis zum Ende (Echtdaten 06.10.: 10 → 29 → 36 km/h,
    /// dann 25 s ohne GPS), ist der Wert unbestätigt und zählt nie als Höchstwert. Isolierte Punkte damit ohnehin nicht.
    static func topSpeed(_ samples: [SpeedSample]) -> Double? {
        confirmed(samples, held: false)
    }

    /// Sprintbasis der Einheit (E62): höchstes Tempo, das über zwei aufeinanderfolgende Punkte gehalten wurde (das
    /// langsamere des Paars), ebenso bestätigt. Ein Sprint braucht mindestens zwei Punkte über der Schwelle – eine Schwelle
    /// aus einem Einzelpunkt (1 Hz, dreieckiges Profil) wäre für echte Sprints oft unerreichbar.
    var sprintBase: Double? {
        segments.compactMap { Self.confirmed($0, held: true) }.max()
    }

    /// Höchster Punkt (bzw. gehaltener Paarwert), nach dem im selben Stück noch ein langsamerer Punkt gemessen wurde.
    private static func confirmed(_ samples: [SpeedSample], held: Bool) -> Double? {
        var top: Double?
        // Langsamster Punkt nach i bzw. nach i + 1 im selben lückenlosen Stück.
        var after = Double.infinity, afterNext = Double.infinity
        for index in samples.indices.reversed() {
            let linked = index + 1 < samples.count && SpeedCleaning.consecutive(samples[index], samples[index + 1])
            if !linked { after = .infinity; afterNext = .infinity }
            let value = held ? (linked ? min(samples[index].speed, samples[index + 1].speed) : nil) : samples[index].speed
            if let value, (held ? afterNext : after) < value { top = max(top ?? value, value) }
            afterNext = after
            after = min(after, samples[index].speed)
        }
        return top
    }

    private static func efforts(_ samples: [SpeedSample], above threshold: Double) -> [SprintEffort] {
        var result: [SprintEffort] = []
        var run: [SpeedSample] = []
        func close() {
            if run.count >= 2, let first = run.first, let last = run.last, last.date.timeIntervalSince(first.date) >= 1,
               let peak = run.max(by: { $0.speed < $1.speed }) {
                let distance = zip(run, run.dropFirst()).reduce(0.0) { $0 + ($1.0.speed + $1.1.speed) / 2 * $1.1.date.timeIntervalSince($1.0.date) }
                result.append(SprintEffort(start: first.date, end: last.date, distance: distance, peakSpeed: peak.speed, peakDate: peak.date))
            }
            run = []
        }
        for sample in samples {
            // Lauf in eine GPS-Lücke: kein Abbremsen gemessen – unbestätigt, zählt nicht (E62).
            if let last = run.last, !SpeedCleaning.consecutive(last, sample) { run = [] }
            guard sample.speed >= threshold else {
                close()
                continue
            }
            run.append(sample)
        }
        // Lauf bis zum Ende des Abschnitts: ebenso unbestätigt.
        return result
    }
}

/// Persönliche Schwellen – relativ zur eigenen Sprintbasis (E62: gehaltenes Tempo, nicht der Einzelpunkt), keine Profiwerte. Die Untergrenzen verhindern nur,
/// dass bei einer (noch) niedrigen Bestleistung Traben als Sprint zählt.
nonisolated enum SprintThresholds {
    static let sprintFraction = 0.8
    /// m/s (18 km/h)
    static let minimumSprint = 5.0
    /// Intensive Läufe – vorbereitet, noch nicht angezeigt.
    static let intensiveFraction = 0.6
    /// m/s (14,4 km/h)
    static let minimumIntensive = 4.0

    /// `best`: persönliche Sprintbasis (`SpeedAnalysis.sprintBase` über alle Einheiten).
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
    var averageSpeed: Double? { Self.averageSpeed(sprints) }

    /// Eine Definition für iPhone und Watch (live).
    static func averageSpeed(_ sprints: [SprintEffort]) -> Double? {
        let duration = sprints.reduce(0) { $0 + $1.duration }
        return duration > 0 ? sprints.reduce(0) { $0 + $1.distance } / duration : nil
    }
    var longest: SprintEffort? { sprints.max { $0.distance < $1.distance } }
    var fastest: SprintEffort? { sprints.max { $0.peakSpeed < $1.peakSpeed } }
}

/// Pausen eines Workouts (Pause/Fortsetzen, E30): GPS zeichnet in der Pause weiter – diese Punkte zählen nirgends
/// (Geschwindigkeit, Top-Speed, Sprints, spätere Intensität). Quelle am iPhone: Workout-Ereignisse in Health, auf der
/// Watch: die Zustandswechsel der laufenden Session – dieselbe Regel.
nonisolated enum WorkoutPauses {
    /// Aus Ereignissen (beliebige Reihenfolge); doppelte Pausen/Fortsetzen zählen einmal, eine offene Pause läuft bis `end`.
    static func intervals(_ events: [(date: Date, isPause: Bool)], end: Date) -> [DateInterval] {
        var result: [DateInterval] = []
        var pausedAt: Date?
        for event in events.sorted(by: { $0.date < $1.date }) {
            if event.isPause {
                if pausedAt == nil { pausedAt = event.date }
            } else if let start = pausedAt {
                result.append(DateInterval(start: start, end: event.date))
                pausedAt = nil
            }
        }
        if let start = pausedAt { result.append(DateInterval(start: start, end: max(start, end))) }
        return result
    }

    static func isPaused(_ date: Date, in pauses: [DateInterval]) -> Bool {
        pauses.contains { $0.contains(date) }
    }
}

/// Sprints live auf der Watch – VORLÄUFIG. Dieselbe Schwelle (`SprintThresholds` aus der Bestgeschwindigkeit vom iPhone)
/// und dieselben Regeln wie am iPhone (E33), auf dem jüngsten Ausschnitt. Ein Sprint zählt erst, wenn er vorbei ist
/// (langsamerer Punkt oder Lücke danach) und vollständig im Ausschnitt liegt – nie doppelt. Endgültig rechnet das iPhone
/// nach dem Training aus der gespeicherten Route.
nonisolated struct LiveSprints: Equatable {
    /// m/s
    let threshold: Double
    private(set) var sprints: [SprintEffort] = []

    /// `best`: persönliche Sprintbasis vom iPhone (Schlüssel bleibt „sprintBest“, E62).
    init(best: Double) {
        threshold = SprintThresholds.sprint(best: best)
    }

    var count: Int { sprints.count }
    var last: SprintEffort? { sprints.last }
    var averageSpeed: Double? { SprintSummary.averageSpeed(sprints) }

    /// `recent`: jüngste Punkte (Pausen schon entfernt), mindestens so lang wie Fahrzeugregel + Sprint.
    mutating func update(_ recent: [SpeedSample]) {
        guard let oldest = recent.map(\.date).min(), let newest = recent.map(\.date).max(), oldest < newest else { return }
        // Wie `SpeedAnalysis.live`: der neueste Punkt zählt erst, wenn sein Nachfolger da ist.
        let analysis = SpeedAnalysis(samples: recent, intervals: [DateInterval(start: oldest, end: newest)])
        // Fensteranfang = erster BEREINIGTER Punkt: Fiel der älteste weg (Genauigkeit, Spitze …), wäre ein Lauf ab dem
        // zweiten sonst abgeschnitten und zählte fälschlich.
        guard let first = analysis.segments.first?.first?.date, let settled = analysis.segments.first?.last?.date else { return }
        let counted = sprints.last?.end ?? .distantPast
        for effort in analysis.efforts(above: threshold, maxDuration: SpeedCleaning.maxHighSpeedDuration)
            where effort.start > first && effort.end < settled && effort.start > counted {
            sprints.append(effort)
        }
    }

    // MARK: iPhone → Watch (Application Context, wie `MaxHeartRate`)

    private static let bestKey = "sprintBest"

    static func context(best: Double?) -> [String: Any] {
        best.map { [bestKey: $0] } ?? [:]
    }

    /// Tolerant: fehlend, nicht endlich oder ≤ 0 → nil (dann keine Live-Sprints).
    static func best(context: [String: Any]) -> Double? {
        (context[bestKey] as? Double).flatMap { $0.isFinite && $0 > 0 ? $0 : nil }
    }
}
