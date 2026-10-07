import Foundation

// Phase 10 (E44): Insights – aus vorhandenen Bewertungen verständliche Hinweise mit vorsichtigem Vorschlag. Keine neuen
// Sensoren, keine neuen Schwellen: Jeder Insight entsteht nur dort, wo eine bestehende, dokumentierte PlayerPulse-Bewertung
// schon „auffällig“ sagt (Tagesform, Belastung, Sprintbasis, Performance Index, Testreihen) – und nur gegen die eigene
// Historie. Fehlt die persönliche Basis, gibt es keinen Insight, sondern „noch nicht genug persönliche Daten“.

/// Ein Hinweis – Messwert, Einordnung und Vorschlag bewusst getrennt.
nonisolated struct Insight: Equatable, Identifiable, Sendable {
    enum Kind: String, CaseIterable, Sendable {
        case loadWithWeakRecovery, sleepLow, restingHRHigh, hrvLow
        case loadStreak, loadHigh, loadLow
        case speedRecord, speedAbove, speedBelow
        case enduranceTrend, testResult, performanceChange
    }

    enum Domain: String, Sendable {
        case recovery, load, speed, endurance, performance

        var title: String {
            switch self {
            case .recovery: String(localized: "Erholung")
            case .load: String(localized: "Belastung")
            case .speed: String(localized: "Schnelligkeit")
            case .endurance: String(localized: "Ausdauer")
            case .performance: String(localized: "Leistung")
            }
        }
    }

    /// Wie belastbar die Datenbasis ist – nie als Prozentzahl.
    enum Quality: Sendable {
        case solid, limited

        var title: String {
            switch self {
            case .solid: "solide Datenbasis"
            case .limited: String(localized: "Daten unsicher")
            }
        }
    }

    /// Wohin „Mehr dazu“ führt.
    enum Destination: Sendable {
        case readiness, load, sprints, performance, tests
    }

    let kind: Kind
    let domain: Domain
    /// Kurz und konkret: „Schlaf deutlich unter deinem Üblichen“.
    let title: String
    /// Messwert: was gemessen wurde.
    let observation: String
    /// Vergleich mit der eigenen Historie.
    let comparison: String
    /// Größe der Abweichung in Worten und Zahlen.
    let deviation: String
    /// Beschriftete Kurzform für Karte und kombinierten Hinweis, z. B. „Schlaf −1 h 50 min“.
    let short: String
    /// Einordnung: was das bedeuten kann.
    let meaning: String
    /// Vorsichtiger Vorschlag – Unterstützung, keine Anweisung; nil, wenn sich nichts Sinnvolles ableiten lässt.
    let suggestion: String?
    let dataUsed: [String]
    let limitations: [String]
    let references: [ScoreExplanation.Reference]
    let quality: Quality
    /// Abweichung relativ zur jeweiligen Grenze (1 = genau an der Grenze), gedeckelt.
    let strength: Double
    /// Zeitpunkt der Messung, auf die sich der Insight stützt.
    let date: Date
    let destination: Destination

    var id: Kind { kind }
}

/// Alles, was die Engine braucht – reine Werte, testbar ohne Health.
nonisolated struct InsightInputs {
    /// GPS-Höchstgeschwindigkeit einer Fußball-Einheit.
    struct SpeedPoint: Equatable, Sendable {
        let sessionID: UUID
        let date: Date
        /// m/s
        let speed: Double
        /// m, Median der Positionsgenauigkeit; nil = unbekannt.
        let accuracy: Double?
    }

    var sessions: [ActivitySession] = []
    var recovery = RecoveryData()
    var wellness: [WellnessEntry] = []
    var profile: PlayerProfile?
    var speeds: [SpeedPoint] = []
    var performance: PerformanceReport?
    var performanceInputs = PerformanceInputs()
    var tests: [PerformanceTest] = []
    var now = Date.now
}

/// Ergebnis: priorisierte Insights (höchstens 1 + 2) und wofür die persönliche Basis noch fehlt.
nonisolated struct InsightReport: Equatable, Sendable {
    /// Alle gefundenen, nach Priorität sortiert.
    let all: [Insight]
    /// „Noch nicht genug persönliche Daten“ – je Bereich ein Satz.
    let notEnoughData: [String]
    /// Weder Erholung noch Belastung haben schon eine persönliche Basis (neue Nutzer) – dann nicht „nichts Auffälliges“.
    let buildingUp: Bool

    var main: Insight? { all.first }
    /// Höchstens zwei weitere.
    var secondary: [Insight] { Array(all.dropFirst().prefix(InsightEngine.maxSecondary)) }
    var shown: [Insight] { Array(all.prefix(1 + InsightEngine.maxSecondary)) }
}

nonisolated enum InsightEngine {
    static let maxSecondary = 2
    /// Schlaf: Insight nur, wenn die Tagesform Schlaf „kurz“ nennt (Ziel = eigener Schnitt, auf 7–9 h begrenzt) UND die
    /// Nacht unter 80 % des EIGENEN Schnitts liegt – so ist es immer eine Abweichung vom persönlichen Verlauf.
    static let sleepShare = 0.8
    /// Unter 60 % des eigenen Schnitts ist eine abgelegte Uhr oder ein leerer Akku wahrscheinlicher → „Daten unsicher“.
    static let sleepImplausibleShare = 0.6
    /// Persönliche Bestgeschwindigkeit: nur mit mind. so vielen früheren Einheiten guter GPS-Qualität (wie `SprintStore.minimumSessions`)
    /// und mehr als ±5 % über dem bisherigen Bestwert (Toleranz der Spitzengeschwindigkeit) – sonst Messrauschen.
    static let minimumSpeedHistory = SprintStore.minimumSessions
    /// Neuer Bestwert, Testergebnis: nur so lange aktuell.
    static let recentDays = 7
    static let recentTestDays = 14
    /// Serie (PlayerPulse-Beschreibung, keine Grenze aus der Literatur): so viele Kalendertage in Folge über dem eigenen
    /// Median eines Trainingstags der 4 Wochen davor.
    static let streakDays = 3
    /// Median eines Trainingstags erst ab so vielen Trainingstagen.
    static let minimumTrainingDays = 8
    /// VO₂max-Trend über so viele Tage.
    static let enduranceTrendDays = 90
    /// Performance-Änderung über so viele Wochen (wie der 30-Tage-Trend im Detail).
    static let performanceWeeks = 4

    static func report(_ inputs: InsightInputs, calendar: Calendar = Calendar(identifier: .iso8601)) -> InsightReport {
        var found: [Insight] = []
        var missing: [String] = []
        let readiness = Readiness(sessions: inputs.sessions, health: inputs.recovery, wellness: inputs.wellness,
                                  profile: inputs.profile, now: inputs.now, calendar: calendar)
        let load = FootballLoad(sessions: inputs.sessions, now: inputs.now, calendar: calendar)

        let missingBefore = missing.count
        let recoveryInsights = recovery(readiness, data: inputs.recovery, now: inputs.now, calendar: calendar, missing: &missing)
        let recoveryMissing = missing.count - missingBefore == 3
        let loadInsights = self.load(load, now: inputs.now, missing: &missing)
        let loadMissing = load.primary?.percent == nil
        // Hohe Belastung + schwächere Erholung zusammen → EIN Hinweis statt drei.
        if let combined = combined(load: load, recovery: recoveryInsights, now: inputs.now) {
            found.append(combined)
            found += loadInsights.filter { $0.kind == .loadLow }
        } else {
            found += recoveryInsights + loadInsights
        }
        found += speed(inputs.speeds, performance: inputs.performance, now: inputs.now, calendar: calendar, missing: &missing)
        found += endurance(inputs, calendar: calendar, missing: &missing)
        found += performance(inputs.performance, missing: &missing)
        return InsightReport(all: prioritized(found, now: inputs.now, calendar: calendar), notEnoughData: missing,
                             buildingUp: recoveryMissing && loadMissing)
    }

    // MARK: Priorität

    /// 1. Datenqualität, 2. Stärke der Abweichung, 3. Aktualität, 4. praktische Relevanz – als Produkt (PlayerPulse-Setzung zur
    /// Sortierung, keine Bewertung). Gleichstand: feste Reihenfolge der Arten (stabil).
    static func priority(_ insight: Insight, now: Date, calendar: Calendar = Calendar(identifier: .iso8601)) -> Double {
        let quality = insight.quality == .solid ? 1.0 : 0.6
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: insight.date), to: calendar.startOfDay(for: now)).day ?? 0
        let recency = days <= 0 ? 1.0 : days == 1 ? 0.85 : days <= 7 ? 0.6 : 0.4
        let relevance: Double = switch insight.domain {
        case .recovery, .load: 1.0
        case .performance: 0.8
        case .speed: 0.7
        case .endurance: 0.6
        }
        return quality * min(max(insight.strength, 0), 3) * recency * relevance
    }

    static func prioritized(_ insights: [Insight], now: Date, calendar: Calendar = Calendar(identifier: .iso8601)) -> [Insight] {
        let order = Insight.Kind.allCases
        return insights.sorted {
            let a = priority($0, now: now, calendar: calendar), b = priority($1, now: now, calendar: calendar)
            return a != b ? a > b : order.firstIndex(of: $0.kind)! < order.firstIndex(of: $1.kind)!
        }
    }

    // MARK: Erholung

    private static func recovery(_ readiness: Readiness, data: RecoveryData, now: Date, calendar: Calendar, missing: inout [String]) -> [Insight] {
        func factor(_ kind: RecoveryFactor.Kind) -> RecoveryFactor? { readiness.factors.first { $0.kind == kind } }
        func day(_ age: Int) -> Date { calendar.date(byAdding: .day, value: -age, to: now) ?? now }
        var result: [Insight] = []
        // Widersprüchliche Daten: Sind die anderen Erholungswerte unauffällig, zählt ein einzelner Ausreißer schwächer
        // (Stärke × 0,7) – die Datenqualität des Werts selbst bleibt davon unberührt.
        func isolated(_ kind: RecoveryFactor.Kind) -> Bool {
            let rest = readiness.factors.filter { [.sleep, .restingHR, .hrv].contains($0.kind) && $0.kind != kind }
            return !rest.isEmpty && rest.allSatisfy { $0.rating == .good }
        }
        func weight(_ kind: RecoveryFactor.Kind) -> Double { isolated(kind) ? 0.7 : 1 }

        if let sleep = factor(.sleep) {
            if let value = sleep.value, let usual = sleep.usual, usual > 0 {
                if sleep.rating == .attention, value < usual * sleepShare {
                    let share = value / usual
                    let implausible = share < sleepImplausibleShare
                    result.append(Insight(
                        kind: .sleepLow, domain: .recovery,
                        title: String(localized: "Schlaf deutlich unter deinem Üblichen"),
                        observation: String(localized: "\(sleep.age == 1 ? String(localized: "Vorletzte Nacht") : String(localized: "Letzte Nacht")): \(duration(value)) Schlaf."),
                        comparison: String(localized: "Dein Schnitt aus \(sleep.basisDays) gemessenen Nächten (letzte 4 Wochen): \(duration(usual))."),
                        deviation: String(localized: "\(duration(usual - value)) weniger als dein Schnitt"),
                        short: String(localized: "Schlaf −\(duration(usual - value))"),
                        meaning: String(localized: "Eine einzelne kurze Nacht wirkt sich oft wenig aus, mehrere eher. Wie stark, ist individuell."),
                        suggestion: String(localized: "Wenn möglich, plane heute mehr Zeit zum Schlafen ein."),
                        dataUsed: [String(localized: "Schlafdauer aus Apple Health (Apple Watch)"), String(localized: "Dein eigener Schnitt der letzten bis zu 28 Nächte")],
                        limitations: (implausible ? [String(localized: "Sehr kurzer Wert: Falls die Uhr nicht die ganze Nacht getragen wurde oder der Akku leer war, stimmt die Messung nicht.")] : [])
                            + [String(localized: "Die Watch schätzt den Schlaf aus Bewegung und Herzfrequenz – keine Schlaflabor-Messung."),
                               String(localized: "Die 80-%-Grenze ist eine PlayerPulse-Setzung, kein Wert aus der Literatur.")],
                        references: [Self.fullagar, Self.walsh],
                        quality: implausible ? .limited : .solid,
                        strength: min((1 - share) / (1 - sleepShare), 2) * weight(.sleep),
                        date: day(sleep.age), destination: .readiness))
                }
            } else {
                missing.append(String(localized: "Schlaf: weniger als 5 Nächte für deinen persönlichen Schnitt."))
            }
        } else {
            missing.append(String(localized: "Schlaf: keine Messung der letzten Nacht."))
        }

        if let restingHR = factor(.restingHR) {
            if let value = restingHR.value, let usual = restingHR.usual {
                // Aus den angezeigten, gerundeten Werten – sonst stünde „6 bpm“ neben „60 vs. 55“.
                let beats = Int(value.rounded()) - Int(usual.rounded())
                if restingHR.rating == .attention, beats > 0 {
                    result.append(Insight(
                        kind: .restingHRHigh, domain: .recovery,
                        title: String(localized: "Ruhepuls höher als üblich"),
                        observation: String(localized: "Ruhepuls \(restingHR.age == 1 ? "gestern" : "heute"): \(Int(value.rounded())) bpm."),
                        comparison: String(localized: "Dein Schnitt aus \(restingHR.basisDays) gemessenen Tagen (letzte 4 Wochen): \(Int(usual.rounded())) bpm."),
                        deviation: String(localized: "\(beats) bpm über deinem Schnitt"),
                        short: String(localized: "Ruhepuls +\(beats) bpm"),
                        meaning: String(localized: "Ein höherer Ruhepuls kann viele Gründe haben – kurze Nacht, Alkohol, Hitze, wenig getrunken, ein Spiel oder eine intensive Einheit am Vortag. Ein einzelner Tag sagt wenig."),
                        suggestion: String(localized: "Beobachte, ob der Wert in den nächsten Tagen zurückgeht, und achte heute auf dein Körpergefühl."),
                        dataUsed: [String(localized: "Ruhepuls aus Apple Health (Apple Watch)"), String(localized: "Dein eigener Schnitt der letzten bis zu 28 Tage")],
                        limitations: [String(localized: "Die Watch misst den Ruhepuls nebenbei, nicht standardisiert am Morgen; er schwankt von Tag zu Tag um etwa 10 %."),
                                      String(localized: "Die 5-bpm-Grenze ist eine PlayerPulse-Setzung."),
                                      String(localized: "Keine Gesundheitsaussage: Fühlst du dich krank, ist das eine Frage für ärztlichen Rat, nicht für PlayerPulse.")],
                        references: [Self.buchheit2014, Self.pietila],
                        quality: .solid, strength: Double(beats) / 5 * weight(.restingHR),
                        date: day(restingHR.age), destination: .readiness))
                }
            } else {
                missing.append(String(localized: "Ruhepuls: weniger als 7 Tage für deinen persönlichen Schnitt."))
            }
        } else if DayCounter(now: now, calendar: calendar).latest(data.restingHR, within: 0...1) != nil {
            // Wert da, aber ohne eigenen Schnitt (und ohne Profilwert) liefert die Tagesform keinen Faktor.
            missing.append(String(localized: "Ruhepuls: weniger als 7 Tage für deinen persönlichen Schnitt."))
        } else {
            missing.append(String(localized: "Ruhepuls: kein aktueller Wert."))
        }

        if let hrv = factor(.hrv), let value = hrv.value, let usual = hrv.usual, usual > 0 {
            let below = Int(((1 - value / usual) * 20).rounded()) * 5 // auf 5 % gerundet – genauer ist die Uhr-HRV nicht
            if hrv.rating == .attention {
                result.append(Insight(
                    kind: .hrvLow, domain: .recovery,
                    title: String(localized: "HRV niedriger als üblich"),
                    observation: String(localized: "HRV der letzten 3 Tage im Mittel: \(Int(value.rounded())) ms."),
                    comparison: String(localized: "Dein Schnitt aus \(hrv.basisDays) gemessenen Tagen davor: \(Int(usual.rounded())) ms."),
                    deviation: String(localized: "HRV etwa \(below) % unter deinem Schnitt"),
                    short: String(localized: "HRV −\(below) %"),
                    meaning: String(localized: "Eine niedrigere HRV kann mit Belastung, Alkohol, Stress oder wenig Schlaf zusammenhängen – oft auch nur mit der Messsituation. Sie ist kein eindeutiges Müdigkeitssignal."),
                    suggestion: String(localized: "Vergleiche mit deinem Körpergefühl – allein ist die Uhr-HRV kein Grund, das Training zu ändern."),
                    dataUsed: [String(localized: "HRV (SDNN) aus Apple Health – Mittel der letzten 3 Tage"), String(localized: "Dein eigener Schnitt der Tage 3–30 davor")],
                    limitations: [String(localized: "Die Watch misst SDNN punktuell zu wechselnden Zeiten – deutlich unruhiger als eine standardisierte Morgenmessung."),
                                  String(localized: "Studien nutzen meist die morgendliche RMSSD im Wochenmittel (oft Ausdauer-Elite); hier nur angelehnt übertragbar."),
                                  String(localized: "Im Fußball zeigen Befindensfragen Belastung oft empfindlicher als Herzwerte.")],
                    references: [Self.plews, Self.buchheit2014, Self.saw, Self.kim, Self.pietila],
                    quality: .limited, // SDNN-Spotmessung zu wechselnden Zeiten: nie „solide“
                    strength: (1 - value / usual) / 0.2 * weight(.hrv), date: now, destination: .readiness))
            }
        } else {
            missing.append(String(localized: "HRV: zu wenige Messungen (mind. 2 der letzten 3 Tage und 7 davor)."))
        }
        return result
    }

    // MARK: Belastung

    private static func load(_ load: FootballLoad, now: Date, missing: inout [String]) -> [Insight] {
        guard let analysis = load.primary, let percentValue = analysis.percent else {
            missing.append(load.primary == nil
                ? String(localized: "Belastung: noch keine 2 Wochen Verlauf für deinen persönlichen Wochenschnitt.")
                : String(localized: "Belastung: keine Einheiten in deinem Vergleichszeitraum – kein Vergleich möglich."))
            return []
        }
        var result: [Insight] = []
        let quality: Insight.Quality = analysis.isProvisional ? .limited : .solid
        let used = [String(localized: "\(analysis.metric.title) deiner Einheiten der letzten 4 Wochen"), load.basis].compactMap { $0 }
        let limitations = [String(localized: "Die Belastung beschreibt die Veränderung deines Trainings – keine Verletzungsprognose."),
                           String(localized: "Nur aufgezeichnete bzw. eingetragene Einheiten zählen."),
                           String(localized: "Die Grenzen (80 % / 130 % des Wochenschnitts) sind PlayerPulse-Setzungen.")]
        // Foster belegt nur die Session-RPE; HF-Belastung (TRIMP) und Minuten sind eigene Messgrößen ohne diese Quelle.
        let metricReferences = analysis.metric == .sessionRPE ? [Self.foster] : []

        // Serie: mehrere Kalendertage in Folge über dem eigenen Median eines Trainingstags (bis heute oder gestern).
        let days = analysis.dailyLoads
        let trainingDays = days.dropLast(streakDays).filter { $0 > 0 }.sorted()
        if trainingDays.count >= minimumTrainingDays {
            let median = trainingDays[trainingDays.count / 2]
            let run = Array(days.reversed().drop(while: { $0 == 0 }).prefix { $0 > median })
            let endsRecently = days.suffix(2).contains { $0 > median }
            if run.count >= streakDays, endsRecently, median > 0 {
                let ratio = run.reduce(0, +) / Double(run.count) / median
                result.append(Insight(
                    kind: .loadStreak, domain: .load,
                    title: String(localized: "\(run.count) Tage in Folge über deinem üblichen Trainingstag"),
                    observation: String(localized: "An den letzten \(run.count) Tagen lag deine \(analysis.metric.title) jeweils über deinem üblichen Trainingstag."),
                    comparison: String(localized: "Dein üblicher Trainingstag (Median der 4 Wochen davor): \(Format.load(median))."),
                    deviation: String(localized: "\(run.count) Tage in Folge, im Mittel \(Int((ratio * 100).rounded())) % deines üblichen Trainingstags"),
                    short: String(localized: "\(run.count) Tage in Folge viel Belastung"),
                    meaning: String(localized: "Mehrere belastende Tage hintereinander kommen im Fußball vor (z. B. Spielwoche) – Erholung bekommt dann mehr Gewicht."),
                    suggestion: String(localized: "Achte heute besonders auf Schlaf und Körpergefühl."),
                    dataUsed: used, limitations: limitations + [String(localized: "Die Serie ist eine PlayerPulse-Beschreibung, kein Grenzwert aus der Literatur.")],
                    references: metricReferences,
                    quality: quality, strength: Double(run.count) / Double(streakDays) * min(ratio / 1.3, 1.5), date: now, destination: .load))
            }
        }

        switch analysis.status {
        case .high:
            result.append(Insight(
                kind: .loadHigh, domain: .load,
                title: String(localized: "Belastung deutlich über deinem Wochenschnitt"),
                observation: String(localized: "Letzte 7 Tage: \(Format.load(analysis.acute)) (\(analysis.metric.title))."),
                comparison: analysis.previous == 0 ? String(localized: "Die 7 Tage davor ohne Belastung – nach einer Pause wirkt schon eine normale Woche wie ein Sprung.")
                                                   : String(localized: "Dein Wochenschnitt der 3 Wochen davor: \(Format.load(analysis.chronic))."),
                deviation: String(localized: "\(percentValue) % deines Wochenschnitts"),
                short: String(localized: "Belastung \(percentValue) %"),
                meaning: String(localized: "Du hattest deutlich mehr Belastung als üblich. Geplant (Vorbereitung, Turnier) ist das oft gewollt – ungeplant lohnt ein Blick auf die Erholung."),
                suggestion: String(localized: "Achte in den nächsten Tagen auf Schlaf, Erholung und darauf, wie sich die Einheiten anfühlen."),
                dataUsed: used, limitations: limitations, references: metricReferences + [Self.impellizzeri2020],
                quality: quality, strength: Double(percentValue) / Double(LoadAnalysis.highAbove), date: now, destination: .load))
        case .recovery:
            result.append(Insight(
                kind: .loadLow, domain: .load,
                title: String(localized: "Deutlich weniger Training als üblich"),
                observation: String(localized: "Letzte 7 Tage: \(Format.load(analysis.acute)) (\(analysis.metric.title))."),
                comparison: String(localized: "Dein Wochenschnitt der 3 Wochen davor: \(Format.load(analysis.chronic))."),
                deviation: String(localized: "\(percentValue) % deines Wochenschnitts"),
                short: String(localized: "Belastung \(percentValue) %"),
                meaning: String(localized: "Weniger Training kann geplant sein (Erholungswoche, Pause) – oder Einheiten wurden nicht aufgezeichnet."),
                suggestion: String(localized: "Fehlen Einheiten? Trag sie nach. Nach einer Pause wirkt die erste normale Woche rechnerisch wie ein Sprung."),
                dataUsed: used, limitations: limitations, references: metricReferences,
                quality: quality,
                // Ein Hinweis, keine Warnung: feste Stärke 0,5 – sonst stünde jede Pause wochenlang ganz oben.
                strength: 0.5,
                date: now, destination: .load))
        case .normal, nil:
            break
        }
        // Serie und „deutlich über Wochenschnitt“ beschreiben dieselbe Woche → nur der konkretere Serien-Hinweis.
        if result.contains(where: { $0.kind == .loadStreak }) { result.removeAll { $0.kind == .loadHigh } }
        return result
    }

    private static func combined(load: FootballLoad, recovery: [Insight], now: Date) -> Insight? {
        guard let analysis = load.primary, analysis.status == .high, let percentValue = analysis.percent, !recovery.isEmpty else { return nil }
        let loadReferences = (analysis.metric == .sessionRPE ? [Self.foster] : []) + [Self.impellizzeri2020]
        return Insight(
            kind: .loadWithWeakRecovery, domain: .recovery,
            title: String(localized: "Hohe Belastung bei schwächerer Erholung"),
            observation: String(localized: "Belastung der letzten 7 Tage: \(percentValue) % deines Wochenschnitts (\(analysis.metric.title)). ")
                + recovery.map(\.observation).joined(separator: " "),
            comparison: recovery.map(\.comparison).joined(separator: " "),
            deviation: ([String(localized: "Belastung \(percentValue) %")] + recovery.map(\.short)).joined(separator: " · "),
            short: ([String(localized: "Belastung \(percentValue) %")] + recovery.map(\.short)).joined(separator: " · "),
            meaning: String(localized: "Mehr Training als üblich trifft auf Erholungswerte unter deinem Normalbereich. Das passt oft zusammen – beides gemeinsam ist ein Grund, genauer hinzuschauen."),
            suggestion: String(localized: "Beobachte heute besonders deine Erholung; sprich intensive Teile wenn möglich mit deinem Trainer ab."),
            dataUsed: [String(localized: "\(analysis.metric.title) der letzten 4 Wochen")] + recovery.flatMap(\.dataUsed),
            limitations: [String(localized: "Keine Verletzungs- oder Krankheitsprognose.")] + recovery.flatMap(\.limitations),
            references: loadReferences + recovery.flatMap(\.references).reduce(into: [ScoreExplanation.Reference]()) { unique, ref in
                if !unique.contains(ref) && !loadReferences.contains(ref) { unique.append(ref) }
            },
            quality: recovery.contains { $0.quality == .solid } && !analysis.isProvisional ? .solid : .limited,
            strength: (recovery.map(\.strength).max() ?? 1) + Double(percentValue) / Double(LoadAnalysis.highAbove) - 1,
            date: recovery.map(\.date).max() ?? now, destination: .readiness)
    }

    // MARK: Schnelligkeit

    private static func speed(_ points: [InsightInputs.SpeedPoint], performance: PerformanceReport?, now: Date,
                              calendar: Calendar, missing: inout [String]) -> [Insight] {
        // Nur gute GPS-Qualität (wie im Performance Index): sonst kein Speed-Insight.
        let good = points.filter { ($0.accuracy ?? .infinity) <= RouteQuality.limitedAccuracy && $0.speed.isFinite && $0.date <= now }
            .sorted { $0.date < $1.date }
        var result: [Insight] = []
        guard good.count > minimumSpeedHistory else {
            missing.append(String(localized: "Schnelligkeit: weniger als \(minimumSpeedHistory + 1) Fußball-Einheiten mit guter GPS-Qualität."))
            return []
        }
        let gpsLimits = [String(localized: "1-Hz-GPS misst kurze Spitzen ungenau; einzelne Ausreißer sind möglich."),
                         String(localized: "Keine Sprintzeit – dafür gibt es den 30-m-Sprinttest.")]
        if let latest = good.last, let days = calendar.dateComponents([.day], from: latest.date, to: now).day, days <= recentDays {
            let earlier = good.dropLast()
            if let previousBest = earlier.map(\.speed).max() {
                let tolerance = PerformanceFactorKind.speed.tolerance(for: previousBest)
                if latest.speed > previousBest + tolerance {
                    result.append(Insight(
                        kind: .speedRecord, domain: .speed,
                        title: String(localized: "Neue persönliche Bestgeschwindigkeit"),
                        observation: String(localized: "\(latest.date.formatted(date: .abbreviated, time: .omitted)): \(Format.kmh(latest.speed)) km/h (GPS der Watch)."),
                        comparison: String(localized: "Bisheriger Bestwert aus \(earlier.count) Einheiten mit guter GPS-Qualität: \(Format.kmh(previousBest)) km/h."),
                        deviation: String(localized: "+\(Format.kmh(latest.speed - previousBest)) km/h – mehr als die übliche GPS-Schwankung (±5 %)"),
                        short: String(localized: "Bestwert \(Format.kmh(latest.speed)) km/h"),
                        meaning: String(localized: "So schnell warst du in keiner deiner bisherigen Einheiten mit gutem GPS."),
                        suggestion: String(localized: "Bestätigt sich der Wert in weiteren Einheiten, ist es ein echter Fortschritt."),
                        dataUsed: [String(localized: "GPS-Route der Apple Watch (etwa 1 Punkt pro Sekunde), nur Einheiten mit Genauigkeit bis 15 m")],
                        limitations: gpsLimits, references: [Self.jennings, Self.scott],
                        quality: .solid, strength: min((latest.speed - previousBest) / tolerance, 3), date: latest.date, destination: .sprints))
                }
            }
        }
        // Verlauf: aktueller Spitzenwert (zweithöchster aus 60 Tagen) gegen deinen 12-Monats-Median, ±5 % gelten als gleich.
        if let stats = performance?.stats[.speed], let current = stats.now, let usual = stats.baseline, usual > 0,
           !result.contains(where: { $0.kind == .speedRecord }) {
            let tolerance = PerformanceFactorKind.speed.tolerance(for: usual)
            let delta = current - usual
            if abs(delta) > tolerance {
                let above = delta > 0
                let share = (abs(delta) / usual * 1000).rounded() / 10
                // Unter 10 % eine Nachkommastelle – sonst stünde „+5 %“ neben „±5 % gelten als gleich“.
                let change = "\(above ? "+" : "−")\(share < 10 ? decimal(share) : "\(Int(share.rounded()))") %"
                result.append(Insight(
                    kind: above ? .speedAbove : .speedBelow, domain: .speed,
                    title: above ? String(localized: "Spitzentempo über deinem Verlauf") : String(localized: "Spitzentempo unter deinem Verlauf"),
                    observation: String(localized: "Aktuelle Spitzengeschwindigkeit (zweithöchste der letzten 60 Tage): \(Format.kmh(current)) km/h."),
                    comparison: String(localized: "Dein üblicher Wert der letzten 12 Monate (Median): \(Format.kmh(usual)) km/h."),
                    deviation: change,
                    short: "Spitzentempo \(change)",
                    meaning: above ? String(localized: "Deine Spitzenwerte liegen derzeit über deinem eigenen Verlauf.")
                                   : String(localized: "Deine Spitzenwerte liegen derzeit unter deinem eigenen Verlauf. Spitzen hängen stark davon ab, ob Einheiten Sprintsituationen bieten (Spiel vs. Kleinfeld)."),
                    suggestion: above ? nil : String(localized: "Erst mehrere Einheiten zeigen einen echten Trend – vergleiche ähnliche Einheiten."),
                    dataUsed: [String(localized: "GPS-Spitzengeschwindigkeit deiner Fußball-Einheiten mit Genauigkeit bis 15 m")],
                    limitations: gpsLimits + [String(localized: "Weniger Sprintsituationen bedeuten nicht weniger Schnelligkeit.")],
                    references: [Self.jennings, Self.scott],
                    quality: .limited, strength: abs(delta) / tolerance, date: good.last?.date ?? now, destination: .sprints))
            }
        }
        return result
    }

    // MARK: Ausdauer

    private static func endurance(_ inputs: InsightInputs, calendar: Calendar, missing: inout [String]) -> [Insight] {
        var result: [Insight] = []
        // Standardisierter Test (E40): letzter Test einer Reihe, aktuell, mit Veränderung über der Testschwelle.
        let series = TestSeries.make(inputs.tests)
        let recentTests = series.compactMap { series -> (TestSeries, TestSeries.Change)? in
            guard let latest = series.latest, let change = series.previous, change.assessment != .same,
                  let days = calendar.dateComponents([.day], from: latest.date, to: inputs.now).day,
                  (0...recentTestDays).contains(days) else { return nil }
            return (series, change)
        }
        if let (series, change) = recentTests.max(by: { ($0.0.latest?.date ?? .distantPast) < ($1.0.latest?.date ?? .distantPast) }),
           let latest = series.latest, let value = latest.result {
            let type = series.type
            let threshold = type.meaningfulChange(at: change.reference.result ?? value, method: series.method)
            let submaxHigher = type == .submaxRun && change.assessment == .worse
            result.append(Insight(
                kind: .testResult, domain: type == .sprint30 ? .speed : .endurance,
                title: "\(type.title): \(change.assessment.title(for: type))",
                observation: String(localized: "Test vom \(latest.date.formatted(date: .abbreviated, time: .omitted)): \(type.format(value))."),
                comparison: String(localized: "Vorheriger Test derselben Reihe (\(series.title)): \(change.reference.result.map(type.format) ?? "–")."),
                deviation: String(localized: "\(type.formatDelta(change.delta)) – über der Schwelle von \(type.format(threshold))"),
                short: "\(type.title) \(type.formatDelta(change.delta))",
                meaning: submaxHigher
                    ? String(localized: "Die Belastungs-HF lag höher als beim letzten Test. Das ist unklar: Müdigkeit, Hitze, Flüssigkeit oder Tagesform sind möglich – ein Leistungsverlust ist damit nicht belegt.")
                    : String(localized: "Größer als die übliche Messschwankung dieses Tests. Ob es deine Form oder Tagesbedingungen (Müdigkeit, Wetter, Untergrund) zeigt, klärt der nächste Test."),
                suggestion: submaxHigher ? String(localized: "Wiederhole den Test bei Gelegenheit unter ähnlichen Bedingungen (ausgeruht, ähnliche Tageszeit).") : nil,
                dataUsed: [String(localized: "Deine \(type.title)-Tests derselben Reihe (gleiches Protokoll, gleiche Methode)")],
                limitations: [type.comparabilityHint],
                references: type.explanation.references,
                quality: latest.quality.level == .standardized ? .solid : .limited,
                strength: abs(change.delta) / max(threshold, .ulpOfOne), date: latest.date, destination: .tests))
        }
        // VO₂max-Trend über 90 Tage, nur mit Werten zu beiden Zeitpunkten (Median aus mind. 3 Schätzungen), Toleranz ±3,0.
        let now = inputs.now
        let then = calendar.date(byAdding: .day, value: -enduranceTrendDays, to: now) ?? now
        if let current = PerformanceIntelligence.value(.aerobic, inputs: inputs.performanceInputs, at: now),
           let before = PerformanceIntelligence.value(.aerobic, inputs: inputs.performanceInputs, at: then) {
            let delta = current - before
            let tolerance = PerformanceFactorKind.aerobic.tolerance(for: before)
            if abs(delta) > tolerance {
                let rising = delta > 0
                let latestDate = inputs.performanceInputs.vo2max.map(\.date).filter { $0 <= now }.max() ?? now
                result.append(Insight(
                    kind: .enduranceTrend, domain: .endurance,
                    title: rising ? String(localized: "Cardio-Fitness gestiegen") : String(localized: "Cardio-Fitness gesunken"),
                    observation: String(localized: "VO₂max-Schätzung der Watch (Median 30 Tage): \(Int(current.rounded())) ml/kg/min."),
                    comparison: String(localized: "Vor \(enduranceTrendDays) Tagen: \(Int(before.rounded())) ml/kg/min."),
                    // Eine Nachkommastelle nur hier: Sonst stünde „+3“ neben „mehr als ±3“.
                    deviation: String(localized: "\(rising ? "+" : "−")\(decimal(abs(delta))) ml/kg/min (Toleranz ±\(decimal(tolerance)))"),
                    short: String(localized: "VO₂max \(rising ? "+" : "−")\(decimal(abs(delta)))"),
                    meaning: rising ? String(localized: "Deine Cardio-Fitness-Schätzung liegt über dem Wert von vor 3 Monaten – mehr als die übliche Schwankung.")
                                    : String(localized: "Deine Cardio-Fitness-Schätzung liegt unter dem Wert von vor 3 Monaten. Weniger Outdoor-Läufe, Hitze, wenig getrunken oder ein geänderter Gewichtseintrag in Apple Health können die Schätzung verändern."),
                    suggestion: rising ? nil : String(localized: "Prüfe, ob dein Gewicht in Apple Health stimmt."),
                    dataUsed: [String(localized: "VO₂max-Schätzungen der Apple Watch aus Outdoor-Läufen und -Gehstrecken (Apple Health)")],
                    limitations: [String(localized: "Die Watch schätzt VO₂max; der Absolutwert weicht im Mittel um etwa 7 ml/kg/min vom Labor ab."),
                                  String(localized: "Die Toleranz ±3,0 ist eine vorsichtige PlayerPulse-Setzung."),
                                  String(localized: "Die Schätzung braucht regelmäßige Outdoor-Läufe oder -Gehstrecken.")],
                    references: [Self.lambe, Self.appleVO2],
                    quality: .limited, strength: abs(delta) / tolerance, date: latestDate, destination: .performance))
            }
        } else if !series.contains(where: { series in
            // Nur Ausdauertests zählen hier – ein Sprinttest sagt nichts über Ausdauer.
            series.type != .sprint30 && series.latest.flatMap { calendar.dateComponents([.day], from: $0.date, to: inputs.now).day }.map { (0...recentTestDays).contains($0) } ?? false
        }) {
            missing.append(String(localized: "Ausdauer: zu wenige VO₂max-Schätzungen (je mind. 3 in 30 Tagen, heute und vor 90 Tagen) und kein Test der letzten \(recentTestDays) Tage."))
        }
        return result
    }

    // MARK: Performance

    private static func performance(_ report: PerformanceReport?, missing: inout [String]) -> [Insight] {
        guard let report, report.current.score != nil else {
            missing.append(String(localized: "Performance Index: noch nicht genug Verlauf (etwa 3–4 Monate)."))
            return []
        }
        guard let change = report.change(weeks: performanceWeeks), abs(change) >= PerformanceIntelligence.trendThreshold,
              report.history.count > performanceWeeks else { return [] }
        let then = report.history[report.history.count - 1 - performanceWeeks]
        // Welcher Faktor hat den größten Anteil an der Veränderung (Perzentil × Gewicht)?
        let contributions = report.current.factors.compactMap { factor -> (PerformanceFactor, Double)? in
            guard let old = then.factor(factor.kind) else { return nil }
            return (factor, factor.percentile * factor.weight - old.percentile * old.weight)
        }
        guard let driver = contributions.max(by: { abs($0.1) < abs($1.1) }) else { return [] }
        let rising = change > 0
        let band = PerformanceIntelligence.band(driver.0.percentile)
        let held = !rising && band == PerformanceIntelligence.band(50)
        return [Insight(
            kind: .performanceChange, domain: .performance,
            title: rising ? String(localized: "Performance Index gestiegen") : String(localized: "Performance Index gesunken"),
            observation: String(localized: "Athletic Performance Index jetzt: \(report.current.displayScore.map(String.init) ?? "–")."),
            comparison: String(localized: "Vor \(performanceWeeks) Wochen: \(then.displayScore.map(String.init) ?? "–") (gleiche Methode, gleiche Datenquellen)."),
            deviation: String(localized: "\(rising ? "+" : "−")\(Int(abs(change).rounded())) Punkte · vor allem durch \(driver.0.title)"),
            short: String(localized: "Index \(rising ? "+" : "−")\(Int(abs(change).rounded())) Punkte"),
            meaning: String(localized: "Hauptgrund ist \(driver.0.title): \(driver.0.measure) liegt jetzt \(band).")
                + (held ? String(localized: " Kein Leistungsverlust belegt: Ein gehaltenes höheres Niveau wird zu deinem neuen Üblichen.") : ""),
            suggestion: nil,
            dataUsed: report.current.factors.map { "\($0.title): \($0.measure)" },
            limitations: [String(localized: "Der Index vergleicht nur mit dir selbst; die Gewichte sind ein PlayerPulse-Modell."),
                          String(localized: "Veränderungen unter 10 Punkten gelten als stabil (PlayerPulse-Setzung)."),
                          String(localized: "Wer ein Niveau hält, nähert sich wieder 50 – das ist kein Leistungsverlust.")],
            references: [Self.hopkins2004],
            quality: report.current.confidence == .good ? .solid : .limited,
            strength: abs(change) / PerformanceIntelligence.trendThreshold, date: report.current.date, destination: .performance)]
    }

    // MARK: Format & Quellen

    /// „5 h 10 min“ wie in der Health-App – keine Kommastunden.
    private static func decimal(_ value: Double) -> String { value.formatted(.number.precision(.fractionLength(1))) }

    static func duration(_ hours: Double) -> String {
        let minutes = Int((max(hours, 0) * 60).rounded())
        return minutes >= 60 ? String(localized: "\(minutes / 60) h \(minutes % 60) min") : "\(minutes) min"
    }

    static let fullagar = ScoreExplanation.Reference(citation: String(localized: "Fullagar HHK et al. Sports Med 2015;45(2):161–86"),
                                                     supports: String(localized: "Schlafmangel kann Leistung beeinträchtigen – das Ausmaß ist uneinheitlich"))
    static let walsh = ScoreExplanation.Reference(citation: String(localized: "Walsh NP et al. Br J Sports Med 2021;55(7):356–68"),
                                                  supports: String(localized: "Expertenkonsens: Schlafbedarf ist individuell, die Wirkung einzelner kurzer Nächte unklar; Schlaf gezielt einplanen"))
    static let buchheit2014 = ScoreExplanation.Reference(citation: String(localized: "Buchheit M. Front Physiol 2014;5:73"),
                                                         supports: String(localized: "Ruhepuls und HRV hängen u. a. von Temperatur, Schlaf, Vortagesbelastung und Flüssigkeit ab – im Verlauf lesen"))
    static let pietila = ScoreExplanation.Reference(citation: String(localized: "Pietilä J et al. JMIR Ment Health 2018;5(1):e23"),
                                                    supports: String(localized: "Alkohol geht dosisabhängig mit höherer Herzfrequenz und niedrigerer HRV im Schlaf einher"))
    static let plews = ScoreExplanation.Reference(citation: String(localized: "Plews DJ et al. Sports Med 2013;43(9):773–81"),
                                                  supports: String(localized: "HRV als gleitendes Mittel über Tage lesen; bei Elite-Ausdauersportlern gingen Anstieg wie Abfall mit Überlastung einher"))
    static let saw = ScoreExplanation.Reference(citation: String(localized: "Saw AE et al. Br J Sports Med 2016;50(5):281–91"),
                                                supports: String(localized: "Selbsteinschätzungen zeigen die Trainingsreaktion oft empfindlicher als objektive Messwerte"))
    static let kim = ScoreExplanation.Reference(citation: String(localized: "Kim HG et al. Psychiatry Investig 2018;15(3):235–45"),
                                                supports: String(localized: "Psychischer Stress geht mit niedrigerer HRV einher (Metaanalyse)"))
    static let foster = ScoreExplanation.Reference(citation: String(localized: "Foster C et al. J Strength Cond Res 2001;15(1):109–15"),
                                                   supports: String(localized: "Session-RPE als Maß der Trainingsbelastung"))
    static let impellizzeri2020 = ScoreExplanation.Reference(citation: String(localized: "Impellizzeri FM et al. Int J Sports Physiol Perform 2020;15(6):907–13"),
                                                             supports: String(localized: "Grenzen des Akut-zu-chronisch-Verhältnisses – deshalb keine Verletzungsprognose"))
    static let jennings = ScoreExplanation.Reference(citation: String(localized: "Jennings D et al. Int J Sports Physiol Perform 2010;5(3):328–41"),
                                                     supports: String(localized: "1-Hz-GPS misst kurze, schnelle Läufe ungenau (Strecke)"))
    static let scott = ScoreExplanation.Reference(citation: String(localized: "Scott MTU et al. J Strength Cond Res 2016;30(5):1470–90"),
                                                  supports: String(localized: "Validität und Reliabilität von GPS-Geschwindigkeit im Teamsport"))
    static let lambe = ScoreExplanation.Reference(citation: String(localized: "Lambe R et al. PLoS One 2025;20(5):e0323741"),
                                                  supports: String(localized: "Apple-Watch-VO₂max weicht im Mittel um ~7 ml/kg/min vom Labor ab"))
    static let appleVO2 = ScoreExplanation.Reference(citation: String(localized: "Apple. Using Apple Watch to Estimate Cardio Fitness with VO₂ max. Whitepaper 2021"),
                                                     supports: String(localized: "Streuung der Schätzung je Nutzer: Median 1,2, 90. Perzentil 2,6 ml/kg/min – ±3,0 ist eine vorsichtige PlayerPulse-Setzung darüber"))
    static let hopkins2004 = ScoreExplanation.Reference(citation: String(localized: "Hopkins WG. Sportscience 2004;8:1–7"),
                                                        supports: String(localized: "Veränderungen nur jenseits der kleinsten relevanten Änderung deuten"))
}
