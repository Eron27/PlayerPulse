import Foundation

/// Messgrößen nie mischen: HF-Belastung (~250 für 90 min) und Session-RPE (8 × 90 = 720) haben verschiedene Skalen.
nonisolated enum LoadMetric: Equatable, CaseIterable {
    case sessionRPE, heartRate
    /// Trainingsminuten – Volumen ohne Intensität, für alle Workouts (auch aus der Zeit vor PlayerPulse).
    case minutes

    var title: String {
        switch self {
        case .heartRate: "HF-Belastung"
        case .sessionRPE: "Session-RPE"
        case .minutes: String(localized: "Trainingsminuten")
        }
    }
}

/// Ein Belastungswert einer Einheit – trägt Messgröße (= Berechnungsmethode) und Quelle, damit eine Analyse nur gleichartige
/// Werte verrechnet und jeder Wert nachvollziehbar bleibt. Erzeugt über `ActivitySession.load(_:)`.
nonisolated struct LoadEntry: Equatable {
    let date: Date
    let load: Double
    let type: SessionType
    let metric: LoadMetric
    var source: ActivitySession.Source?
    var sessionID: UUID?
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
            case .recovery: String(localized: "Erholung")
            case .normal: String(localized: "Normal")
            case .high: String(localized: "Hohe Belastung")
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

    /// Die Belastung der Einheiten in genau einer Messgröße. Einheiten ohne diese Messgröße fehlen – eine Lücke, nie 0.
    init(sessions: [ActivitySession], metric: LoadMetric, now: Date = .now, calendar: Calendar = Calendar(identifier: .iso8601)) {
        self.init(entries: sessions.compactMap { $0.load(metric) }, metric: metric, now: now, calendar: calendar)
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
                return String(localized: "Noch keine gemessene Belastung. Der Status erscheint nach 2 Wochen Training.")
            }
            let remaining = Self.minimumBaselineWeeks * 7 - historyDays
            return String(localized: "Noch zu wenig Daten: Der Status vergleicht deine letzten 7 Tage mit deinem Wochenschnitt und erscheint in \(remaining) \(remaining == 1 ? String(localized: "Tag") : String(localized: "Tagen")).")
        }
        guard let percent else {
            return String(localized: "In deinem Vergleichszeitraum gab es keine Belastung – du startest ausgeruht.")
        }
        let level = String(localized: "Die letzten 7 Tage liegen bei \(percent) % deines Wochenschnitts")
            + (isProvisional ? String(localized: " (vorläufig, Basis \(baselineWeeks) Wochen)") : "")
        switch status {
        case .recovery:
            return level + String(localized: " – eine ruhige Phase, in der sich dein Körper erholen kann.")
        case .normal:
            return level + String(localized: " – im Bereich deines Üblichen (PlayerPulse-Grenzen \(Self.recoveryBelow)–\(Self.highAbove) %).")
        case .high where previous == 0:
            return level + String(localized: ". Nach einer Pause wirkt schon eine normale Woche rechnerisch wie ein großer Sprung.")
        case .high:
            return level + String(localized: " – deutlich über deinem Üblichen (PlayerPulse-Grenze \(Self.highAbove) %). Ein Grund, auf die Erholung zu achten – keine Verletzungsprognose.")
        }
    }
}

/// Fußball-Belastung (E28): je Messgröße eine eigene Analyse, nie gemischt. Hauptbelastung = Session-RPE, sobald genug
/// Fußballeinheiten bewertet sind, sonst HF (wenn genug Einheiten HF haben), sonst Trainingsminuten aller Health-Workouts.
nonisolated struct FootballLoad {
    /// Mindestanteil bewerteter (bzw. mit HF gemessener) Fußballeinheiten der letzten 28 Tage, damit Session-RPE (bzw. HF)
    /// die Hauptbelastung ist – sonst ließe ein unbewertetes Spiel oder ein Spiel ohne Uhr die Woche zu leicht aussehen.
    static let minimumRatedShare = 0.8

    /// Fußballeinheiten der letzten 28 Tage (PlayerPulse, Spiele ohne Uhr, Fußball aus anderen Apps), davon mit gültiger
    /// Session-RPE bzw. mit HF-Belastung (nur PlayerPulse misst sie).
    let sessions: Int
    let rated: Int
    let measured: Int
    let sessionRPE: LoadAnalysis
    let heartRate: LoadAnalysis
    /// nil ohne Einheit mit bekannter Dauer.
    let minutes: LoadAnalysis?

    /// `sessions` aus `ActivitySession.merge` – dort ist jede Einheit genau einmal (Spiel ohne Uhr + Aufzeichnung = eine).
    init(sessions all: [ActivitySession], now: Date = .now, calendar: Calendar = Calendar(identifier: .iso8601)) {
        let days = DayCounter(now: now, calendar: calendar)
        let window = all.filter { $0.kind.isFootball && days.age($0.start).map { $0 < LoadAnalysis.days } ?? false }
        sessions = window.count
        // Bewertet = ergibt einen gültigen Session-RPE-Wert (nicht nur: hat irgendeine Bewertung).
        rated = window.filter { $0.load(.sessionRPE) != nil }.count
        measured = window.filter { $0.load(.heartRate) != nil }.count
        // Session-RPE ist die Fußballbelastung: bewertete Läufe o. Ä. (alte Bewertungen) zählen nicht mit.
        sessionRPE = LoadAnalysis(sessions: all.filter { $0.kind.isFootball }, metric: .sessionRPE, now: now, calendar: calendar)
        heartRate = LoadAnalysis(sessions: all, metric: .heartRate, now: now, calendar: calendar)
        minutes = all.contains { $0.minutes != nil } ? LoadAnalysis(sessions: all, metric: .minutes, now: now, calendar: calendar) : nil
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

    /// Grundlage für Status und Tagesform: die erste Messgröße mit Status.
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
        let rating = sessions == 0 ? String(localized: "noch keine Fußballeinheiten in 28 Tagen") : String(localized: "\(rated) von \(sessions) Einheiten (28 T) bewertet")
        if shown.metric == .sessionRPE {
            return String(localized: "Session-RPE = RPE × Minuten inkl. Aufwärmen · \(rating)")
        }
        let what = shown.metric == .heartRate ? String(localized: "HF-Belastung: nur PlayerPulse-Einheiten mit Uhr") : String(localized: "Trainingsminuten aller Workouts aus Apple Health")
        let why = ratedShare >= Self.minimumRatedShare
            ? String(localized: "Session-RPE hat noch keine 2 Wochen Verlauf")
            : String(localized: "Session-RPE ab \(Int(Self.minimumRatedShare * 100)) % bewerteter Einheiten – \(rating)")
        let heartRateGap = shown.metric == .minutes && sessions > 0 && measuredShare < Self.minimumRatedShare
            ? String(localized: " · HF nur bei \(measured) von \(sessions) Einheiten gemessen") : ""
        return "\(what) · \(why)\(heartRateGap)"
    }

    /// „Ergänzend, nicht verrechnet: HF-Belastung 312 · Trainingsminuten 245 min“; nil ohne weitere Messgrößen.
    var supplementaryText: String? {
        guard !supplementary.isEmpty else { return nil }
        return String(localized: "Ergänzend, nicht verrechnet: ") + supplementary.map { analysis in
            let value = Format.load(analysis.acute)
            return switch analysis.metric {
            case .sessionRPE: String(localized: "Session-RPE \(value) (\(ratedShare >= Self.minimumRatedShare ? String(localized: "noch kurzer Verlauf") : String(localized: "unvollständig")))")
            case .heartRate: "HF-Belastung \(value)"
            case .minutes: String(localized: "Trainingsminuten \(value) min")
            }
        }.joined(separator: " · ")
    }
}

/// Belastung je Kalenderwoche (Mo–So) über einen frei wählbaren Zeitraum (E43) – genau EINE Messgröße, nie gemischt.
/// Wochen ab der ersten Einheit (bzw. Zeitraumbeginn) bis zur Woche des Endes; Wochen ohne Einheit zählen 0 (wie in
/// `LoadAnalysis`: Tage ohne Training sind Ruhetage, keine Lücken).
nonisolated enum LoadHistory {
    struct Week: Equatable, Sendable {
        /// Montag 0 Uhr.
        let start: Date
        let load: Double
    }

    static func weekly(_ entries: [LoadEntry], in interval: DateInterval?, now: Date = .now,
                       calendar: Calendar = Calendar(identifier: .iso8601)) -> [Week] {
        let end = min(interval?.end ?? now, now)
        let inRange = entries.filter { $0.date < end && $0.date >= (interval?.start ?? .distantPast) }
        guard let first = interval?.start ?? inRange.map(\.date).min(),
              var week = calendar.dateInterval(of: .weekOfYear, for: first)?.start else { return [] }
        let sums = Dictionary(grouping: inRange) { calendar.dateInterval(of: .weekOfYear, for: $0.date)?.start ?? $0.date }
            .mapValues { $0.reduce(0) { $0 + $1.load } }
        var weeks: [Week] = []
        while week < end {
            weeks.append(Week(start: week, load: sums[week] ?? 0))
            guard let next = calendar.date(byAdding: .weekOfYear, value: 1, to: week) else { break }
            week = next
        }
        return weeks
    }
}
