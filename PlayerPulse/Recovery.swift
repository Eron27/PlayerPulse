import Foundation

/// Ein Wert pro Kalendertag (date = Tagesbeginn).
nonisolated struct DayValue: Equatable {
    let date: Date
    let value: Double
}

/// Erholungsdaten aus Apple Health, bereits bereinigt. Fehlendes bleibt leer – nie geschätzt.
nonisolated struct RecoveryData {
    var sleepHours: [DayValue] = []
    var restingHR: [DayValue] = []
    var hrv: [DayValue] = []
    /// Nur Anzeige: Cardio-Fitness ändert sich langsam und sagt nichts über die heutige Tagesform.
    var vo2max: DayValue?
}

/// Bereinigung roher Health-Werte: Unplausibles verwerfen statt korrigieren, Mehrfachquellen nicht doppelt zählen.
nonisolated enum HealthCleaning {
    static let restingHRRange = 30.0...120
    static let hrvRange = 5.0...250
    static let vo2maxRange = 15.0...90
    static let maxSleepHours = 16.0
    /// Tagesgrenze 18 Uhr: Schlaf, der ab 18 Uhr endet, zählt zur folgenden Nacht.
    static let nightShift: TimeInterval = 6 * 3600

    /// Schlaf pro Aufwachtag: überlappende Intervalle (z. B. Watch + Schlaf-App) vereinigen, dann dem Aufwachtag zuordnen.
    /// Tagesgrenze 18 Uhr: Schlaf, der ab 18 Uhr endet, zählt zur folgenden Nacht (kurzes Aufwachen vor Mitternacht).
    static func sleepNights(_ asleep: [DateInterval], calendar: Calendar) -> [DayValue] {
        var merged: [DateInterval] = []
        for interval in asleep.sorted(by: { $0.start < $1.start }) {
            if let last = merged.last, interval.start <= last.end {
                merged[merged.count - 1] = DateInterval(start: last.start, end: max(last.end, interval.end))
            } else {
                merged.append(interval)
            }
        }
        var hours: [Date: Double] = [:]
        for interval in merged {
            hours[calendar.startOfDay(for: interval.end.addingTimeInterval(nightShift)), default: 0] += interval.duration / 3600
        }
        return hours.filter { $0.value > 0 && $0.value <= maxSleepHours }
            .map { DayValue(date: $0.key, value: $0.value) }
            .sorted { $0.date < $1.date }
    }

    /// Mittel pro Kalendertag; Werte außerhalb `valid` (inkl. NaN) werden verworfen.
    static func dailyMeans(_ samples: [(date: Date, value: Double)], valid: ClosedRange<Double>, calendar: Calendar) -> [DayValue] {
        var sums: [Date: (sum: Double, count: Int)] = [:]
        for sample in samples where valid.contains(sample.value) {
            let day = calendar.startOfDay(for: sample.date)
            sums[day, default: (0, 0)].sum += sample.value
            sums[day, default: (0, 0)].count += 1
        }
        return sums.map { DayValue(date: $0.key, value: $0.value.sum / Double($0.value.count)) }
            .sorted { $0.date < $1.date }
    }
}

/// Ein einzeln nachvollziehbarer Faktor der Tagesform.
nonisolated struct RecoveryFactor: Equatable {
    enum Kind: CaseIterable {
        case load, sleep, restingHR, hrv, wellness, feel

        var title: String {
            switch self {
            case .load: String(localized: "Belastung")
            case .sleep: String(localized: "Schlaf")
            case .restingHR: String(localized: "Ruhepuls")
            case .hrv: "HRV"
            case .wellness: String(localized: "Wellness")
            case .feel: String(localized: "Empfinden")
            }
        }
    }

    enum Rating {
        case good, normal, attention
    }

    let kind: Kind
    /// 0–100.
    let score: Double
    let rating: Rating
    let detail: String
    /// Eigener Hinweis statt des Standardtexts der Art (z. B. nach einem Spiel).
    var note: String?
    /// Rohzahlen für Insights (Phase 10, E44): Messwert, eigener Normalwert (nil = kein persönlicher Vergleich) und
    /// Anzahl der Tage im Vergleich. Nur angehängt – Bewertung und Text bleiben unverändert.
    var value: Double? = nil
    var usual: Double? = nil
    var basisDays: Int = 0
    /// Tage seit der Messung (0 = heute).
    var age: Int = 0

    var title: String { kind.title }

    /// Einordnung in Worten – bewusst zurückhaltend.
    var summary: String {
        if kind == .load, note != nil { return String(localized: "nach Spiel") } // Quotient normal, auffällig nur wegen des Spiels
        if kind == .wellness, rating == .attention, let note { return note } // z. B. „Muskelkater erhöht“
        return switch (kind, rating) {
        case (.load, .good): String(localized: "im Rahmen")
        case (.load, .normal): String(localized: "erhöht")
        case (.load, .attention): String(localized: "hoch")
        case (.sleep, .good): String(localized: "gut")
        case (.sleep, .normal): String(localized: "etwas kurz")
        case (.sleep, .attention): String(localized: "kurz")
        case (.restingHR, .good), (.hrv, .good): String(localized: "stabil")
        case (.restingHR, .normal): String(localized: "leicht erhöht")
        case (.restingHR, .attention): String(localized: "erhöht")
        case (.hrv, .normal): String(localized: "leicht niedriger")
        case (.hrv, .attention): String(localized: "niedriger")
        case (.feel, .good): String(localized: "wie gewohnt")
        case (.feel, .normal): String(localized: "etwas härter")
        case (.feel, .attention): String(localized: "deutlich härter")
        case (.wellness, .good): String(localized: "gut")
        case (.wellness, .normal): String(localized: "etwas niedriger")
        case (.wellness, .attention): String(localized: "niedrig")
        }
    }

    /// Hinweis, wenn der Faktor auffällig ist.
    var hint: String {
        if let note { return note }
        return switch kind {
        case .load: String(localized: "Hohe Belastung erkannt")
        case .sleep: String(localized: "Schlaf unter deinem Durchschnitt")
        case .restingHR: String(localized: "Ruhepuls über deinem Durchschnitt")
        case .hrv: String(localized: "HRV unter deinem Durchschnitt")
        case .wellness: String(localized: "Wohlbefinden unter deinem Durchschnitt")
        case .feel: String(localized: "Einheiten fühlten sich härter an als sonst")
        }
    }
}

/// Wie stark ein Spiel/Testspiel nachwirkt (E34) – aus der tatsächlichen Belastung, nicht aus dem Etikett.
/// Session-RPE ≥ 600 AU hoch, ≥ 300 mittel, sonst gering. Ohne RPE: Pflichtspiel vorsichtig hoch (wie bisher),
/// Testspiel nach Spielzeit (eingetragene Minuten, sonst Timeline-Nettospielzeit, sonst Dauer): ab 60 min mittel.
nonisolated enum MatchStrain: Equatable {
    case high, moderate, low

    static let highLoad = 600.0
    static let moderateLoad = 300.0
    static let friendlyMinutes = 60.0

    init(session: ActivitySession) {
        if let load = session.load(.sessionRPE)?.load {
            self = load >= Self.highLoad ? .high : load >= Self.moderateLoad ? .moderate : .low
        } else if session.kind == .match {
            self = .high
        } else {
            // Eingetragene Einsatzminuten zuerst: die Timeline kennt keine späte Einwechslung.
            let minutes = session.football?.minutesPlayed.map(Double.init)
                ?? session.timeline?.playTime(at: session.end ?? .distantFuture).map { $0 / 60 } ?? session.minutes
            self = (minutes ?? 0) >= Self.friendlyMinutes ? .moderate : .low
        }
    }

    /// Abzug vom Belastungsfaktor nach Stunden seit Spielende.
    func penalty(hours: Double) -> Double {
        switch self {
        case .high: hours < 24 ? 25 : hours < 48 ? 15 : hours < 72 ? 5 : 0
        case .moderate: hours < 24 ? 10 : hours < 48 ? 5 : 0
        case .low: 0
        }
    }

    var title: String {
        switch self {
        case .high: String(localized: "hohe Belastung")
        case .moderate: String(localized: "mittlere Belastung")
        case .low: String(localized: "geringe Belastung")
        }
    }
}

/// „Wie bereit bin ich für meine nächste Fußballbelastung?“ – Score 0–100 aus den VERFÜGBAREN Faktoren.
/// Fehlende Daten lassen einen Faktor wegfallen (Gewichte werden neu verteilt), sie zählen nie als schlecht.
/// Trainingssteuerung, keine medizinische Aussage.
nonisolated struct Readiness {
    enum Status {
        case good, moderate, low

        var title: String {
            switch self {
            case .good: String(localized: "Gute Tagesform")
            case .moderate: String(localized: "Mittlere Tagesform")
            case .low: String(localized: "Niedrige Tagesform")
            }
        }
    }

    enum Trend {
        case rising, falling, stable

        var title: String {
            switch self {
            case .rising: String(localized: "steigend")
            case .falling: String(localized: "fallend")
            case .stable: String(localized: "stabil")
            }
        }
    }

    /// Gewichte in Prozent (Summe 100).
    static let weights: [RecoveryFactor.Kind: Int] = [.load: 30, .sleep: 20, .restingHR: 15, .hrv: 15, .wellness: 15, .feel: 5]
    /// Unter diesem Anteil verfügbarer Gewichte gibt es keinen Score – ein Faktor allein reicht nie
    /// (z. B. Belastung + ein weiterer Faktor oder Schlaf + Ruhepuls; Ruhepuls + HRV allein reichen nicht).
    static let minimumCoverage = 35
    /// Aufwärmen vor dem Anstoß: Eine Watch-Aufzeichnung, die mit Aufwärmen…Abpfiff überlappt, ist dasselbe Spiel.
    static let warmupBeforeKickoff: TimeInterval = 45 * 60
    /// Spielende eines Spiels ohne Watch = Anstoß + 105 min (Zeitbezug für die Regel nach dem Spiel, kein Messwert).
    static let manualMatchDuration: TimeInterval = 105 * 60
    /// Ein auffälliger Faktor begrenzt auf „Mittlere Tagesform“ – ein Ausreißer verschwindet nicht im Mittel.
    static let attentionCap = 74
    /// Ruhepuls gegen den Profilwert (E32): erst mehr als 10 bpm darüber gilt als auffällig (gegen Health: 5).
    static let profileRestingHRTolerance = 10.0

    /// Nur verfügbare Faktoren, in fester Reihenfolge.
    let factors: [RecoveryFactor]
    /// Summe der Gewichte verfügbarer Faktoren (0–100).
    let coverage: Int
    let score: Int?

    /// `sessions` aus `ActivitySession.merge` (jede Einheit genau einmal), `health` = Tagesreihen aus Apple Health,
    /// `profile` = manuelle Referenzen – nur als Rückfall, wenn Health zu wenig Daten hat (E32).
    init(sessions: [ActivitySession], health: RecoveryData, wellness: [WellnessEntry] = [], profile: PlayerProfile? = nil,
         now: Date = .now, calendar: Calendar = Calendar(identifier: .iso8601)) {
        let days = DayCounter(now: now, calendar: calendar)
        factors = [
            Self.load(sessions, now: now, calendar: calendar),
            Self.sleep(health.sleepHours, days),
            Self.restingHR(health.restingHR, profileBaseline: profile?.restingHRBaseline, days),
            Self.hrv(health.hrv, days),
            Self.wellness(wellness, days, calendar: calendar),
            Self.feel(sessions, days),
        ].compactMap { $0 }
        coverage = factors.reduce(0) { $0 + Self.weights[$1.kind, default: 0] }
        if coverage >= Self.minimumCoverage {
            let weighted = factors.reduce(0.0) { $0 + $1.score * Double(Self.weights[$1.kind, default: 0]) }
            let mean = Int((weighted / Double(coverage)).rounded())
            score = factors.contains { $0.rating == .attention } ? min(mean, Self.attentionCap) : mean
        } else {
            score = nil
        }
    }

    var status: Status? {
        score.map { $0 >= 75 ? .good : $0 >= 50 ? .moderate : .low }
    }

    /// Faktoren ohne Daten – für den Hinweis, was noch fehlt.
    var missing: [RecoveryFactor.Kind] {
        RecoveryFactor.Kind.allCases.filter { kind in !factors.contains { $0.kind == kind } }
    }

    var headline: String {
        if let worst = factors.filter({ $0.rating == .attention }).min(by: { $0.score < $1.score }) {
            return worst.hint
        }
        let slight = factors.filter { $0.rating == .normal }.map(\.title)
        return slight.isEmpty ? String(localized: "Alle Faktoren im gewohnten Bereich") : String(localized: "Leicht abweichend: \(slight.joined(separator: ", "))")
    }

    /// Index 0 = heute. Heute gegen das Mittel der bis zu 3 vorherigen verfügbaren Werte.
    static func trend(_ scores: [Int?]) -> Trend? {
        guard let today = scores.first ?? nil else { return nil }
        let previous = Array(scores.dropFirst().compactMap { $0 }.prefix(3))
        guard !previous.isEmpty else { return nil }
        let difference = Double(today) - Double(previous.reduce(0, +)) / Double(previous.count)
        return difference >= 5 ? .rising : difference <= -5 ? .falling : .stable
    }

    // MARK: Faktoren

    /// Hauptbelastung aus `FootballLoad` (Session-RPE → HF → Trainingsminuten, je Berechnung eine Messgröße).
    /// Spiel < 72 h senkt zusätzlich je nach `MatchStrain` (der 7-Tage-Quotient bildet die Zeit seit dem Spiel nicht ab).
    private static func load(_ sessions: [ActivitySession], now: Date, calendar: Calendar) -> RecoveryFactor? {
        let football = FootballLoad(sessions: sessions, now: now, calendar: calendar)
        let match = recentMatch(sessions, now: now)
        // Nur ein belastendes Spiel < 24 h macht den Faktor auffällig (Deckel) – ein lockeres Testspiel nicht.
        let fresh = match.map { $0.strain == .high && $0.hours < 24 } ?? false
        guard let analysis = football.primary else {
            // Ohne Belastungshistorie zählt nur ein frisches, belastendes Spiel: der Tag danach ist nie „gute Tagesform“.
            guard let match, fresh else { return nil }
            return RecoveryFactor(kind: .load, score: 75, rating: .attention,
                                  detail: String(localized: "\(match.label) vor \(Int(match.hours)) h · noch keine Belastungshistorie"), note: matchNote)
        }
        let percent = Double(analysis.percent ?? 0)
        // Gekoppelter Quotient: 130 % entsprechen ungekoppelt schon ~145 % – deshalb fällt die Kurve ab 110 % steil.
        let curve = piecewise(percent, [(110, 100), (130, 60), (160, 20)])
        var score = curve
        var detail = analysis.percent == nil
            ? String(localized: "keine Belastung in 4 Wochen")
            : String(localized: "letzte 7 Tage: \(Int(percent)) % deines Wochenschnitts (\(analysis.metric.title))")
        if let match {
            score -= match.penalty
            detail += String(localized: " · \(match.label) vor \(Int(match.hours)) h") + (match.strain == .high ? "" : " (\(match.strain.title))")
        }
        switch analysis.metric {
        case .minutes: detail += String(localized: " · alle Workouts aus Apple Health")
        case .heartRate: detail += String(localized: " · nur PlayerPulse-Einheiten")
        case .sessionRPE: break // alle Fußballeinheiten: PlayerPulse, Spiele ohne Uhr, andere Apps
        }
        score = min(max(score, 0), 100)
        // Tag nach einem belastenden Spiel: nie „gute“ Tagesform – auffällig, damit der Deckel greift.
        // Ist die Belastung selbst schon hoch (Kurve < 60), bleibt der Standardhinweis „Hohe Belastung erkannt“.
        if fresh {
            return RecoveryFactor(kind: .load, score: score, rating: .attention, detail: detail, note: curve >= 60 ? matchNote : nil)
        }
        return RecoveryFactor(kind: .load, score: score, rating: rating(score, good: 80, normal: 60), detail: detail)
    }

    private static let matchNote = String(localized: "Spiel vor weniger als 24 h – Erholungsphase")

    /// Das Spiel/Testspiel der letzten 72 h mit dem größten Abzug. Aufgezeichnete Spiele ab Ende, Spiele ohne Uhr ab
    /// Anstoß + 105 min (höchstens jetzt). Nur Bank (0 min) zählt nie.
    private static func recentMatch(_ sessions: [ActivitySession], now: Date)
        -> (hours: Double, strain: MatchStrain, penalty: Double, label: String)? {
        sessions.filter { $0.kind.isMatch && $0.football?.minutesPlayed != 0 }.compactMap { match in
            let end: Date? = match.source == .manual
                // Gerade erst angepfiffen/eingetragen: Spielende liegt rechnerisch in der Zukunft → ab jetzt zählen.
                ? (match.start <= now ? min(match.start.addingTimeInterval(manualMatchDuration), now) : nil)
                : match.end
            guard let end else { return nil }
            let hours = now.timeIntervalSince(end) / 3600
            guard hours >= 0, hours < 72 else { return nil }
            let strain = MatchStrain(session: match)
            return (hours, strain, strain.penalty(hours: hours), match.kind == .friendly ? String(localized: "Testspiel") : String(localized: "Spiel"))
        }
        .max { ($0.penalty, -$0.hours) < ($1.penalty, -$1.hours) }
    }

    private static func sleep(_ nights: [DayValue], _ days: DayCounter) -> RecoveryFactor? {
        guard let (last, age) = days.latest(nights, within: 0...1) else { return nil }
        let baseline = days.values(nights, in: (age + 1)...(age + 28))
        let average = baseline.count >= 5 ? mean(baseline) : nil
        let target = min(max(average ?? 8, 7), 9)
        // Untergrenze 30 wie Ruhepuls/HRV: eine unvollständig aufgezeichnete Nacht (Akku leer) sähe sonst wie Schlafmangel aus.
        let score = max(30, min(1, last / target) * 100)
        let detail = String(localized: "\(decimal(last)) h") + (average.map { String(localized: " · \(relative(last, to: $0)) (Ø \(decimal($0)) h)") } ?? "")
            + (age == 1 ? String(localized: " · Nacht auf gestern") : "")
        // Ohne eigenen Schnitt (< 5 Nächte) gilt der 8-h-Richtwert – dann nicht „unter deinem Durchschnitt“ behaupten.
        return RecoveryFactor(kind: .sleep, score: score, rating: rating(score, good: 95, normal: 80), detail: detail,
                              note: average == nil ? String(localized: "Kurze Nacht") : nil, value: last, usual: average, basisDays: baseline.count, age: age)
    }

    /// Vergleichswert: eigener Schnitt aus Health (≥ 7 Tage); nur ohne ihn der Ruhepuls-Basiswert aus dem Profil.
    private static func restingHR(_ values: [DayValue], profileBaseline: Int?, _ days: DayCounter) -> RecoveryFactor? {
        guard let (last, age) = days.latest(values, within: 0...1) else { return nil }
        let baseline = days.values(values, in: (age + 1)...(age + 28))
        let fromProfile = baseline.count < 7
        guard let average = fromProfile ? profileBaseline.map(Double.init) : mean(baseline) else { return nil }
        let delta = last - average
        let score = piecewise(delta, [(2, 100), (10, 30)])
        // Profilwert (manuell, anders gemessen als der Watch-Ruhepuls): erst deutlich darüber „auffällig“ – kleine
        // Methodenunterschiede sollen neue Nutzer nicht deckeln, ein großer Anstieg bleibt ein Signal.
        let attentionAbove = fromProfile ? Self.profileRestingHRTolerance : 5
        let rating: RecoveryFactor.Rating = delta <= 2 ? .good : delta <= attentionAbove ? .normal : .attention
        // Aus den angezeigten (gerundeten) Werten, sonst stünde bei 55 gegen Ø 53 „3 über“.
        let beats = Int(last.rounded()) - Int(average.rounded())
        let comparison = beats == 0 ? String(localized: "im Normalbereich") : String(localized: "\(abs(beats)) \(beats > 0 ? String(localized: "über") : "unter") deinem Normalwert")
        return RecoveryFactor(kind: .restingHR, score: score, rating: rating,
                              detail: String(localized: "\(Int(last.rounded())) bpm · \(comparison) (\(fromProfile ? String(localized: "Profil") : "Ø") \(Int(average.rounded())))"),
                              value: last, usual: fromProfile ? nil : average, basisDays: baseline.count, age: age)
    }

    private static func hrv(_ values: [DayValue], _ days: DayCounter) -> RecoveryFactor? {
        let recent = days.values(values, in: 0...2)
        let baseline = days.values(values, in: 3...30)
        // SDNN-Einzelmessungen streuen stark (Tageszeit, Aktivität) – deshalb mind. 2 aktuelle Werte und tolerante Stufen.
        guard recent.count >= 2, baseline.count >= 7 else { return nil }
        let current = mean(recent)
        let average = mean(baseline)
        let ratio = current / average
        // Über 1 − ratio: 0,90 → 100, 0,65 → 30.
        let score = piecewise(1 - ratio, [(0.10, 100), (0.35, 30)])
        let rating: RecoveryFactor.Rating = ratio >= 0.90 ? .good : ratio >= 0.80 ? .normal : .attention
        return RecoveryFactor(kind: .hrv, score: score, rating: rating,
                              detail: String(localized: "\(Int(current.rounded())) ms · \(relative(current, to: average)) (Ø \(Int(average.rounded())))"),
                              value: current, usual: average, basisDays: baseline.count)
    }

    /// Tägliche Wellness: heute, sonst gestern. Jede Frage gegen IHREN eigenen Schnitt (≥ 5 Werte) – Tagesmittel verschiedener
    /// Fragen-Kombinationen wären nicht vergleichbar. Ohne Schnitt absolut auf der 1–5-Skala. Ein einzelner Wert macht den
    /// Faktor auffällig, wenn er 1 ist oder 2 und für dich ungewöhnlich (Schnitt der Frage ≥ 3 oder noch keiner).
    private static func wellness(_ entries: [WellnessEntry], _ days: DayCounter, calendar: Calendar) -> RecoveryFactor? {
        let aged = entries.compactMap { entry in
            entry.average.flatMap { _ in entry.date(calendar: calendar).flatMap(days.age).map { (age: $0, entry: entry) } }
        }
        guard let latest = aged.filter({ (0...1).contains($0.age) }).min(by: { $0.age < $1.age }), let average = latest.entry.average else { return nil }
        let history = aged.filter { ((latest.age + 1)...(latest.age + 28)).contains($0.age) }.map(\.entry)
        let today = WellnessItem.allCases.compactMap { item in latest.entry.value(item).map { (item: item, value: $0) } }
        let itemBaselines = Dictionary(uniqueKeysWithValues: today.compactMap { given -> (WellnessItem, Double)? in
            let values = history.compactMap { $0.value(given.item) }.map(Double.init)
            return values.count >= 5 ? (given.item, mean(values)) : nil
        })
        let compared = today.filter { itemBaselines[$0.item] != nil }
        let score: Double
        var detail: String
        if compared.isEmpty {
            score = piecewise(-average, [(-4, 100), (-2, 40)])
            detail = "Ø \(decimal(average))"
        } else {
            let difference = mean(compared.map { Double($0.value) - itemBaselines[$0.item]! })
            score = piecewise(-difference, [(0.25, 100), (1.5, 30)])
            // Gleiches mit Gleichem: beide Mittel nur über die Fragen, die einen eigenen Schnitt haben.
            detail = String(localized: "Ø \(decimal(mean(compared.map { Double($0.value) }))) · sonst \(decimal(mean(compared.map { itemBaselines[$0.item]! })))")
        }
        if latest.age == 1 { detail += " (gestern)" }
        let unusual = today.filter { $0.value == 1 || ($0.value == 2 && (itemBaselines[$0.item].map { $0 >= 3 } ?? true)) }
        if let lowest = unusual.min(by: { $0.value < $1.value }) {
            return RecoveryFactor(kind: .wellness, score: score, rating: .attention, detail: detail, note: lowest.item.lowHint)
        }
        let rating = rating(score, good: 85, normal: 65)
        let note = rating == .attention ? (compared.isEmpty ? String(localized: "Wohlbefinden niedrig") : String(localized: "Wohlbefinden unter deinem Durchschnitt")) : nil
        return RecoveryFactor(kind: .wellness, score: score, rating: rating, detail: detail, note: note)
    }

    private static func feel(_ sessions: [ActivitySession], _ days: DayCounter) -> RecoveryFactor? {
        // Nur Mannschaftstrainings untereinander vergleichen: Spiele haben immer höhere RPE und stecken schon in der Belastung.
        let rated = sessions.filter { $0.kind == .teamTraining }.compactMap { session in
            session.rating.flatMap { rating in days.age(session.start).map { (age: $0, rpe: Double(rating.rpe)) } }
        }
        let recent = rated.filter { (0...6).contains($0.age) }.map(\.rpe)
        let baseline = rated.filter { (7...34).contains($0.age) }.map(\.rpe)
        guard recent.count >= 2, baseline.count >= 4 else { return nil }
        let difference = mean(recent) - mean(baseline)
        let score = piecewise(difference, [(0.5, 100), (3, 40)])
        let rating: RecoveryFactor.Rating = difference <= 0.5 ? .good : difference <= 1.5 ? .normal : .attention
        return RecoveryFactor(kind: .feel, score: score, rating: rating, detail: String(localized: "Ø RPE \(decimal(mean(recent))) · sonst \(decimal(mean(baseline)))"))
    }

    // MARK: Hilfen

    /// Stückweise linear über aufsteigende Stützstellen (x, y): links vom ersten y₀, rechts vom letzten yₙ.
    private static func piecewise(_ x: Double, _ points: [(x: Double, y: Double)]) -> Double {
        guard let first = points.first, let last = points.last else { return 0 }
        if x <= first.x { return first.y }
        for (a, b) in zip(points, points.dropFirst()) where x <= b.x {
            return a.y + (x - a.x) / (b.x - a.x) * (b.y - a.y)
        }
        return last.y
    }

    /// „15 % unter deinem üblichen Wert“ – bis ±5 % gilt als üblich.
    static let usualTolerancePercent = 5

    private static func relative(_ value: Double, to usual: Double) -> String {
        let percent = Int(((value / usual - 1) * 100).rounded())
        return abs(percent) <= usualTolerancePercent ? String(localized: "im üblichen Bereich") : String(localized: "\(abs(percent)) % \(percent < 0 ? String(localized: "unter") : String(localized: "über")) deinem üblichen Wert")
    }

    private static func rating(_ score: Double, good: Double, normal: Double) -> RecoveryFactor.Rating {
        score >= good ? .good : score >= normal ? .normal : .attention
    }

    private static func mean(_ values: [Double]) -> Double {
        values.reduce(0, +) / Double(values.count)
    }

    private static func decimal(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(1)))
    }
}

/// Tagesabstand wie in LoadAnalysis (12-Uhr-Normalisierung, DST-sicher). 0 = heute.
nonisolated struct DayCounter {
    let today: Date
    let calendar: Calendar

    init(now: Date, calendar: Calendar) {
        self.calendar = calendar
        today = calendar.date(bySettingHour: 12, minute: 0, second: 0, of: now)!
    }

    func age(_ date: Date) -> Int? {
        let noon = calendar.date(bySettingHour: 12, minute: 0, second: 0, of: date)!
        return calendar.dateComponents([.day], from: noon, to: today).day.flatMap { $0 >= 0 ? $0 : nil }
    }

    /// Nicht-endliche Werte (NaN, ∞) werden hier zentral verworfen – egal, woher RecoveryData stammt.
    func values(_ days: [DayValue], in range: ClosedRange<Int>) -> [Double] {
        days.filter { $0.value.isFinite && (age($0.date).map(range.contains) ?? false) }.map(\.value)
    }

    /// Jüngster Wert mit Alter in `range` samt Alter.
    func latest(_ days: [DayValue], within range: ClosedRange<Int>) -> (Double, Int)? {
        days.filter { $0.value.isFinite }.compactMap { day in age(day.date).flatMap { range.contains($0) ? (day.value, $0) : nil } }
            .min { $0.1 < $1.1 }
    }
}
