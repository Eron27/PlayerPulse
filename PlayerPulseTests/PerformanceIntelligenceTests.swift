import Foundation
import Testing
@testable import PlayerPulse

// Phase 8 (E39): Athletic Performance Index – ipsativ gegen die eigene Historie; reine Funktionen, fester Zeitpunkt.
// „Tag d“ = d Tage vor `now`. Schwellen (Mindestwochen, Versatz, Gewichte) kommen, wo möglich, aus den Konstanten:
// Die Tests prüfen Regeln – fehlend ≠ schlecht, kein Look-ahead, Neugewichtung, keine Überlappung –, nicht Designzahlen.
// Phase 9 (E40, Methode v2): Cardio-Fitness-Toleranz ±3,0; standardisierte Tests ersetzen ihren Proxy (nie zusätzlich),
// Trends nur bei gleicher Methode und gleichen Quellen, Tests erst ab ihrer Erfassung (keine rückwirkende Umschreibung).

private typealias Engine = PerformanceIntelligence

private let now = Date(timeIntervalSinceReferenceDate: 815_000_000)
private let day: TimeInterval = 86400

private func date(_ daysAgo: Int) -> Date { now.addingTimeInterval(-Double(daysAgo) * day) }

private func daily(_ days: some Sequence<Int>, _ value: (Int) -> Double) -> [TimedValue] {
    days.map { TimedValue(date: date($0), value: value($0)) }
}

private func daily(_ days: some Sequence<Int>, _ value: Double) -> [TimedValue] { daily(days) { _ in value } }

/// Gleichbleibend: VO₂max 50 und 30 min Training täglich, alle 3 Tage eine GPS-Einheit mit 8 m/s.
private func steady(days: Int = 800) -> PerformanceInputs {
    PerformanceInputs(vo2max: daily(0..<days, 50), training: daily(0..<days, 30), topSpeeds: daily(stride(from: 0, to: days, by: 3), 8))
}

/// Ein Jahr gleichbleibend, zuletzt in jedem Faktor klar über allen Vergleichswochen (je 100. Perzentil).
private func jump() -> PerformanceInputs {
    PerformanceInputs(vo2max: daily(0..<400) { $0 < 16 ? 56 : 50 },
                      training: daily(0..<400) { $0 < 28 ? 60 : 10 },
                      topSpeeds: daily(stride(from: 0, to: 400, by: 3)) { $0 < 7 ? 8 : 7 })
}

/// Stetig steigend (`sign` 1) bzw. fallend (−1) in allen Faktoren.
private func trend(_ sign: Double) -> PerformanceInputs {
    PerformanceInputs(vo2max: daily(0..<430) { 48 + sign * (6 - 0.03 * Double($0)) },
                      training: daily(0..<430) { 50 + sign * (30 - 0.15 * Double($0)) },
                      topSpeeds: daily(0..<430) { 7 + sign * (1 - 0.01 * Double($0)) })
}

/// Unregelmäßig über drei Jahre, Uhr täglich getragen.
private func wavy(days: Int = 1100) -> PerformanceInputs {
    PerformanceInputs(vo2max: daily(0..<days) { 48 + 3 * sin(Double($0) / 25) },
                      training: daily(0..<days) { 30 + 20 * sin(Double($0) / 40) },
                      topSpeeds: daily(stride(from: 0, to: days, by: 3)) { 7.5 + 0.8 * sin(Double($0) / 33) },
                      wornDays: (0..<days).map(date))
}

/// Ein Jahr gleichbleibend, VO₂max seit 6 Wochen auf `level`.
private func vo2Step(to level: Double) -> PerformanceInputs {
    var inputs = steady(days: 400)
    inputs.vo2max = daily(0..<400) { $0 < 42 ? level : 50 }
    return inputs
}

/// Tage täglicher VO₂max-Werte (Tag 0…Ergebnis) für genau `n` Vergleichswochen: Wochenpunkt j hat ab 2 Werten im Fenster
/// einen Wert (7j ≤ Tage − 1), gezählt ab dem Versatz ohne Überlappung.
/// Gerade so viele Tage, dass das älteste Vergleichsfenster die Mindestzahl an VO₂max-Werten enthält.
private func vo2Days(comparisonWeeks n: Int) -> Int {
    7 * (n + PerformanceFactorKind.aerobic.referenceOffset - 1) + Engine.minimumVO2maxValues - 1
}

private func evaluate(_ inputs: PerformanceInputs, at date: Date = now) -> PerformanceReport {
    Engine.report(inputs: inputs, now: date)
}

private func without(_ inputs: PerformanceInputs, _ kinds: Set<PerformanceFactorKind>) -> PerformanceInputs {
    var result = inputs
    if kinds.contains(.aerobic) { result.vo2max = [] }
    if kinds.contains(.trainingBase) { result.training = [] }
    if kinds.contains(.speed) { result.topSpeeds = [] }
    return result
}

/// Nur Daten bis `end` – so sah die Welt an diesem Tag aus.
private func until(_ inputs: PerformanceInputs, _ end: Date) -> PerformanceInputs {
    PerformanceInputs(vo2max: inputs.vo2max.filter { $0.date <= end }, training: inputs.training.filter { $0.date <= end },
                      topSpeeds: inputs.topSpeeds.filter { $0.date <= end }, wornDays: inputs.wornDays.filter { $0 <= end })
}

private func isClose(_ value: Double?, _ expected: Double) -> Bool { value.map { abs($0 - expected) < 1e-9 } ?? false }

/// Standardisierte Testreihe als Index-Eingabe (Standardmethode, aktuelle Protokollversion): (Tage zurück, Wert), jeweils am
/// Testtag erfasst.
private func evidence(_ type: PerformanceTestType, _ results: [(daysAgo: Int, value: Double)]) -> TestEvidence {
    TestEvidence(type: type, method: type.methods[0], protocolVersion: type.protocolVersion,
                 results: results.map { TestEvidence.Result(date: date($0.daysAgo), recorded: date($0.daysAgo), value: $0.value) })
}

/// Lichtschranken-Sprints: 3 frühere (4,50 / 4,45 / 4,40 s), zuletzt vor `daysAgo` Tagen `time`.
private func sprints(latest daysAgo: Int = 10, time: Double = 4.20) -> TestEvidence {
    evidence(.sprint30, [(200, 4.50), (150, 4.45), (100, 4.40), (daysAgo, time)])
}

private func steady(with tests: [TestEvidence]) -> PerformanceInputs {
    var inputs = steady()
    inputs.tests = tests
    return inputs
}

// MARK: - Fehlende Daten

struct PerformanceMissingDataTests {
    /// Nichts vorhanden: kein Index, keine Faktoren, aber zu jedem Faktor ein Grund; Verlauf und Rohwerte leer.
    @Test func noDataGivesNoScoreButReasons() {
        let report = evaluate(PerformanceInputs())
        let current = report.current
        #expect(current.score == nil && current.displayScore == nil)
        #expect(current.factors.isEmpty)
        #expect(current.coverage == 0)
        #expect(current.confidence == .provisional)
        #expect(Set(current.missing.keys) == Set(PerformanceFactorKind.allCases))
        #expect(current.missing.values.allSatisfy { !$0.isEmpty })
        #expect(report.history.count == Engine.historyWeeks + 1)
        #expect(report.history.allSatisfy { $0.score == nil })
        #expect(report.change(weeks: 4) == nil)
        for kind in PerformanceFactorKind.allCases {
            #expect(report.stats[kind] == FactorStats(now: nil, yearAgo: nil, baseline: nil, best: nil))
        }
    }

    /// Fehlend zählt nie als schlecht: Die übrigen Faktoren werden anteilig hochgerechnet – aus lauter 50ern (100ern) wird
    /// 50 (100), egal welcher Faktor fehlt. Zählte „fehlend“ als 0, fiele der Index.
    @Test func missingFactorIsReweightedNeverPenalized() {
        for (inputs, expected) in [(steady(), 50.0), (jump(), 100.0)] {
            for missing: Set<PerformanceFactorKind> in [[], [.aerobic], [.trainingBase], [.speed]] {
                let current = evaluate(without(inputs, missing)).current
                #expect(Set(current.factors.map(\.kind)) == Set(PerformanceFactorKind.allCases).subtracting(missing))
                #expect(Set(current.missing.keys) == missing)
                #expect(isClose(current.score, expected), "fehlt: \(missing)")
            }
        }
    }

    /// Ein Faktor allein ergibt nie einen Index – auch nicht Trainingszeit oder eine Leistungsgröße allein.
    @Test func oneFactorAloneGivesNoIndex() {
        for kind in PerformanceFactorKind.allCases {
            let current = evaluate(without(jump(), Set(PerformanceFactorKind.allCases).subtracting([kind]))).current
            #expect(current.factors.map(\.kind) == [kind])
            #expect(current.score == nil, "nur \(kind)")
        }
    }

    /// Kein VO₂max: Trainingszeit und Schnelligkeit teilen sich das Gewicht; ein einzelner Wert in 30 Tagen reicht nicht.
    @Test func missingVO2maxShiftsWeightToOthers() {
        let never = evaluate(without(steady(), [.aerobic])).current
        #expect(never.factor(.aerobic) == nil)
        #expect(never.factor(.trainingBase)?.weight == 0.5)
        #expect(never.factor(.speed)?.weight == 0.5)
        #expect(never.coverage == 0.5)
        #expect(never.confidence == .limited)
        #expect(isClose(never.score, 50))

        var single = steady()
        single.vo2max = [TimedValue(date: date(3), value: 50)] + daily(40..<800, 50)
        let tooFew = evaluate(single).current
        #expect(tooFew.factor(.aerobic) == nil)
        #expect(tooFew.missing[.aerobic] != nil && tooFew.missing[.aerobic] != never.missing[.aerobic])
        #expect(isClose(tooFew.score, 50))
    }

    /// Schlechte GPS-Daten (keine genaue Einheit oder unter 3 im Fenster): Schnelligkeit fehlt mit Grund, der Index bleibt.
    @Test func poorGPSLeavesSpeedOut() {
        let none = evaluate(without(steady(), [.speed])).current
        #expect(none.factor(.speed) == nil)
        #expect(isClose(none.score, 50))
        #expect(none.confidence == .good) // Ausdauer + Trainingszeit = 75 % Abdeckung

        var sparse = steady()
        sparse.topSpeeds = [TimedValue(date: date(5), value: 8), TimedValue(date: date(20), value: 8)]
            + daily(stride(from: 60, to: 800, by: 3), 8)
        let few = evaluate(sparse).current
        #expect(few.factor(.speed) == nil)
        #expect(few.missing[.speed] != nil && few.missing[.speed] != none.missing[.speed])
        #expect(isClose(few.score, 50))
    }

    /// Vier Wochen ohne erfasste Einheit: ohne getragene Uhr fehlt der Faktor (keine Aussage), mit Uhr ist es echte Pause (0 min).
    @Test func zeroMinutesCountOnlyWithWornWatch() {
        var paused = steady()
        paused.training.removeAll { $0.date > date(28) }
        let unworn = evaluate(paused).current
        #expect(unworn.factor(.trainingBase) == nil)
        #expect(unworn.missing[.trainingBase] != nil)
        #expect(isClose(unworn.score, 50))

        paused.wornDays = (0..<28).map(date)
        let worn = evaluate(paused).current
        #expect(worn.factor(.trainingBase)?.value == 0)
        #expect(worn.factor(.trainingBase)?.percentile == 0)
        #expect((worn.score ?? 100) < 50)
    }

    /// „0 Minuten“ braucht die Uhr an mindestens der Hälfte der Fenstertage; Tage außerhalb des Fensters oder danach zählen nicht.
    @Test func wornDaysNeedHalfTheWindow() {
        let needed = Int((PerformanceFactorKind.trainingBase.window / day * Engine.wornShare).rounded(.up))
        var inputs = PerformanceInputs(training: [TimedValue(date: date(40), value: 60)])
        inputs.wornDays = (1..<needed).map(date)
        #expect(Engine.value(.trainingBase, inputs: inputs, at: now) == nil)
        inputs.wornDays.append(date(needed))
        #expect(Engine.value(.trainingBase, inputs: inputs, at: now) == 0)
        inputs.wornDays = (29..<60).map(date) + (2..<40).map { now.addingTimeInterval(Double($0) * day) }
        #expect(Engine.value(.trainingBase, inputs: inputs, at: now) == nil)
    }
}

// MARK: - Gewichte

struct PerformanceWeightTests {
    /// Genau drei Faktoren, jeder genau einmal; Gewichte 1 / 0,5 / 0,5 → 50 / 25 / 25 %; konstanter Verlauf = 50.
    @Test func exactlyThreeFactorsWeightedOnce() {
        #expect(PerformanceFactorKind.allCases == [.aerobic, .trainingBase, .speed])
        #expect(PerformanceFactorKind.allCases.map(\.weight) == [1, 0.5, 0.5])
        let current = evaluate(steady()).current
        #expect(current.factors.map(\.kind) == PerformanceFactorKind.allCases)
        #expect(current.factors.map(\.weight) == [0.5, 0.25, 0.25])
        #expect(current.coverage == 1)
        #expect(isClose(current.score, 50))
        #expect(current.displayScore == 50)
        #expect(current.confidence == .good)
        #expect(current.factors.allSatisfy { !$0.provisional && $0.percentile == 50 })

        let total = PerformanceFactorKind.allCases.reduce(0) { $0 + $1.weight }
        for missing in PerformanceFactorKind.allCases {
            let partial = evaluate(without(steady(), [missing])).current
            #expect(isClose(partial.factors.reduce(0) { $0 + $1.weight }, 1))
            #expect(isClose(partial.coverage, 1 - missing.weight / total))
        }
    }

    /// Wechselt die Datenlage über das Jahr (GPS nur zeitweise), bleiben die Verhältnisse gleich und die Summe 1.
    @Test func reweightingIsStableAcrossHistory() {
        var inputs = wavy()
        inputs.topSpeeds.removeAll { entry in
            let daysAgo = Int((now.timeIntervalSince(entry.date) / day).rounded())
            return !((0..<40).contains(daysAgo) || (150..<250).contains(daysAgo) || (400..<700).contains(daysAgo))
        }
        let history = evaluate(inputs).history
        #expect(history.contains { $0.factor(.speed) != nil && $0.score != nil })
        #expect(history.contains { $0.factor(.speed) == nil && $0.score != nil })
        for snapshot in history where snapshot.factors.count >= 2 {
            #expect(isClose(snapshot.factors.reduce(0) { $0 + $1.weight }, 1))
            for a in snapshot.factors {
                for b in snapshot.factors { #expect(isClose(a.weight / b.weight, a.kind.weight / b.kind.weight)) }
            }
            #expect(isClose(snapshot.score, snapshot.factors.reduce(0) { $0 + $1.percentile * $1.weight }))
        }
    }

    @Test func confidenceRules() {
        func factor(_ kind: PerformanceFactorKind, weeks: Int = 40) -> PerformanceFactor {
            PerformanceFactor(kind: kind, value: 1, percentile: 50, weight: 0.5, historyWeeks: weeks,
                              provisional: weeks < Engine.reliableHistory)
        }
        let all = [factor(.aerobic), factor(.trainingBase), factor(.speed)]
        #expect(Engine.confidence(coverage: 0, factors: []) == .provisional)
        #expect(Engine.confidence(coverage: 1, factors: all) == .good)
        #expect(Engine.confidence(coverage: 0.75, factors: [factor(.aerobic), factor(.speed)]) == .good)
        #expect(Engine.confidence(coverage: 0.5, factors: [factor(.trainingBase), factor(.speed)]) == .limited)
        #expect(Engine.confidence(coverage: 1, factors: Array(all.dropLast()) + [factor(.speed, weeks: Engine.reliableHistory - 1)]) == .provisional)
    }
}

// MARK: - Historie

struct PerformanceHistoryTests {
    /// Neue Nutzer (3 Wochen Daten): noch kein Faktor, kein Index – aber zu jedem ein Grund.
    @Test func newUserHasNoFactorsYet() {
        let days = 20
        let inputs = PerformanceInputs(vo2max: daily(0...days, 50), training: daily(0...days, 30),
                                       topSpeeds: daily(stride(from: 0, through: days, by: 3), 8), wornDays: (0...days).map(date))
        let current = evaluate(inputs).current
        #expect(current.factors.isEmpty)
        #expect(current.score == nil)
        #expect(current.confidence == .provisional)
        #expect(Set(current.missing.keys) == Set(PerformanceFactorKind.allCases))
        #expect(current.missing[.aerobic]?.contains("\(Engine.minimumHistory)") == true)
    }

    /// Neuer Faktor bei sonst langer Historie: unter 8 Vergleichswochen nicht gewertet, bis 25 gewertet, aber vorläufig,
    /// ab 26 belastbar. „Vorläufig“ ändert die Aussagekraft, nicht den Wert.
    @Test func newFactorNeedsComparisonWeeks() {
        let cases: [(weeks: Int, confidence: PerformanceConfidence)] = [
            (Engine.minimumHistory - 1, .limited), // fehlt → Trainingszeit + Schnelligkeit, 50 % Abdeckung
            (Engine.minimumHistory, .provisional),
            (Engine.reliableHistory - 1, .provisional),
            (Engine.reliableHistory, .good),
        ]
        for (weeks, confidence) in cases {
            var inputs = steady()
            inputs.vo2max = daily(0...vo2Days(comparisonWeeks: weeks), 50)
            let current = evaluate(inputs).current
            if weeks < Engine.minimumHistory {
                #expect(current.factor(.aerobic) == nil)
                #expect(current.missing[.aerobic] != nil)
            } else {
                #expect(current.factor(.aerobic)?.historyWeeks == weeks)
                #expect(current.factor(.aerobic)?.provisional == (weeks < Engine.reliableHistory))
            }
            #expect(current.confidence == confidence, "\(weeks) Vergleichswochen")
            #expect(isClose(current.score, 50))
        }
    }

    /// Trainingszeit erst mit vollem Fenster nach der ersten Einheit – davor hieße 0 „keine Daten“.
    @Test func trainingTimeStartsWithFullWindowAfterFirstSession() {
        let inputs = PerformanceInputs(training: daily(0...30, 30))
        #expect(Engine.value(.trainingBase, inputs: inputs, at: now) == 28.0 * 30)
        #expect(Engine.value(.trainingBase, inputs: inputs, at: date(2)) == 28.0 * 30) // erste Einheit genau am Fensterbeginn
        #expect(Engine.value(.trainingBase, inputs: inputs, at: date(3)) == nil)
    }

    /// Lange Historie: 53 Wochenwerte ältester zuerst, letzter = aktuell; Daten älter als nötig ändern nichts.
    @Test func longHistoryComparesOnlyTheLastYear() {
        let twoYears = evaluate(steady(days: 800))
        #expect(twoYears == evaluate(steady(days: 1100)))
        let history = twoYears.history
        #expect(history.count == Engine.historyWeeks + 1)
        #expect(history.last == twoYears.current)
        #expect(history.first?.date == now.addingTimeInterval(-Double(Engine.historyWeeks) * Engine.week))
        #expect(zip(history, history.dropFirst()).allSatisfy { $0.date < $1.date })
        for snapshot in history {
            #expect(isClose(snapshot.score, 50))
            #expect(snapshot.confidence == .good)
            for factor in snapshot.factors {
                #expect(factor.historyWeeks == Engine.historyWeeks - factor.kind.referenceOffset + 1)
            }
        }
        #expect(twoYears.stats[.aerobic] == FactorStats(now: 50, yearAgo: 50, baseline: 50, best: 50))
        #expect(twoYears.stats[.trainingBase] == FactorStats(now: 840, yearAgo: 840, baseline: 840, best: 840))
        #expect(twoYears.stats[.speed] == FactorStats(now: 8, yearAgo: 8, baseline: 8, best: 8))
        #expect(twoYears.change(weeks: Engine.historyWeeks) == 0)
        #expect(twoYears.change(weeks: Engine.historyWeeks + 1) == nil)
    }

    /// Kein Look-ahead: Daten nach `now` ändern nichts, und jeder Wochenpunkt ist genau die Auswertung mit den Daten bis dahin.
    @Test func futureDataNeverChangesAWeek() {
        let inputs = wavy()
        let full = evaluate(inputs)
        var future = inputs
        let later = now.addingTimeInterval(3600)
        future.vo2max += [TimedValue(date: later, value: 80), TimedValue(date: later, value: 80)]
        future.training.append(TimedValue(date: later, value: 600))
        future.topSpeeds += Array(repeating: TimedValue(date: later, value: 10.5), count: 3)
        future.wornDays.append(now.addingTimeInterval(2 * day))
        #expect(evaluate(future) == full)

        for weeksAgo in [1, 4, 13, 26, 52] {
            let snapshot = full.history[full.history.count - 1 - weeksAgo]
            #expect(evaluate(until(inputs, snapshot.date), at: snapshot.date).current == snapshot, "\(weeksAgo) Wochen zurück")
        }
    }

    /// Nur Daten im Fenster (t − Fenster, t]: am Fensterbeginn und nach t zählt nichts.
    @Test func valueUsesOnlyItsWindow() {
        for kind in PerformanceFactorKind.allCases {
            let values = daily(0..<3, 7) + [TimedValue(date: now.addingTimeInterval(-kind.window), value: 99),
                                            TimedValue(date: now.addingTimeInterval(1), value: 99)]
            var inputs = PerformanceInputs()
            switch kind {
            case .aerobic: inputs.vo2max = values
            case .trainingBase: inputs.training = values
            case .speed: inputs.topSpeeds = values
            }
            #expect(Engine.value(kind, inputs: inputs, at: now) == (kind == .trainingBase ? 21 : 7), "\(kind)")
        }
    }

    /// Vergleichswochen beginnen erst, wenn ihr Fenster vor dem aktuellen endet – sonst verglichen sich Werte mit sich selbst.
    @Test func comparisonWindowsDoNotOverlapCurrent() {
        for kind in PerformanceFactorKind.allCases {
            let offset = Double(kind.referenceOffset) * Engine.week
            #expect(offset >= kind.window && offset - Engine.week < kind.window, "\(kind)")
        }
        // Seit 6 Wochen höher: Die überlappenden Wochen (gleicher Wert) zählen nicht als Gleichstand.
        #expect(evaluate(vo2Step(to: 55)).current.factor(.aerobic)?.percentile == 100)
    }
}

// MARK: - Werte, Ausreißer, Toleranz

struct PerformanceValueTests {
    /// Toleranz je Faktor: Cardio-Fitness seit Methode v2 absolut ±3,0 ml/kg/min (Rauschgrenze statt der kleinsten relevanten
    /// Änderung ±1,5), Trainingszeit 10 % (mind. 30 min), Spitzengeschwindigkeit 5 %.
    @Test func tolerancePerFactor() {
        #expect(PerformanceFactorKind.aerobic.tolerance(for: 50) == 3.0)
        #expect(PerformanceFactorKind.aerobic.tolerance(for: 35) == PerformanceFactorKind.aerobic.tolerance(for: 65))
        #expect(PerformanceFactorKind.trainingBase.tolerance(for: 100) == 30)
        #expect(isClose(PerformanceFactorKind.trainingBase.tolerance(for: 840), 84))
        #expect(isClose(PerformanceFactorKind.speed.tolerance(for: 8), 0.4))
    }

    /// Cardio-Fitness: Eine Veränderung bis zur Toleranz bewegt den Faktor nicht (Gleichstand, Grenze inklusive), erst darüber
    /// hinaus – auch +2,0, unter Methode v1 noch eine echte Verbesserung, gilt jetzt als Messrauschen.
    @Test func vo2maxChangeWithinNoiseCountsAsSame() {
        let tolerance = PerformanceFactorKind.aerobic.tolerance(for: 50)
        let cases: [(level: Double, percentile: Double)] = [
            (52, 50), (50 + tolerance, 50), (50 + tolerance + 0.1, 100), (50 - tolerance, 50), (50 - tolerance - 0.1, 0),
        ]
        for (level, percentile) in cases {
            #expect(evaluate(vo2Step(to: level)).current.factor(.aerobic)?.percentile == percentile, "VO₂max \(level)")
        }
    }

    /// Werte innerhalb der Toleranz zählen halb (Gleichstand) – Messrauschen bewegt nichts; leere Historie → 50.
    @Test func percentileCountsTiesAsHalf() {
        let flat = Array(repeating: 50.0, count: 40)
        #expect(Engine.percentile(50, among: [], tolerance: 1.5) == 50)
        #expect(Engine.percentile(51.4, among: flat, tolerance: 1.5) == 50)
        #expect(Engine.percentile(51.5, among: flat, tolerance: 1.5) == 50)
        #expect(Engine.percentile(51.6, among: flat, tolerance: 1.5) == 100)
        #expect(Engine.percentile(48.4, among: flat, tolerance: 1.5) == 0)
        #expect(Engine.percentile(3, among: [1, 2, 3, 4], tolerance: 0) == 62.5)
    }

    /// Ein Ausreißer (VO₂max-Fehlschätzung, GPS-Spitze) im Fenster verschiebt weder Wert noch Index – auch bei seltenen VO₂max-Werten.
    @Test func singleOutlierDoesNotMoveValue() {
        var inputs = steady(days: 400)
        inputs.vo2max.append(TimedValue(date: now, value: 80))
        inputs.topSpeeds.append(TimedValue(date: now, value: 10.9))
        #expect(Engine.value(.aerobic, inputs: inputs, at: now) == 50)
        #expect(Engine.value(.speed, inputs: inputs, at: now) == 8)
        #expect(evaluate(inputs).current.score == evaluate(steady(days: 400)).current.score)

        let weekly = PerformanceInputs(vo2max: daily(stride(from: 0, to: 30, by: 7)) { $0 == 0 ? 80 : 50 })
        #expect(Engine.value(.aerobic, inputs: weekly, at: now) == 50)
    }

    /// Bekannte Schwäche (gemeldet): Bei genau 2 VO₂max-Werten ist der obere Median das Maximum – ein Ausreißer bestimmt den Wert.
    @Test func twoVO2maxValuesLetOutlierDecide() {
        let inputs = PerformanceInputs(vo2max: [TimedValue(date: date(10), value: 50), TimedValue(date: date(2), value: 80)])
        #expect(Engine.value(.aerobic, inputs: inputs, at: now) != 80)
    }

    /// Schnelligkeit = zweithöchste Spitze, erst ab 3 Einheiten; ungültige Werte zählen nicht mit.
    @Test func speedNeedsThreeSessionsAndIgnoresInvalid() {
        var inputs = PerformanceInputs(topSpeeds: [TimedValue(date: date(1), value: 8), TimedValue(date: date(2), value: 7.5),
                                                   TimedValue(date: date(3), value: .nan), TimedValue(date: date(4), value: .infinity)])
        #expect(Engine.value(.speed, inputs: inputs, at: now) == nil)
        inputs.topSpeeds.append(TimedValue(date: date(5), value: 9.5))
        #expect(Engine.value(.speed, inputs: inputs, at: now) == 8)
    }

    /// Kurze Einbrüche einzelner Tage (schlechter Schätzwert, zwei Tage ohne Training, eine langsame Einheit) bewegen den
    /// Langzeitindex nicht – Tagesform (HRV, Ruhepuls, Schlaf) ist bewusst kein Eingang, dafür ist die Bereitschaft da.
    @Test func shortDipDoesNotMoveIndex() {
        var inputs = steady()
        inputs.vo2max.append(TimedValue(date: now, value: 35))
        inputs.training.removeAll { $0.date > date(2) }
        inputs.topSpeeds.append(TimedValue(date: now, value: 5))
        let dip = evaluate(inputs).current
        #expect(dip.factors.allSatisfy { $0.percentile == 50 })
        #expect(dip.score == evaluate(steady()).current.score)
    }
}

// MARK: - Verlauf, Trend, Anzeige

struct PerformanceTrendTests {
    @Test func risingHistoryIsHighFallingIsLow() throws {
        let rising = evaluate(trend(1)), falling = evaluate(trend(-1))
        #expect((rising.current.score ?? 0) > 90)
        #expect(rising.current.factors.allSatisfy { $0.percentile >= 65 })
        #expect((falling.current.score ?? 100) < 10)
        #expect(falling.current.factors.allSatisfy { $0.percentile <= 35 })

        let up = try #require(rising.stats[.aerobic]), down = try #require(falling.stats[.aerobic])
        #expect(up.now! > up.yearAgo! && up.best == up.now)
        #expect(down.now! < down.yearAgo! && down.best == down.yearAgo)
    }

    /// Trend ab 10 Punkten, nur zwischen Wochen mit gleichem Faktor-Set.
    @Test func trendNeedsTenPointsAndSameFactors() throws {
        #expect(Engine.trendThreshold == 10)
        #expect(PerformanceTrend(delta: 10) == .rising)
        #expect(PerformanceTrend(delta: 9.99) == .stable)
        #expect(PerformanceTrend(delta: 0) == .stable)
        #expect(PerformanceTrend(delta: -9.99) == .stable)
        #expect(PerformanceTrend(delta: -10) == .falling)

        let up = try #require(evaluate(vo2Step(to: 55)).change(weeks: 4))
        let down = try #require(evaluate(vo2Step(to: 45)).change(weeks: 4))
        #expect(isClose(up, 25) && PerformanceTrend(delta: up) == .rising)
        #expect(isClose(down, -25) && PerformanceTrend(delta: down) == .falling)
        #expect(evaluate(steady(days: 400)).change(weeks: 4) == 0)

        // Schnelligkeit erst seit Kurzem wieder dabei → anderer Index, kein Vergleich.
        var returning = steady(days: 400)
        returning.topSpeeds = daily([0, 3, 6], 8) + daily(stride(from: 100, to: 400, by: 3), 8)
        let mixed = evaluate(returning)
        let fourWeeksAgo = mixed.history[mixed.history.count - 5]
        #expect(mixed.current.factor(.speed) != nil && mixed.current.score != nil)
        #expect(fourWeeksAgo.factor(.speed) == nil && fourWeeksAgo.score != nil)
        #expect(mixed.change(weeks: 4) == nil)
    }

    /// Entwicklung in echten Einheiten: jetzt, vor 52 Wochen, Median und Bestwert der Wochenwerte 0…52.
    @Test func statsShowRawDevelopment() {
        #expect(evaluate(vo2Step(to: 55)).stats[.aerobic] == FactorStats(now: 55, yearAgo: 50, baseline: 50, best: 55))
        let stats = evaluate(jump()).stats
        #expect(stats[.speed] == FactorStats(now: 8, yearAgo: 7, baseline: 7, best: 8))
        #expect(stats[.trainingBase]?.now == 1680 && stats[.trainingBase]?.yearAgo == 280)
    }

    @Test func displayScoreRoundsToFive() {
        let cases: [(score: Double?, display: Int?)] = [(nil, nil), (0, 0), (2.4, 0), (2.5, 5), (72.4, 70), (72.5, 75), (97.5, 100), (100, 100)]
        for (score, display) in cases {
            let snapshot = PerformanceSnapshot(date: now, factors: [], missing: [:], coverage: 1, score: score, confidence: .good)
            #expect(snapshot.displayScore == display, "\(String(describing: score))")
        }
    }

    @Test func bandBoundaries() {
        #expect(Set([0.0, 50, 100].map(Engine.band)).count == 3)
        #expect(Engine.band(65) == Engine.band(100) && Engine.band(64.9) == Engine.band(50))
        #expect(Engine.band(35) == Engine.band(0) && Engine.band(35.1) == Engine.band(50))
    }
}

// MARK: - Erklärung und Sprache

private func texts(_ explanation: ScoreExplanation) -> [String] {
    [explanation.title, explanation.meaning, explanation.calculation, explanation.fluctuation]
        + explanation.used + explanation.missing + explanation.influences + explanation.dataSources + explanation.limitations
        + explanation.references.flatMap { [$0.citation, $0.supports] }
}

struct PerformanceExplanationTests {
    /// Texte passen zur Rechnung: Gewichte, Trendschwelle; genutzte, fehlende und prägende Faktoren.
    @Test func explanationMatchesEngine() {
        let full = Engine.explanation(evaluate(steady()).current)
        let total = PerformanceFactorKind.allCases.reduce(0) { $0 + $1.weight }
        for kind in PerformanceFactorKind.allCases {
            #expect(full.calculation.contains("\(kind.title) \(Int((kind.weight / total * 100).rounded())) %"), "\(kind)")
        }
        #expect(full.fluctuation.contains("unter \(Int(Engine.trendThreshold)) Punkten"))
        #expect(full.used.count == 3 && full.missing.isEmpty)

        var inputs = steady(days: 400) // Ausdauer klar erhöht, Trainingszeit üblich, Schnelligkeit fehlt
        inputs.vo2max = jump().vo2max
        inputs.topSpeeds = []
        let partial = Engine.explanation(evaluate(inputs).current)
        #expect(partial.used.count == 2)
        #expect(partial.missing.count == 1 && partial.missing.first?.hasPrefix("\(PerformanceFactorKind.speed.title): ") == true)
        #expect(partial.influences.count == 2)
        #expect(partial.influences.first?.hasPrefix("\(PerformanceFactorKind.aerobic.title) \(Engine.band(100))") == true)
        #expect(partial.influences.first?.contains("Anteil 67 %") == true)
        #expect(partial.influences.last?.hasPrefix("\(PerformanceFactorKind.trainingBase.title) \(Engine.band(50))") == true)
        #expect(partial.influences.last?.contains("Anteil 33 %") == true)
    }

    /// Kein Performance Age (bewusst, mit Grund); keine Alters-, Diagnose- oder Krankheitsbegriffe – „Diagnose“ nur im Disclaimer.
    @Test func languageStaysNonMedical() {
        let scenarios = [PerformanceInputs(), steady(), jump(), trend(-1), without(steady(), [.aerobic]),
                         PerformanceInputs(vo2max: daily(0...20, 50), training: daily(0...20, 30)),
                         steady(with: [sprints(), evidence(.yoyoIR1, [(200, 1000), (150, 1040), (100, 1080), (10, 1400)])])]
        var all = scenarios.flatMap { texts(Engine.explanation(evaluate($0).current)) }
        all += PerformanceFactorKind.allCases.flatMap { [$0.title, $0.measure, $0.source] }
        all += [0.0, 50, 100].map(Engine.band)
        all += [PerformanceConfidence.provisional, .limited, .good].map(\.title)
        all += [PerformanceTrend.rising, .stable, .falling].map(\.title)
        let forbidden = ["biologisch", "fitnessalter", "fitness-alter", "körperalter", "diagnos", "krank", "infekt", "therapie",
                         "patient", "symptom", "mortalität", "sterblich"]
        for text in all {
            let lower = text.lowercased()
            for term in forbidden { #expect(!lower.contains(term), "„\(term)“ in: \(text)") }
            if lower.contains("performance age") { #expect(lower.contains("kein performance age"), "\(text)") }
        }
        #expect(ScoreExplanation.disclaimer.contains("Keine medizinische Diagnose"))
        #expect(Engine.explanation(evaluate(steady()).current).limitations.contains { $0.hasPrefix("Kein Performance Age") })
    }

    /// „Nicht im Index“: jeder Ausschluss mit Grund, Tagesform-Signale und Performance Age ausdrücklich genannt.
    @Test func excludedFactorsHaveReasons() {
        let names = Engine.excluded.map(\.factor)
        for name in ["Ruhepuls", "HRV", "Schlaf", "Performance Age"] { #expect(names.contains(name), "\(name)") }
        #expect(Engine.excluded.allSatisfy { !$0.reason.isEmpty })
        let reasons = Engine.excluded.map { "\($0.factor) \($0.reason)".lowercased() }
        for term in ["biologisch", "fitnessalter", "diagnos"] { #expect(!reasons.contains { $0.contains(term) }, "\(term)") }
        #expect(!reasons.contains { $0.contains("infekt") })
    }
}

// MARK: - Phase 9 (E40): standardisierte Tests im Index

struct PerformanceTestFactorTests {
    /// Ein Lichtschranken-Sprint mit ≥ 3 früheren Tests ersetzt die GPS-Spitze: gleiche Faktoren, gleiche Gewichte, Quelle Test,
    /// Perzentil gegen die früheren Tests – nie zusätzlich, kein höheres Gewicht.
    @Test func sprintTestReplacesSpeedProxy() throws {
        let proxy = evaluate(steady()).current
        let current = evaluate(steady(with: [sprints()])).current
        #expect(current.factors.map(\.kind) == proxy.factors.map(\.kind))
        #expect(current.factors.map(\.weight) == proxy.factors.map(\.weight))
        #expect(current.coverage == proxy.coverage)

        let speed = try #require(current.factor(.speed))
        #expect(speed.source == .test(type: .sprint30, method: .timingGates, version: PerformanceTestType.sprint30.protocolVersion,
                                      date: date(10)))
        #expect(speed.value == 4.20)
        #expect(speed.percentile == 100)
        #expect(speed.historyWeeks == 3 && speed.provisional)
        #expect(speed.title == "\(PerformanceFactorKind.speed.title) – \(PerformanceTestType.sprint30.title)")
        #expect(proxy.factor(.speed)?.source == .proxy && proxy.factor(.speed)?.title == PerformanceFactorKind.speed.title)
        #expect(current.factor(.aerobic) == proxy.factor(.aerobic))
        #expect(current.factor(.trainingBase) == proxy.factor(.trainingBase))
        #expect(isClose(current.score, 0.5 * 50 + 0.25 * 50 + 0.25 * 100))
        #expect(current.confidence == .provisional)
    }

    /// Weniger als 3 frühere Tests: Die GPS-Spitze bleibt – der ganze Bericht ist derselbe wie ohne Tests.
    @Test func tooFewEarlierTestsKeepProxy() {
        let earlier = (0..<(Engine.minimumEarlierTests - 1)).map { (daysAgo: 200 - 50 * $0, value: 4.5) }
        let report = evaluate(steady(with: [evidence(.sprint30, earlier + [(daysAgo: 10, value: 4.2)])]))
        #expect(report == evaluate(steady()))
        #expect(report.current.factor(.speed)?.source == .proxy)
    }

    /// Ein Test ersetzt den Proxy nur, solange der letzte höchstens 90 Tage alt ist (Grenze inklusive).
    @Test func staleTestKeepsProxy() {
        let maxAge = Int(Engine.testMaxAge / day)
        #expect(evaluate(steady(with: [sprints(latest: maxAge)])).current.factor(.speed)?.source != .proxy)
        let stale = evaluate(steady(with: [sprints(latest: maxAge + 1)])).current
        #expect(stale.factor(.speed)?.source == .proxy)
        #expect(stale == evaluate(steady()).current)
    }

    /// Yo-Yo IR1 ersetzt die Cardio-Fitness (mehr Distanz = höheres Perzentil), mit demselben Gewicht; IR2 und Submax nie –
    /// auch nicht, wenn sie als Eingabe ankämen. Beide Tests zugleich: weiterhin genau drei Faktoren.
    @Test func yoyoIR1ReplacesAerobicIR2AndSubmaxNever() throws {
        let distances: [(daysAgo: Int, value: Double)] = [(200, 1000), (150, 1040), (100, 1080), (10, 1400)]
        let proxy = evaluate(steady()).current
        let current = evaluate(steady(with: [evidence(.yoyoIR1, distances)])).current
        let aerobic = try #require(current.factor(.aerobic))
        #expect(aerobic.source == .test(type: .yoyoIR1, method: .officialAudio, version: PerformanceTestType.yoyoIR1.protocolVersion,
                                        date: date(10)))
        #expect(aerobic.value == 1400 && aerobic.percentile == 100)
        #expect(aerobic.weight == proxy.factor(.aerobic)?.weight)
        #expect(aerobic.title == "\(PerformanceFactorKind.aerobic.title) – \(PerformanceTestType.yoyoIR1.title)")
        #expect(current.factors.map(\.kind) == proxy.factors.map(\.kind))
        #expect(current.factor(.speed) == proxy.factor(.speed))
        #expect(isClose(current.score, 0.5 * 100 + 0.25 * 50 + 0.25 * 50))

        let both = evaluate(steady(with: [evidence(.yoyoIR1, distances), sprints()])).current
        #expect(both.factors.map(\.kind) == PerformanceFactorKind.allCases)
        #expect(both.factors.filter { $0.source != .proxy }.map(\.kind) == [.aerobic, .speed])

        #expect(PerformanceTestType.yoyoIR2.factor == nil && PerformanceTestType.submaxRun.factor == nil)
        let ir2 = evidence(.yoyoIR2, [(200, 400), (150, 440), (100, 480), (10, 640)])
        let submax = evidence(.submaxRun, [(200, 168), (150, 165), (100, 162), (10, 150)])
        #expect(evaluate(steady(with: [ir2, submax])) == evaluate(steady()))
    }

    /// Sprintzeit: schneller (niedriger) = höheres Perzentil; innerhalb der Testschwelle zählt ein früherer Test als Gleichstand.
    @Test func fasterSprintRanksHigher() {
        func percentile(_ results: [(daysAgo: Int, value: Double)]) -> Double? {
            Engine.testFactor(.speed, inputs: PerformanceInputs(tests: [evidence(.sprint30, results)]), at: now)?.percentile
        }
        #expect(percentile([(200, 4.50), (150, 4.45), (100, 4.40), (10, 4.20)]) == 100)
        #expect(percentile([(200, 4.50), (150, 4.45), (100, 4.40), (10, 4.70)]) == 0)
        let threshold = PerformanceTestType.sprint30.meaningfulChange(at: 4.45, method: .timingGates)
        #expect(percentile([(200, 4.45), (150, 4.45), (100, 4.45), (10, 4.45 - threshold / 2)]) == 50)
    }

    /// Testfaktor „vorläufig“ unter 5 früheren Tests – dann ist der ganze Index vorläufig; ab 5 belastbar.
    @Test func provisionalBelowFiveEarlierTests() {
        for earlier in Engine.minimumEarlierTests...(Engine.reliableEarlierTests + 1) {
            let results = (0..<earlier).map { (daysAgo: 400 - 30 * $0, value: 4.4) } + [(daysAgo: 10, value: 4.3)]
            let current = evaluate(steady(with: [evidence(.sprint30, results)])).current
            #expect(current.factor(.speed)?.historyWeeks == earlier, "\(earlier) frühere")
            #expect(current.factor(.speed)?.provisional == (earlier < Engine.reliableEarlierTests), "\(earlier) frühere")
            #expect(current.confidence == (earlier < Engine.reliableEarlierTests ? .provisional : .good), "\(earlier) frühere")
        }
    }

    /// Frühere Tests zählen nur aus den 18 Monaten vor dem letzten Test (Grenze inklusive).
    @Test func earlierTestsOnlyFromLookback() {
        let lookback = Int(Engine.testLookback / day)
        func replaces(earlierAge age: Int) -> Bool {
            let results: [(daysAgo: Int, value: Double)] = [(10 + age, 4.5), (10 + age, 4.5), (10 + age, 4.5), (10, 4.3)]
            return Engine.testFactor(.speed, inputs: PerformanceInputs(tests: [evidence(.sprint30, results)]), at: now) != nil
        }
        #expect(replaces(earlierAge: lookback))
        #expect(!replaces(earlierAge: lookback + 1))
    }

    /// Über `PerformanceInputs.make` gelangen nur vergleichbare Tests mit dem Label „standardisiert“ und einem Index-Faktor in
    /// den Index, je Reihe mit Erfassungszeitpunkt: Handzeiten, andere Messungen, Wind, „nicht ausgeruht“, ältere Protokolle,
    /// Abbrüche, Einzelversuche, Yo-Yo IR2 und Submax nie – die Handzeiten bleiben eigener Verlauf, der Index nutzt die GPS-Spitze.
    @MainActor @Test func onlyStandardizedTestsReachIndex() throws {
        func entered(_ type: PerformanceTestType, _ daysAgo: Int, _ value: Double, method: TestMethod? = nil,
                     _ change: (inout PerformanceTest) -> Void = { _ in }) -> PerformanceTest {
            var test = PerformanceTest(type: type, date: date(daysAgo), method: method ?? type.methods[0], recordedAt: date(daysAgo))
            switch type {
            case .sprint30: test.attempts = [value + 0.1, value]
            case .submaxRun:
                test.exerciseHR = value
                test.recoveryDrop = 30
            case .yoyoIR1, .yoyoIR2: test.distance = value
            }
            change(&test)
            return test
        }
        let days = [200, 150, 100, 10]
        let excluded = days.flatMap { [entered(.sprint30, $0, 4.3, method: .handTimed), entered(.sprint30, $0, 4.3, method: .other),
                                       entered(.yoyoIR2, $0, 600), entered(.submaxRun, $0, 160)] }
            + [entered(.sprint30, 5, 4.0) { $0.wind = .headwind }, entered(.sprint30, 4, 4.0) { $0.rested = false },
               entered(.sprint30, 3, 4.0) { $0.protocolVersion -= 1 }, entered(.sprint30, 2, 4.0) { $0.completed = false },
               entered(.sprint30, 1, 4.0) { $0.attempts = [4.0] }, entered(.yoyoIR1, 1, 2000, method: .other)]
        let sprintStore = SprintStore(fileURL: FileManager.default.temporaryDirectory.appending(path: "PerformanceTestIndex-\(UUID().uuidString).json"),
                                      read: { _ in [] })
        func inputs(_ tests: [PerformanceTest]) -> PerformanceInputs {
            PerformanceInputs.make(sessions: [], vo2max: [], restingHR: [], sprints: sprintStore, tests: tests)
        }
        #expect(inputs([]).tests.isEmpty)
        #expect(inputs(excluded).tests.isEmpty)
        #expect(evaluate(steady(with: inputs(excluded).tests)).current.factor(.speed)?.source == .proxy)

        let gates = days.map { entered(.sprint30, $0, 4.3) { $0.recordedAt = $0.date.addingTimeInterval(3600) } }
        let yoyo = days.map { entered(.yoyoIR1, $0, 1200) }
        let mixed = inputs((excluded + gates + yoyo).shuffled()).tests
        #expect(mixed.count == 2)
        let sprintEvidence = try #require(mixed.first { $0.type == .sprint30 })
        #expect(sprintEvidence == TestEvidence(type: .sprint30, method: .timingGates, protocolVersion: PerformanceTestType.sprint30.protocolVersion,
                                               results: gates.map { TestEvidence.Result(date: $0.date, recorded: $0.recordedAt, value: 4.3) }))
        #expect(mixed.first { $0.type == .yoyoIR1 }?.results.map(\.value) == [1200, 1200, 1200, 1200])
    }
}

struct PerformanceMethodTests {
    /// Methode v2: Jeder Wochenwert trägt die aktuelle Methodenversion; jede Version ist in den Methodenänderungen beschrieben.
    @Test func everySnapshotCarriesMethodVersion() {
        #expect(Engine.methodVersion == 2)
        #expect(Engine.methodChanges.count == Engine.methodVersion)
        let report = evaluate(steady(with: [sprints()]))
        #expect(report.history.allSatisfy { $0.methodVersion == Engine.methodVersion })
    }

    /// Trend nur bei gleicher Methode und gleichen Faktor-Quellen: Vor 4 Wochen noch GPS-Spitze (erst 2 frühere Tests), jetzt
    /// der Sprinttest → kein Vergleich; vor 1 Woche schon derselbe Test → Vergleich. Andere Methodenversion → kein Vergleich.
    @Test func trendNeedsSameMethodAndSources() {
        let report = evaluate(steady(with: [sprints(latest: 7)]))
        let fourWeeksAgo = report.history[report.history.count - 5]
        #expect(report.current.factor(.speed)?.source != .proxy)
        #expect(fourWeeksAgo.factor(.speed)?.source == .proxy)
        #expect(report.current.score != nil && fourWeeksAgo.score != nil)
        #expect(report.current.sources != fourWeeksAgo.sources)
        #expect(report.change(weeks: 4) == nil)
        #expect(report.change(weeks: 1) == 0)
        #expect(evaluate(steady()).change(weeks: 4) == 0)

        let factor = PerformanceFactor(kind: .aerobic, value: 50, percentile: 60, weight: 1, historyWeeks: 40, provisional: false)
        let current = PerformanceSnapshot(date: now, factors: [factor], missing: [:], coverage: 1, score: 60, confidence: .good)
        let sameMethod = PerformanceSnapshot(date: date(7), factors: [factor], missing: [:], coverage: 1, score: 40, confidence: .good)
        let oldMethod = PerformanceSnapshot(date: date(7), factors: [factor], missing: [:], coverage: 1, score: 40, confidence: .good,
                                            methodVersion: Engine.methodVersion - 1)
        #expect(PerformanceReport(current: current, history: [sameMethod, current], stats: [:]).change(weeks: 1) == 20)
        #expect(PerformanceReport(current: current, history: [oldMethod, current], stats: [:]).change(weeks: 1) == nil)
    }

    /// Keine rückwirkende Umschreibung: Ein heute nachgetragener Test mit altem Datum ändert keine frühere Woche (gleich wie
    /// ohne ihn), nur die aktuelle nutzt ihn. Gegenprobe: am Testtag erfasst, nutzen ihn auch die Wochen seitdem.
    @Test func backdatedTestNeverRewritesEarlierWeeks() {
        let known = [(300, 4.50), (250, 4.45), (200, 4.40)].map { TestEvidence.Result(date: date($0.0), recorded: date($0.0), value: $0.1) }
        func inputs(recorded: Date) -> PerformanceInputs {
            steady(with: [TestEvidence(type: .sprint30, method: .timingGates, protocolVersion: PerformanceTestType.sprint30.protocolVersion,
                                       results: known + [TestEvidence.Result(date: date(40), recorded: recorded, value: 4.20)])])
        }
        let before = evaluate(steady())
        let backdated = evaluate(inputs(recorded: now))
        #expect(Array(backdated.history.dropLast()) == Array(before.history.dropLast()))
        #expect(backdated.stats == before.stats)
        #expect(before.current.factor(.speed)?.source == .proxy)
        #expect(backdated.current.factor(.speed)?.source
                == .test(type: .sprint30, method: .timingGates, version: PerformanceTestType.sprint30.protocolVersion, date: date(40)))

        let onTime = evaluate(inputs(recorded: date(40)))
        #expect(onTime.history[onTime.history.count - 2].factor(.speed)?.source != .proxy)
    }

    /// Fehlende oder unbrauchbare Testdaten lassen den Index exakt wie in Phase 8 (nur Proxys): keine Tests, leere Reihe, zu
    /// wenige frühere, zu alt für den ganzen Verlauf, erst künftig erfasst, ungültige Werte, IR2 und Submax.
    @Test func unusableTestsLeaveIndexUnchanged() {
        let phase8 = evaluate(steady())
        #expect(phase8.current.sources == PerformanceFactorKind.allCases.map { "\($0.rawValue):proxy" }.sorted())
        let future = now.addingTimeInterval(3600)
        let unusable = [
            TestEvidence(type: .sprint30, method: .timingGates, protocolVersion: 1, results: []),
            evidence(.sprint30, [(150, 4.45), (100, 4.40), (10, 4.20)]),
            evidence(.sprint30, [(600, 4.50), (550, 4.45), (500, 4.40), (460, 4.20)]),
            TestEvidence(type: .sprint30, method: .timingGates, protocolVersion: 1,
                         results: [(200, 4.50), (150, 4.45), (100, 4.40), (10, 4.20)].map {
                             TestEvidence.Result(date: date($0.0), recorded: future, value: $0.1)
                         }),
            evidence(.sprint30, [(200, .nan), (150, .infinity), (100, .nan), (10, 4.20)]),
            evidence(.yoyoIR2, [(200, 400), (150, 440), (100, 480), (10, 640)]),
            evidence(.submaxRun, [(200, 168), (150, 165), (100, 162), (10, 150)]),
        ]
        #expect(evaluate(steady(with: [])) == phase8)
        #expect(evaluate(steady(with: unusable)) == phase8)
    }
}

// MARK: - Bekannte Fehler (Prove-It, Stand Phase 9 – schlagen fehl, bis behoben)

struct PerformanceIntelligenceKnownIssueTests {
    /// Erklärung eines Testfaktors: Er wird gegen die früheren Tests der Reihe verglichen (`comparisonTitle`: „3 frühere Tests“),
    /// die Einflüsse behaupten aber „höher als in 100 % deiner Vergleichswochen“ (`PerformanceIntelligence.explanation`,
    /// `influences` – Text aus Phase 8, kennt keine Testquelle).
    @Test func explanationOfTestFactorNamesEarlierTests() throws {
        let current = evaluate(steady(with: [sprints()])).current
        let speed = try #require(current.factor(.speed))
        let line = try #require(Engine.explanation(current).influences.first { $0.hasPrefix(speed.kind.title) })
        #expect(!line.contains("Vergleichswochen"), "\(line)")
    }
}
