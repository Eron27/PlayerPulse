import Foundation

/// Eine sportliche Einheit – das EINE Modell, mit dem PlayerPulse auswertet (E29): PlayerPulse-Watch-Workouts, Workouts
/// anderer Apps aus Apple Health, Spiele ohne Uhr. Wird bei jeder Anzeige aus den Quellen zusammengesetzt (`merge`) und nie
/// gespeichert – die gespeicherten Formate (Health, feedback.json, matches.json, hidden.json) bleiben unverändert, keine Migration.
/// Fehlende Werte bleiben nil – nie 0, nie geschätzt.
nonisolated struct ActivitySession: Identifiable, Equatable {
    enum Source: CaseIterable {
        case playerPulse, appleWatch, otherApp, manual

        var title: String {
            switch self {
            case .playerPulse: "PlayerPulse"
            case .appleWatch: String(localized: "Apple Watch")
            case .otherApp: String(localized: "andere App")
            case .manual: String(localized: "manuell")
            }
        }

        /// Aus Apple Health löschen darf PlayerPulse nur, was es selbst aufgezeichnet hat (E27). Manuelle Einträge
        /// löscht es im eigenen Speicher, alles andere wird nur ausgeblendet.
        var canDelete: Bool { self == .playerPulse }
    }

    enum Kind: CaseIterable {
        case teamTraining, match, friendly, individual
        /// Heute ohne Quelle: Aufwärmen ist eine Phase der Einheit (E7). Reserviert für eigene Aufwärm-Aufzeichnungen.
        case warmup
        case run, other

        init(_ type: SessionType) {
            switch type {
            case .training: self = .teamTraining
            case .match: self = .match
            case .friendly: self = .friendly
            case .individual: self = .individual
            }
        }

        var isFootball: Bool { self != .run && self != .other }
        var isMatch: Bool { self == .match || self == .friendly }

        /// PlayerPulse-Trainingsart für Aufschlüsselungen (LoadEntry.type); Lauf und Sonstiges zählen als individuell.
        var sessionType: SessionType {
            switch self {
            case .teamTraining, .warmup: .training
            case .match: .match
            case .friendly: .friendly
            case .individual, .run, .other: .individual
            }
        }
    }

    struct HeartRate: Equatable {
        let average: Double?
        let max: Double?
        /// HF-Belastung (Edwards-TRIMP, Momentaufnahme beim Speichern, E11); nil = nicht gemessen (E3).
        let load: Double?
    }

    struct Rating: Equatable {
        let rpe: Int
        /// Spiel ohne Uhr: am iPhone eingetragen.
        let source: TrainingFeedback.Source
    }

    /// Fußballdaten einer Einheit – heute aus dem Spiel-Datensatz (E17/E20), später auch für Trainings.
    struct FootballDetails: Equatable {
        /// Anstoß – bei einer verknüpften Aufzeichnung beginnt `start` schon mit dem Aufwärmen.
        var kickoff: Date
        var opponent: String?
        var position: String?
        var minutesPlayed: Int?
        var role: MatchRecord.Role?
        var goals: Int?
        var assists: Int?
        var teamGoals: Int?
        var goalsConceded: Int?
        var notes: String?

        var result: MatchRecord.Result? { MatchRecord.Result(teamGoals: teamGoals, goalsConceded: goalsConceded) }

        init(_ match: MatchRecord) {
            let match = match.sanitized
            kickoff = match.date
            opponent = match.opponent
            position = match.position
            minutesPlayed = match.minutesPlayed
            role = match.role
            goals = match.goals
            assists = match.assists
            teamGoals = match.teamGoals
            goalsConceded = match.goalsConceded
            notes = match.notes
        }
    }

    /// HKWorkout-UUID bzw. MatchRecord-ID – Schlüssel für RPE und Ausblenden.
    let id: UUID
    let source: Source
    var kind: Kind
    let start: Date
    /// Aktive Dauer inkl. Aufwärmen (E6); nil = unbekannt (Spiel ohne Uhr ohne Dauerangabe).
    let duration: TimeInterval?
    /// Anzeige: Trainingsart bzw. „Fußball“, „Laufen (drinnen)“, „Spiel ohne Uhr“.
    var title: String
    let isIndoor: Bool
    /// m
    let distance: Double?
    /// kcal
    let energy: Double?
    let heartRate: HeartRate?
    /// false bei Spielen ohne Uhr; nil = nicht geprüft – die Route wird bei Bedarf per `workoutID` geladen (E13).
    let hasRoute: Bool?
    var rating: Rating?
    var football: FootballDetails?
    /// HealthKit-Workout (Route, HF-Samples, Löschen); nil bei Spielen ohne Uhr.
    let workoutID: UUID?
    /// Zugehöriger Spiel-Datensatz – explizit per `workoutID` oder über die Fensterregel (E20).
    var matchID: UUID?
    /// Spielzeitpunkte (E30) – nur Kontext, ändert nie die Belastung.
    var timeline: MatchTimeline? = nil

    /// Timeline mit mindestens einem gültigen Zeitpunkt (Anpfiff). Alte Einheiten haben keine.
    var timelineAvailable: Bool { !(timeline?.cleanedEvents.isEmpty ?? true) }

    var end: Date? { duration.map { start.addingTimeInterval($0) } }

    /// Dauer in Minuten, nur wenn plausibel (5 min … 6 h wie E23) – sonst nil: Eine vergessen beendete Einheit bleibt sichtbar
    /// und löschbar, verzerrt aber weder Session-RPE noch Minuten, Woche oder Basislinie. NaN/∞ fallen ebenso heraus.
    var minutes: Double? {
        duration.flatMap { HistoricalWorkout.durationRange.contains($0) ? $0 / 60 : nil }
    }

    /// Position in einem Spiel zur Anzeige/als Vorschlag: die eingetragene (E17), sonst der Profil-Standard; nil bei anderen
    /// Einheiten. Auswertungen nach Position nutzen nur `football?.position` – der Profil-Standard gilt nie rückwirkend.
    func position(profile: PlayerProfile?) -> String? {
        guard kind.isMatch else { return nil }
        return football?.position ?? profile?.preferredPosition
    }

    var sport: HistoricalWorkout.Sport {
        kind.isFootball ? .football : kind == .run ? .running : .other
    }
}

nonisolated extension ActivitySession {
    /// PlayerPulse-Workout von der Watch (live aus TrainingStore).
    init(training: Training, rating: TrainingFeedback?) {
        self.init(
            id: training.id, source: .playerPulse, kind: Kind(training.type), start: training.date, duration: training.duration,
            title: training.session.test == SubmaxProtocol.id ? "Submax-Test" : training.type.title, isIndoor: false,
            // Training kennt „nicht gemessen“ nur als 0 – hier wieder als Lücke.
            distance: training.distance > 0 ? training.distance : nil, energy: training.energy > 0 ? training.energy : nil,
            heartRate: training.averageHR == nil && training.maxHR == nil && training.load == nil
                ? nil : HeartRate(average: training.averageHR, max: training.maxHR, load: training.load),
            hasRoute: nil, rating: rating.map { Rating(rpe: $0.rpe, source: $0.source) },
            football: nil, workoutID: training.id, matchID: nil
        )
    }

    /// Workout einer anderen App oder der Apple-Watch-Workout-App aus der Health-Historie.
    init(workout: HistoricalWorkout, rating: TrainingFeedback?) {
        let kind: Kind = switch workout.sport {
        case .football: .teamTraining // Unbekanntes wird als Training gelesen (E9)
        case .running: .run
        case .other: .other
        }
        self.init(
            id: workout.id, source: workout.source == .appleWatch ? .appleWatch : .otherApp, kind: kind, start: workout.start,
            duration: workout.duration, title: workout.activityName, isIndoor: workout.isIndoor,
            distance: workout.distance, energy: workout.energy,
            heartRate: workout.averageHR == nil && workout.maxHR == nil ? nil : HeartRate(average: workout.averageHR, max: workout.maxHR, load: nil),
            hasRoute: nil, rating: rating.map { Rating(rpe: $0.rpe, source: $0.source) },
            football: nil, workoutID: workout.id, matchID: nil
        )
    }

    /// Spiel ohne Uhr (E20): Start = Anstoß, Dauer = eingegebene Dauer inkl. Aufwärmen.
    init(match: MatchRecord) {
        let match = match.sanitized
        self.init(
            id: match.id, source: .manual, kind: match.type == .friendly ? .friendly : .match, start: match.date,
            duration: match.sessionMinutes.map { Double($0) * 60 }, title: String(localized: "Spiel ohne Uhr"), isIndoor: false,
            distance: nil, energy: nil, heartRate: nil, hasRoute: false,
            rating: match.rpe.map { Rating(rpe: $0, source: .phone) },
            football: FootballDetails(match), workoutID: nil, matchID: match.id
        )
    }

    /// Belastung dieser Einheit in genau EINER Messgröße, mit Quelle – nil, wenn dafür nichts gemessen oder bewertet ist.
    /// Nie umgerechnet: Session-RPE = RPE × Minuten inkl. Aufwärmen (Foster, E6), HF = gespeicherte TRIMP, Zeit = Minuten.
    func load(_ metric: LoadMetric) -> LoadEntry? {
        let value: Double? = switch metric {
        case .sessionRPE: rating.flatMap { TrainingFeedback.rpeRange.contains($0.rpe) ? $0.rpe : nil }.flatMap { rpe in minutes.map { Double(rpe) * $0 } }
        case .heartRate: heartRate?.load
        case .minutes: minutes
        }
        return value.map { LoadEntry(date: start, load: $0, type: kind.sessionType, metric: metric, source: source, sessionID: id) }
    }

    /// Alle vorhandenen Belastungen – je Messgröße ein eigener Wert (z. B. Session-RPE 720, HF 350, 90 min), nie verrechnet.
    var loads: [LoadEntry] {
        LoadMetric.allCases.compactMap(load)
    }

    /// Alle Einheiten aus den Quellen, jede genau einmal, ältester zuerst.
    /// - PlayerPulse-Einheiten kommen aus `trainings` (live), andere Workouts aus der deduplizierten Historie (E24).
    /// - Ausgeblendete Aufzeichnungen fallen VOR dem Verknüpfen weg: ein Spiel ohne Uhr steht dann für sich.
    /// - Spiel ohne Uhr: `workoutID` → diese Aufzeichnung; sonst (oder fehlt/ausgeblendet) überlappt eine FUSSBALL-Aufzeichnung
    ///   Aufwärmen … Abpfiff (E20) → dasselbe Spiel: Die Aufzeichnung wird zum Spiel, liefert Dauer, HF und – falls bewertet – die
    ///   RPE; sonst gilt die RPE des Spiels. Andere Sportarten (Radfahrt zum Platz) nehmen kein Spiel auf.
    ///   Eine Aufzeichnung nimmt höchstens ein Spiel auf: Mehrere freie Kandidaten (Turnier) → die mit dem Start am nächsten am
    ///   Anstoß; überlappt nur eine schon belegte Aufzeichnung, ist der Eintrag ein Duplikat desselben Spiels und fällt weg.
    ///   Explizite `workoutID` zuerst, dann nach Anstoß und ID – dieselbe Eingabe ergibt immer dieselbe Zuordnung.
    /// ponytail: O(Spiele × Aufzeichnungen) – bei Tausenden Einträgen nach Datum vorfiltern.
    /// - Timelines hängen an der Workout-UUID, sonst am Spiel-Datensatz (auch wenn eine Aufzeichnung das Spiel übernimmt).
    static func merge(trainings: [Training], workouts: [HistoricalWorkout], matches: [MatchRecord],
                      ratings: [UUID: TrainingFeedback], hidden: Set<UUID> = [],
                      timelines: [UUID: MatchTimeline] = [:], notes: [UUID: SessionNote] = [:]) -> [ActivitySession] {
        let own = Set(trainings.map(\.id))
        var recordings = trainings.map { ActivitySession(training: $0, rating: ratings[$0.id]) }
            + workouts.filter { $0.source != .playerPulse && !own.contains($0.id) }.map { ActivitySession(workout: $0, rating: ratings[$0.id]) }
        recordings.removeAll { hidden.contains($0.id) }

        var manual: [ActivitySession] = []
        let ordered = matches.map(\.sanitized).filter { !hidden.contains($0.id) }.sorted {
            ($0.workoutID == nil ? 1 : 0, $0.date, $0.id.uuidString) < ($1.workoutID == nil ? 1 : 0, $1.date, $1.id.uuidString)
        }
        for match in ordered {
            let window = DateInterval(start: match.date.addingTimeInterval(-Readiness.warmupBeforeKickoff),
                                      duration: Readiness.warmupBeforeKickoff + Readiness.manualMatchDuration)
            let overlapping = recordings.indices.filter { i in
                recordings[i].kind.isFootball && recordings[i].end.map {
                    window.intersects(DateInterval(start: recordings[i].start, end: max(recordings[i].start, $0)))
                } ?? false
            }
            let target = match.workoutID.flatMap { id in recordings.firstIndex { $0.workoutID == id } }
                ?? overlapping.filter { recordings[$0].matchID == nil }.min {
                    abs(recordings[$0].start.timeIntervalSince(match.date)) < abs(recordings[$1].start.timeIntervalSince(match.date))
                }
            guard let index = target else {
                // Keine Aufzeichnung → eigene Einheit; nur belegte → Duplikat desselben Spiels.
                if overlapping.isEmpty { manual.append(ActivitySession(match: match)) }
                continue
            }
            guard recordings[index].matchID == nil else { continue } // explizit auf eine schon belegte Aufzeichnung
            recordings[index].matchID = match.id
            recordings[index].football = FootballDetails(match)
            // Das Spiel-Formular ist die einzige Eingabe für Spieldaten → die Aufzeichnung ist das Spiel (auch von PlayerPulse).
            recordings[index].kind = match.type == .friendly ? .friendly : .match
            // Bewertung der Aufzeichnung hat Vorrang; unbewertet (typisch Workout-App) zählt die RPE aus dem Spiel-Formular.
            recordings[index].rating = recordings[index].rating ?? match.rpe.map { Rating(rpe: $0, source: .phone) }
        }
        return (recordings + manual).map { session in
            var session = session
            // Anker wie bei allen Daten pro Einheit (E29): Workout, sonst Spiel-Datensatz – nie die wechselnde session.id allein.
            session.timeline = timelines[session.workoutID ?? session.id] ?? session.matchID.flatMap { timelines[$0] }
            return session.applying(notes[session.id])
        }.sorted { $0.start < $1.start }
    }
}
