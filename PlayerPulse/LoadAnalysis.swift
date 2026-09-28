import Foundation

/// Messgrößen nie mischen: HF-Belastung (~250 für 90 min) und Session-RPE (8 × 90 = 720) haben verschiedene Skalen.
nonisolated enum LoadMetric: Equatable {
    case heartRate, sessionRPE
    /// Trainingsminuten aller Workouts aus Apple Health – Volumen ohne Intensität, für die Zeit vor PlayerPulse.
    case minutes

    var title: String {
        switch self {
        case .heartRate: "HF-Belastung"
        case .sessionRPE: "Session-RPE"
        case .minutes: "Trainingsminuten"
        }
    }
}

/// Ein Belastungswert einer Einheit – trägt seine Messgröße, damit eine Analyse nur gleichartige Werte verrechnet.
nonisolated struct LoadEntry: Equatable {
    let date: Date
    let load: Double
    let type: SessionType
    let metric: LoadMetric
}

nonisolated extension LoadEntry {
    /// Objektiv: HF-basierte Belastung (Edwards-TRIMP) von der Watch; nil ohne HF-Messung.
    static func trimp(_ training: Training) -> LoadEntry? {
        training.load.map { LoadEntry(date: training.date, load: $0, type: training.type, metric: .heartRate) }
    }

    /// Volumen: Minuten eines Workouts aus der Health-Historie (alle Sportarten; Nicht-Fußball als individuelle Einheit).
    static func minutes(_ workout: HistoricalWorkout) -> LoadEntry {
        LoadEntry(date: workout.start, load: workout.duration / 60, type: workout.sport == .football ? .training : .individual, metric: .minutes)
    }

    /// Subjektiv: Session-RPE (Foster) = RPE × Minuten; nil ohne gültige Bewertung.
    /// Minuten = aktive Dauer der ganzen Einheit inkl. Aufwärmen (Standard: Workout-Dauer). `minutes` nur für Einheiten
    /// ohne Uhr (eingegebene Dauer) – NICHT „Einsatzminuten“, die gehören zur Matchanalyse, nicht zur Belastung.
    static func sessionRPE(_ training: Training, rpe: Int?, minutes: Double? = nil) -> LoadEntry? {
        let minutes = minutes ?? training.duration / 60
        // Plausibel: mehr als 0 bis 24 h. NaN/∞ oder Tippfehler würden sonst die Analyse beim Runden abstürzen lassen.
        guard let rpe, TrainingFeedback.rpeRange.contains(rpe), minutes > 0, minutes <= 24 * 60 else { return nil }
        return LoadEntry(date: training.date, load: Double(rpe) * minutes, type: training.type, metric: .sessionRPE)
    }

    /// Session-RPE für Fußball aus anderen Apps (z. B. Apple-Workout-App): RPE × Workout-Dauer; nil ohne gültige Bewertung.
    static func sessionRPE(_ workout: HistoricalWorkout, rpe: Int?) -> LoadEntry? {
        let minutes = workout.duration / 60
        guard let rpe, TrainingFeedback.rpeRange.contains(rpe), minutes > 0, minutes <= 24 * 60 else { return nil }
        return LoadEntry(date: workout.start, load: Double(rpe) * minutes, type: .training, metric: .sessionRPE)
    }
}

/// Belastungsstatus nach dem Acute:Chronic-Workload-Prinzip: Belastung der letzten 7 Tage (akut)
/// im Verhältnis zur mittleren Wochenbelastung der letzten bis zu 4 Wochen (chronisch).
/// 80–130 % gilt in der Sportwissenschaft als ausgewogener Bereich (Gabbett 2016).
/// Reine Trainingssteuerung, keine medizinische Aussage.
nonisolated struct LoadAnalysis {
    enum Status: Equatable {
        case recovery, normal, high

        var title: String {
            switch self {
            case .recovery: "Erholung"
            case .normal: "Normal"
            case .high: "Hohe Belastung"
            }
        }
    }

    static let days = 28
    /// Grenzen in ganzen Prozent, damit angezeigte Zahl und Status nie auseinanderfallen (79,6 % → „80 %“ → Normal).
    static let recoveryBelow = 80
    static let highAbove = 130
    /// Neue Nutzer: ab 2 vollen Wochen gibt es einen vorläufigen Status, ab 4 Wochen den endgültigen.
    static let minimumBaselineWeeks = 2

    /// Messgröße aller verrechneten Werte.
    let metric: LoadMetric

    /// 28 Tage, ältester zuerst, letzter = heute.
    let dailyLoads: [Double]
    /// 4 rollende 7-Tage-Blöcke, ältester zuerst, letzter = die letzten 7 Tage inkl. heute.
    let weeklyLoads: [Double]
    let acute: Double
    /// acute aufgeteilt nach Trainingsart; Arten ohne Belastung in den letzten 7 Tagen fehlen.
    let acuteByType: [SessionType: Double]
    let previous: Double
    /// Tage seit dem ältesten Eintrag + 1 (heute = 1), 0 ohne Einträge.
    let historyDays: Int
    /// Voll abgedeckte Wochen der Basis, höchstens 4.
    let baselineWeeks: Int
    /// Mittlere Wochenbelastung der Basis; 0, solange die Basis für einen Status zu kurz ist.
    let chronic: Double
    let ratio: Double?
    /// ratio in ganzen Prozent – Grundlage für Status und Anzeige.
    let percent: Int?
    let change: Double?
    let status: Status?

    /// Heutige Anzeige: HF-Belastung. Einheiten ohne HF-Messung zählen nicht (weder als 0 noch für die Historie).
    init(_ trainings: [Training], now: Date = .now, calendar: Calendar = Calendar(identifier: .iso8601)) {
        self.init(entries: trainings.compactMap(LoadEntry.trimp), metric: .heartRate, now: now, calendar: calendar)
    }

    /// Session-RPE aus Watch-Einheiten + Spielen ohne Watch. Unbewertete Einheiten fehlen – eine Lücke, nie 0.
    init(sessionRPE trainings: [Training], ratings: [UUID: TrainingFeedback], matches: [MatchRecord] = [],
         now: Date = .now, calendar: Calendar = Calendar(identifier: .iso8601)) {
        let entries = trainings.compactMap { LoadEntry.sessionRPE($0, rpe: ratings[$0.id]?.rpe) } + matches.compactMap(\.sessionRPE)
        self.init(entries: entries, metric: .sessionRPE, now: now, calendar: calendar)
    }

    /// Verrechnet ausschließlich Einträge der angegebenen Messgröße – andere werden ignoriert, nie vermischt.
    init(entries: [LoadEntry], metric: LoadMetric, now: Date = .now, calendar: Calendar = Calendar(identifier: .iso8601)) {
        self.metric = metric
        let entries = entries.filter { $0.metric == metric }
        // 12 Uhr statt Mitternacht: In Zeitzonen, deren Sommerzeit um 0 Uhr beginnt, verschiebt startOfDay sonst den Tageszähler.
        let noon = { calendar.date(bySettingHour: 12, minute: 0, second: 0, of: $0)! }
        let today = noon(now)
        let loadsByDaysAgo = entries.compactMap { entry -> (daysAgo: Int, load: Double, type: SessionType)? in
            guard let daysAgo = calendar.dateComponents([.day], from: noon(entry.date), to: today).day, daysAgo >= 0 else { return nil }
            return (daysAgo, entry.load, entry.type)
        }

        var daily = Array(repeating: 0.0, count: Self.days)
        for entry in loadsByDaysAgo where entry.daysAgo < Self.days {
            daily[Self.days - 1 - entry.daysAgo] += entry.load
        }
        dailyLoads = daily
        weeklyLoads = stride(from: 0, to: Self.days, by: 7).map { daily[$0..<$0 + 7].reduce(0, +) }
        acute = weeklyLoads[3]
        acuteByType = loadsByDaysAgo
            .filter { $0.daysAgo < 7 && $0.load > 0 }
            .reduce(into: [:]) { $0[$1.type, default: 0] += $1.load }
        previous = weeklyLoads[2]

        historyDays = loadsByDaysAgo.map(\.daysAgo).max().map { $0 + 1 } ?? 0
        baselineWeeks = min(4, historyDays / 7)
        chronic = baselineWeeks >= Self.minimumBaselineWeeks
            ? weeklyLoads.suffix(baselineWeeks).reduce(0, +) / Double(baselineWeeks)
            : 0
        ratio = chronic > 0 ? acute / chronic : nil
        percent = ratio.map { Int(($0 * 100).rounded()) }
        change = previous > 0 ? (acute - previous) / previous : nil

        if baselineWeeks < Self.minimumBaselineWeeks {
            status = nil
        } else if let percent {
            status = percent < Self.recoveryBelow ? .recovery : percent > Self.highAbove ? .high : .normal
        } else {
            status = .recovery // keine Belastung im ganzen Vergleichszeitraum
        }
    }

    var isProvisional: Bool {
        status != nil && baselineWeeks < 4
    }

    var explanation: String {
        guard let status else {
            if historyDays == 0 {
                return "Noch keine gemessene Belastung. Der Status erscheint nach 2 Wochen Training."
            }
            let remaining = Self.minimumBaselineWeeks * 7 - historyDays
            return "Noch zu wenig Daten: Der Status vergleicht deine letzten 7 Tage mit deinem Wochenschnitt und erscheint in \(remaining) \(remaining == 1 ? "Tag" : "Tagen")."
        }
        guard let percent else {
            return "In deinem Vergleichszeitraum gab es keine Belastung – du startest ausgeruht."
        }
        let level = "Die letzten 7 Tage liegen bei \(percent) % deines Wochenschnitts"
            + (isProvisional ? " (vorläufig, Basis \(baselineWeeks) Wochen)" : "")
        switch status {
        case .recovery:
            return level + " – eine ruhige Phase, in der sich dein Körper erholen kann."
        case .normal:
            return level + " – im ausgewogenen Bereich von \(Self.recoveryBelow)–\(Self.highAbove) %."
        case .high where previous == 0:
            return level + ". Nach einer Pause ist schon eine normale Einheit ein großer Sprung – steigere dich schrittweise."
        case .high:
            return level + " – deutlich darüber. Schnelle Belastungssprünge gelten in der Sportwissenschaft als Risikofaktor."
        }
    }
}

/// Fußball-Belastung (E28): je Messgröße eine eigene Analyse, nie gemischt. Hauptbelastung = Session-RPE, sobald genug
/// Fußballeinheiten bewertet sind, sonst HF (wenn genug Einheiten HF haben), sonst Trainingsminuten aller Health-Workouts.
nonisolated struct FootballLoad {
    /// Mindestanteil bewerteter (bzw. mit HF gemessener) Fußballeinheiten der letzten 28 Tage, damit Session-RPE (bzw. HF)
    /// die Hauptbelastung ist – sonst ließe ein unbewertetes Spiel oder ein Spiel ohne Uhr die Woche zu leicht aussehen.
    static let minimumRatedShare = 0.8

    /// Spiele ohne Watch, die nicht schon als Watch-Aufzeichnung vorliegen: Überlappt eine Aufzeichnung mit
    /// Aufwärmen … Abpfiff, ist es dasselbe Spiel und zählt nicht doppelt (E20).
    let manualMatches: [MatchRecord]
    /// Fußballeinheiten der letzten 28 Tage (PlayerPulse, Spiele ohne Uhr, Fußball aus anderen Apps), davon mit gültiger
    /// Session-RPE bzw. mit HF-Belastung (nur PlayerPulse misst sie).
    let sessions: Int
    let rated: Int
    let measured: Int
    let sessionRPE: LoadAnalysis
    let heartRate: LoadAnalysis
    /// nil ohne Health-Workouts.
    let minutes: LoadAnalysis?

    init(trainings: [Training], ratings: [UUID: TrainingFeedback], matches: [MatchRecord], history: [HistoricalWorkout],
         now: Date = .now, calendar: Calendar = Calendar(identifier: .iso8601)) {
        // Fußball aus anderen Apps; die per `including` ergänzten Spiele ohne Uhr stecken schon in manualMatches.
        let matchIDs = Set(matches.map(\.id))
        let external = history.filter { $0.sport == .football && $0.source != .playerPulse && !matchIDs.contains($0.id) }
        // Aufzeichnungen (PlayerPulse oder andere App), die ein Spiel ohne Uhr überlappen, sind dieselbe Partie (E20).
        let recordings = trainings.map { DateInterval(start: $0.date, duration: max(0, $0.duration)) }
            + external.map { DateInterval(start: $0.start, end: $0.end) }
        manualMatches = matches.filter { match in
            let window = DateInterval(start: match.date.addingTimeInterval(-Readiness.warmupBeforeKickoff),
                                      duration: Readiness.warmupBeforeKickoff + Readiness.manualMatchDuration)
            return match.workoutID == nil && !recordings.contains { window.intersects($0) }
        }
        let days = DayCounter(now: now, calendar: calendar)
        let inWindow = { (date: Date) in days.age(date).map { $0 < LoadAnalysis.days } ?? false }
        let window = trainings.filter { inWindow($0.date) }
        let manualWindow = manualMatches.filter { inWindow($0.date) }
        let externalWindow = external.filter { inWindow($0.start) }
        sessions = window.count + manualWindow.count + externalWindow.count
        // Bewertet = ergibt einen gültigen Session-RPE-Wert (nicht nur: hat irgendeine Bewertung).
        rated = window.filter { LoadEntry.sessionRPE($0, rpe: ratings[$0.id]?.rpe) != nil }.count
            + manualWindow.filter { $0.sessionRPE != nil }.count
            + externalWindow.filter { LoadEntry.sessionRPE($0, rpe: ratings[$0.id]?.rpe) != nil }.count
        measured = window.filter { $0.load != nil }.count
        let entries = trainings.compactMap { LoadEntry.sessionRPE($0, rpe: ratings[$0.id]?.rpe) }
            + manualMatches.compactMap(\.sessionRPE)
            + external.compactMap { LoadEntry.sessionRPE($0, rpe: ratings[$0.id]?.rpe) }
        sessionRPE = LoadAnalysis(entries: entries, metric: .sessionRPE, now: now, calendar: calendar)
        heartRate = LoadAnalysis(trainings, now: now, calendar: calendar)
        minutes = history.isEmpty ? nil : LoadAnalysis(entries: history.map(LoadEntry.minutes), metric: .minutes, now: now, calendar: calendar)
    }

    var ratedShare: Double {
        sessions == 0 ? 0 : Double(rated) / Double(sessions)
    }

    var measuredShare: Double {
        sessions == 0 ? 0 : Double(measured) / Double(sessions)
    }

    /// In Fußball-Reihenfolge; Session-RPE nur mit genug Bewertungen, HF nur, wenn genug Einheiten HF haben.
    /// Ohne Einheiten in 28 Tagen fehlt keine Messung – dann bleibt HF („keine Belastung in 4 Wochen“) möglich.
    var candidates: [LoadAnalysis] {
        [ratedShare >= Self.minimumRatedShare ? sessionRPE : nil,
         sessions == 0 || measuredShare >= Self.minimumRatedShare ? heartRate : nil,
         minutes].compactMap { $0 }
    }

    /// Grundlage für Status und Bereitschaft: die erste Messgröße mit Status.
    var primary: LoadAnalysis? {
        candidates.first { $0.status != nil }
    }

    /// Angezeigte Hauptbelastung: primary, sonst die erste Messgröße mit Daten (Status folgt nach 2 Wochen).
    var shown: LoadAnalysis? {
        primary ?? candidates.first { $0.historyDays > 0 }
    }

    /// Übrige Messgrößen mit Belastung in den letzten 7 Tagen – nur als eigene Zahl „ergänzend“, nie verrechnet.
    var supplementary: [LoadAnalysis] {
        [sessionRPE, heartRate, minutes].compactMap { $0 }.filter { $0.metric != shown?.metric && $0.acute > 0 }
    }

    /// Warum diese Messgröße angezeigt wird – Transparenz statt Mischwert. nil ohne Belastung.
    var basis: String? {
        guard let shown else { return nil }
        let rating = sessions == 0 ? "noch keine Fußballeinheiten in 28 Tagen" : "\(rated) von \(sessions) Einheiten (28 T) bewertet"
        if shown.metric == .sessionRPE {
            return "Session-RPE = RPE × Minuten inkl. Aufwärmen · \(rating)"
        }
        let what = shown.metric == .heartRate ? "HF-Belastung: nur PlayerPulse-Einheiten mit Uhr" : "Trainingsminuten aller Workouts aus Apple Health"
        let why = ratedShare >= Self.minimumRatedShare
            ? "Session-RPE hat noch keine 2 Wochen Verlauf"
            : "Session-RPE ab \(Int(Self.minimumRatedShare * 100)) % bewerteter Einheiten – \(rating)"
        let heartRateGap = shown.metric == .minutes && sessions > 0 && measuredShare < Self.minimumRatedShare
            ? " · HF nur bei \(measured) von \(sessions) Einheiten gemessen" : ""
        return "\(what) · \(why)\(heartRateGap)"
    }

    /// „Ergänzend, nicht verrechnet: HF-Belastung 312 · Trainingsminuten 245 min“; nil ohne weitere Messgrößen.
    var supplementaryText: String? {
        guard !supplementary.isEmpty else { return nil }
        return "Ergänzend, nicht verrechnet: " + supplementary.map { analysis in
            let value = Format.load(analysis.acute)
            return switch analysis.metric {
            case .sessionRPE: "Session-RPE \(value) (\(ratedShare >= Self.minimumRatedShare ? "noch kurzer Verlauf" : "unvollständig"))"
            case .heartRate: "HF-Belastung \(value)"
            case .minutes: "Trainingsminuten \(value) min"
            }
        }.joined(separator: " · ")
    }
}
