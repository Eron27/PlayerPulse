import Foundation

/// Ein HF-Wert aus Apple Health (Zeitpunkt, bpm).
nonisolated struct HeartRatePoint: Equatable, Sendable {
    let date: Date
    let bpm: Double
}

/// „Einheit abspielen“ (E63): vorhandene Zeitreihen EINMAL aufbereitet, danach je Zeitpunkt nur nachgeschlagen (binäre
/// Suche) – keine neue Messung, keine Interpolation, keine Neuberechnung je Bild. GPS, Tempo und HF hängen an ihren
/// eigenen Zeitstempeln: Gezeigt wird der letzte Wert vor dem Zeitpunkt, aber nur solange er noch gilt (GPS 2,5 s wie die
/// Sprintanalyse, HF 60 s wie die HF-Zonen). Danach ist es eine Lücke – nie der letzte Wert unbegrenzt weiter.
nonisolated struct SessionReplay: Sendable {
    /// GPS-Punkte mit gültiger Position (wie Heatmap und Sprint-Strecke), nach Zeit, ohne Pausen.
    let positions: [RoutePoint]
    /// Bereinigte GPS-Geschwindigkeit (`SpeedCleaning.clean`) – dieselben Werte wie Höchstwert und Sprints.
    let speeds: [SpeedSample]
    let heartRates: [HeartRatePoint]
    /// Zentrale HFmax; nil = keine Zonen.
    let maxHR: Double?
    /// Abschnitte der (korrigierbaren) Match-Timeline; leer ohne Timeline.
    let segments: [MatchTimeline.Segment]
    let pauses: [DateInterval]
    /// Bereits erkannte Sprints mit ihren GPS-Punkten (E61), chronologisch nummeriert.
    let sprints: [SprintTrack]
    /// Aufzeichnung Beginn…Ende.
    let range: DateInterval

    /// s – so lange gilt ein GPS-Punkt bzw. eine Geschwindigkeit (wie „aufeinanderfolgend“ in der Sprintanalyse).
    static let gpsValidity = SpeedCleaning.maxGap
    /// s – so lange gilt ein HF-Wert (wie bei den HF-Zonen).
    static let heartRateValidity = HeartRateZone.maxSampleGap
    /// s Vor- und Nachlauf beim Abspielen eines Sprints: Anlauf und Auslaufen sichtbar, die Strecke bleibt das Zeitfenster.
    static let sprintMargin: TimeInterval = 3

    init(points: [RoutePoint], speeds: [SpeedSample], heartRates: [HeartRatePoint], maxHR: Double?,
         segments: [MatchTimeline.Segment], pauses: [DateInterval], sprints: [SprintTrack], range: DateInterval) {
        var positions: [RoutePoint] = []
        for point in points.filter(PositionTrack.isValid).sorted(by: { $0.date < $1.date }) where point.date != positions.last?.date {
            positions.append(point)
        }
        self.positions = positions
        self.speeds = SpeedCleaning.clean(speeds)
        self.heartRates = heartRates.filter { $0.bpm.isFinite && $0.bpm > 0 }.sorted { $0.date < $1.date }
        self.maxHR = maxHR
        self.segments = segments
        self.pauses = pauses
        self.sprints = sprints.sorted { $0.effort.start < $1.effort.start }
        self.range = range
    }

    /// Abseits des Main Threads aufbereiten (Bereinigung und Sortieren über bis ~7000 Punkte).
    @concurrent static func make(points: [RoutePoint], speeds: [SpeedSample], heartRates: [HeartRatePoint], maxHR: Double?,
                                 segments: [MatchTimeline.Segment], pauses: [DateInterval], sprints: [SprintTrack],
                                 range: DateInterval) async -> SessionReplay {
        SessionReplay(points: points, speeds: speeds, heartRates: heartRates, maxHR: maxHR, segments: segments, pauses: pauses,
                      sprints: sprints, range: range)
    }

    /// Nichts abzuspielen: keine einzige gültige GPS-Position.
    var isEmpty: Bool { positions.isEmpty }

    enum SprintPhase: Equatable, Sendable {
        case start, acceleration, peak, deceleration, end

        var title: String {
            switch self {
            case .start: String(localized: "Start")
            case .acceleration: String(localized: "Beschleunigung")
            case .peak: String(localized: "Höchstgeschwindigkeit")
            case .deceleration: String(localized: "Abbremsen")
            case .end: String(localized: "Ende")
            }
        }
    }

    struct State: Equatable, Sendable {
        let date: Date
        /// nil = GPS-Lücke (oder Pause).
        let position: RoutePoint?
        /// m/s; nil = keine gültige Geschwindigkeit zu diesem Zeitpunkt.
        let speed: Double?
        let heartRate: Double?
        let zone: Int?
        let segment: MatchTimeline.Segment?
        let isPaused: Bool
        /// Nummer des Sprints, in dessen Zeitfenster der Zeitpunkt liegt.
        let sprint: Int?
        let phase: SprintPhase?
    }

    func state(at date: Date) -> State {
        let paused = pauses.contains { $0.contains(date) }
        let position = paused ? nil : Self.last(positions, at: date, within: Self.gpsValidity, \.date)
        let speedSample = paused ? nil : Self.last(speeds, at: date, within: Self.gpsValidity, \.date)
        let heartRate = Self.last(heartRates, at: date, within: Self.heartRateValidity, \.date)?.bpm
        // Sprint am Zeitstempel des gezeigten Werts (wie Tempo und Position) – nicht am Wiedergabe-Zeitpunkt dazwischen.
        let shown = speedSample?.date ?? position?.date
        let sprint = shown.flatMap { shown in sprints.first { $0.effort.start <= shown && shown <= $0.effort.end } }
        return State(date: date, position: position, speed: speedSample?.speed, heartRate: heartRate,
                     zone: heartRate.flatMap { bpm in maxHR.flatMap { HeartRateZone.zone(bpm: bpm, maxHR: $0) } },
                     segment: segments.last { $0.start <= date && date < $0.end },
                     isPaused: paused, sprint: sprint?.number,
                     phase: sprint.flatMap { Self.phase(of: $0.effort, sample: speedSample?.date) })
    }

    /// Abschnitt des Sprints aus dem Zeitstempel des gezeigten Tempo-Werts – vor/an/nach dem Höchstpunkt.
    static func phase(of effort: SprintEffort, sample: Date?) -> SprintPhase? {
        guard let sample, effort.start <= sample, sample <= effort.end else { return nil }
        if sample == effort.start { return .start }
        if sample == effort.end { return .end }
        guard let peak = effort.peakDate else { return nil }
        return sample < peak ? .acceleration : sample == peak ? .peak : .deceleration
    }

    /// Abspielbereich eines Sprints: Zeitfenster plus Vor-/Nachlauf, begrenzt auf die Aufzeichnung.
    func window(_ track: SprintTrack) -> DateInterval {
        let start = max(range.start, track.effort.start.addingTimeInterval(-Self.sprintMargin))
        let end = min(range.end, track.effort.end.addingTimeInterval(Self.sprintMargin))
        return DateInterval(start: start, end: max(start, end))
    }

    /// „Nur Sprints“: der nächste Sprint nach diesem (nach Nummer) – nil am Ende.
    func sprint(after number: Int) -> SprintTrack? {
        sprints.first { $0.number > number }
    }

    /// Letztes Element mit Zeitpunkt ≤ `date`, das höchstens `within` zurückliegt – binäre Suche auf sortierten Werten.
    static func last<T>(_ items: [T], at date: Date, within: TimeInterval, _ time: (T) -> Date) -> T? {
        var low = 0, high = items.count
        while low < high {
            let middle = (low + high) / 2
            if time(items[middle]) <= date { low = middle + 1 } else { high = middle }
        }
        guard low > 0 else { return nil }
        let item = items[low - 1]
        return date.timeIntervalSince(time(item)) <= within ? item : nil
    }

    /// Für VoiceOver: „37 Minuten, 42 Sekunden“ statt einer Uhrzeit.
    static func spoken(_ seconds: TimeInterval) -> String {
        Duration.seconds(max(0, seconds.rounded(.down))).formatted(.units(allowed: [.hours, .minutes, .seconds], width: .wide))
    }

    /// „37:42“ bzw. „94:13“ – Minuten laufen über 60 weiter wie bei einer Spieluhr.
    static func clock(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds.rounded(.down)))
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}
