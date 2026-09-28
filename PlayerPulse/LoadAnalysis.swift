import Foundation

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

    /// 28 Tage, ältester zuerst, letzter = heute.
    let dailyLoads: [Double]
    /// 4 rollende 7-Tage-Blöcke, ältester zuerst, letzter = die letzten 7 Tage inkl. heute.
    let weeklyLoads: [Double]
    let acute: Double
    /// acute aufgeteilt nach Trainingsart; Arten ohne Belastung in den letzten 7 Tagen fehlen.
    let acuteByType: [SessionType: Double]
    let previous: Double
    /// Tage seit dem ältesten Training + 1 (heute = 1), 0 ohne Trainings.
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

    init(_ trainings: [Training], now: Date = .now, calendar: Calendar = Calendar(identifier: .iso8601)) {
        // 12 Uhr statt Mitternacht: In Zeitzonen, deren Sommerzeit um 0 Uhr beginnt, verschiebt startOfDay sonst den Tageszähler.
        let noon = { calendar.date(bySettingHour: 12, minute: 0, second: 0, of: $0)! }
        let today = noon(now)
        let loadsByDaysAgo = trainings.compactMap { training -> (daysAgo: Int, load: Double, type: SessionType)? in
            guard let daysAgo = calendar.dateComponents([.day], from: noon(training.date), to: today).day, daysAgo >= 0 else { return nil }
            return (daysAgo, training.load, training.type)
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
                return "Noch keine Trainings. Der Status erscheint nach 2 Wochen Training."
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
