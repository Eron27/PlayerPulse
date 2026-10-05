import Foundation
import Testing
@testable import PlayerPulse

// Phase 9 (E40): Standardisierte Leistungstests – Modell (`PerformanceTest`, `TestSeries`), Qualitätslabel, Submax-Auswertung
// und -Takt (Shared), Eingabehilfe und eigener Speicher (`performanceTests.json`) samt Watch-Import. Reihe = Test +
// Protokollversion + Messmethode. Schwellen kommen, wo möglich, aus dem Code: Die Tests prüfen Regeln, nicht Designzahlen –
// die festgelegten Werte stehen gebündelt in `meaningfulChangePerTestAndMethod`.

private let now = Date(timeIntervalSinceReferenceDate: 815_000_000)
private let day: TimeInterval = 86400

private func date(_ daysAgo: Double) -> Date { now.addingTimeInterval(-daysAgo * day) }

private func isClose(_ value: Double?, _ expected: Double) -> Bool { value.map { abs($0 - expected) < 1e-9 } ?? false }

private extension Collection {
    var only: Element? { count == 1 ? first : nil }
}

/// 30-m-Sprint mit den Zeiten je Versuch, erfasst am Testtag.
private func sprint(_ attempts: [Double], daysAgo: Double = 0, method: TestMethod = .timingGates) -> PerformanceTest {
    var test = PerformanceTest(type: .sprint30, date: date(daysAgo), method: method, recordedAt: date(daysAgo))
    test.attempts = attempts
    return test
}

/// Abgeschlossener Test mit Hauptergebnis `value`, ohne Angabe mit der standardisierten Methode des Tests:
/// Sprint mit 2 gültigen Versuchen (Bestzeit = value), Submax mit HF-Erholung.
private func measured(_ type: PerformanceTestType, _ value: Double, daysAgo: Double = 0, method: TestMethod? = nil) -> PerformanceTest {
    var test = PerformanceTest(type: type, date: date(daysAgo), method: method ?? type.methods[0], recordedAt: date(daysAgo))
    switch type {
    case .sprint30: test.attempts = [value + 0.1, value]
    case .submaxRun:
        test.exerciseHR = value
        test.recoveryDrop = 30
    case .yoyoIR1, .yoyoIR2: test.distance = value
    }
    return test
}

// MARK: - 30-m-Sprint

struct SprintTestResultTests {
    /// Drei gültige Versuche: Bestzeit = schnellster, typischer Versuch = Median, Ø-Tempo = 30 m ÷ Bestzeit.
    @Test func bestTimeMedianAndMeanSpeed() {
        let test = sprint([4.52, 4.38, 4.45])
        #expect(test.validAttempts == [4.52, 4.38, 4.45]) // Reihenfolge wie gelaufen
        #expect(test.result == 4.38)
        #expect(test.typicalAttempt == 4.45)
        #expect(isClose(test.meanSpeed, PerformanceTest.sprintDistance / 4.38))
        #expect(test.isComparable && test.incompleteReason == nil)
    }

    /// Gerade Anzahl: Mittel der beiden mittleren Versuche – bei zweien also ihr Mittelwert.
    @Test func typicalAttemptOfEvenCount() {
        #expect(isClose(sprint([4.50, 4.40]).typicalAttempt, 4.45))
        #expect(isClose(sprint([4.6, 4.4, 4.5, 4.3]).typicalAttempt, 4.45))
    }

    /// Tippfehler außerhalb 3,5–8 s zählen nicht – weder als Bestzeit noch im Median; die Grenzen selbst zählen.
    @Test func implausibleAttemptsDoNotCount() {
        let test = sprint([3.2, 4.40, 9.1, 4.50])
        #expect(test.validAttempts == [4.40, 4.50])
        #expect(test.result == 4.40) // nicht 3,2
        #expect(isClose(test.typicalAttempt, 4.45))
        #expect(test.isComparable)
        #expect(test.quality.level == .standardized)
        #expect(test.quality.reasons.contains { $0.contains("außerhalb") })

        let range = PerformanceTest.attemptRange
        #expect(sprint([range.lowerBound, range.upperBound]).validAttempts.count == 2)
        #expect(sprint([range.lowerBound - 0.01, range.upperBound + 0.01, .nan, .infinity, -4.4]).validAttempts.isEmpty)
    }

    /// Unter 2 gültigen Versuchen sichtbar, aber nicht vergleichbar – mit Grund; ganz ohne gültigen Versuch kein Ergebnis
    /// (nichts geschätzt, auch kein Tempo).
    @Test func fewerThanTwoValidAttemptsAreNotComparable() throws {
        let one = sprint([4.40, 2.0])
        #expect(one.result == 4.40)
        #expect(!one.isComparable && one.incompleteReason != nil)
        let series = try #require(TestSeries.make([one, measured(.sprint30, 4.5, daysAgo: 7)]).only)
        #expect(series.tests.count == 1)

        for attempts in [[], [2.0, 9.0]] {
            let none = sprint(attempts)
            #expect(none.result == nil && none.typicalAttempt == nil && none.meanSpeed == nil)
            #expect(!none.isComparable && none.incompleteReason != nil)
            #expect(none.incompleteReason != one.incompleteReason)
        }
    }

    /// Keine GPS-Zeit: Sprintzeiten werden nur eingetragen (keine automatische Methode), Ø-Tempo gibt es nur aus einer
    /// eingetragenen Bestzeit und für andere Tests nie. Eine „Watch-Messung“ wäre nie standardisiert.
    @Test func sprintTimeNeverComesFromGPS() {
        #expect(PerformanceTestType.sprint30.methods.allSatisfy { !$0.isAutomatic })
        #expect(PerformanceTest(type: .sprint30).meanSpeed == nil)
        #expect(sprint([4.2, 4.3], method: .appleWatch).quality.level == .manual)
        for type in PerformanceTestType.allCases where type != .sprint30 {
            #expect(measured(type, type == .submaxRun ? 160 : 1200).meanSpeed == nil, "\(type)")
        }
        #expect(PerformanceTestType.sprint30.explanation.limitations.contains { $0.contains("GPS") })
    }
}

// MARK: - Reihen, Bestwerte, Verlauf

struct TestSeriesTests {
    /// Bestwert in Testrichtung: Sprint die niedrigste Zeit, Yo-Yo die größte Distanz, Submax die niedrigste Belastungs-HF.
    @Test func personalBestFollowsDirection() throws {
        let cases: [(type: PerformanceTestType, values: [Double], best: Double)] = [
            (.sprint30, [4.40, 4.31, 4.35], 4.31), (.yoyoIR1, [1200, 1480, 1360], 1480),
            (.yoyoIR2, [480, 440, 520], 520), (.submaxRun, [165, 158, 161], 158),
        ]
        for (type, values, best) in cases {
            let tests = values.enumerated().map { measured(type, $0.element, daysAgo: Double(30 * (values.count - $0.offset))) }
            let series = try #require(TestSeries.make(tests).only)
            #expect(series.tests.compactMap(\.result) == values, "\(type): ältester zuerst")
            #expect(series.best?.result == best, "\(type)")
        }
        #expect(PerformanceTestType.allCases.filter(\.higherIsBetter) == [.yoyoIR1, .yoyoIR2])
    }

    /// Bestwerte gelten je Reihe: Eine (schnellere) Handzeit ist nie die Bestzeit der Lichtschranken-Reihe; abgebrochene
    /// oder nicht vergleichbare Tests sind nie Bestwert.
    @Test func personalBestPerSeriesOnly() {
        let gates = [measured(.sprint30, 4.40, daysAgo: 60), measured(.sprint30, 4.35, daysAgo: 30)]
        let hand = [measured(.sprint30, 4.05, daysAgo: 50, method: .handTimed), measured(.sprint30, 4.10, daysAgo: 20, method: .handTimed)]
        var aborted = measured(.sprint30, 3.90, daysAgo: 10)
        aborted.completed = false
        let single = sprint([3.95], daysAgo: 5)
        let all = TestSeries.make(gates + hand + [aborted, single])
        #expect(all.count == 2)
        #expect(all.first { $0.method == .timingGates }?.best?.result == 4.35)
        #expect(all.first { $0.method == .handTimed }?.best?.result == 4.05)
    }

    /// Lichtschranke, Hand und andere Messung bilden getrennte Reihen, jede nur mit ihrer Methode; IR1 und IR2 ebenso.
    /// Die Reihe mit dem jüngsten Test steht vorn.
    @Test func methodsNeverShareASeries() {
        let tests = [TestMethod.timingGates, .handTimed, .other].enumerated().flatMap { index, method in
            [measured(.sprint30, 4.4, daysAgo: 30, method: method), measured(.sprint30, 4.3, daysAgo: Double(index), method: method)]
        }
        let series = TestSeries.make(tests)
        #expect(series.map(\.method) == [.timingGates, .handTimed, .other])
        #expect(Set(series.map(\.id)).count == 3)
        for entry in series {
            #expect(entry.tests.count == 2)
            #expect(entry.tests.allSatisfy { $0.method == entry.method && $0.seriesKey == entry.id })
        }
        #expect(TestSeries.make([measured(.yoyoIR1, 1200), measured(.yoyoIR2, 600)]).count == 2)
    }

    /// Protokollversionen nie in einer Reihe: v1 und v2 getrennt; eine ältere Version bildet ihre eigene Reihe, ist nur
    /// eingeschränkt vergleichbar und zählt weder als Bestwert noch als Referenz der aktuellen Reihe.
    @Test func protocolVersionsNeverShareASeries() throws {
        var v2 = measured(.submaxRun, 150)
        v2.protocolVersion = 2
        let v1 = measured(.submaxRun, 160, daysAgo: 30)
        #expect(v1.seriesKey != v2.seriesKey)
        #expect(TestSeries.make([v1, v2]).map(\.protocolVersion).sorted() == [1, 2])

        let current = PerformanceTestType.sprint30.protocolVersion
        var older = measured(.sprint30, 4.20, daysAgo: 90)
        older.protocolVersion = current - 1
        let recent = [measured(.sprint30, 4.40, daysAgo: 30), measured(.sprint30, 4.35)]
        let series = TestSeries.make([older] + recent)
        #expect(series.count == 2)
        let main = try #require(series.first { $0.protocolVersion == current })
        #expect(main.tests.map(\.id) == recent.map(\.id))
        #expect(main.best?.result == 4.35) // die schnellere Zeit des alten Protokolls zählt nicht
        #expect(main.longTerm?.reference.id == recent[0].id)
        #expect(older.quality.level == .limited)
        #expect(older.quality.reasons.contains { $0.contains("v\(older.protocolVersion)") })
    }

    /// Unvollständig oder ohne gültiges Ergebnis: nie in einer Reihe, nie Bestwert oder Vergleich – aber immer mit Grund.
    @Test func incompleteTestsStayOutOfComparison() throws {
        let earlier = measured(.yoyoIR1, 1200, daysAgo: 60), latest = measured(.yoyoIR1, 1280, daysAgo: 30)
        var aborted = measured(.yoyoIR1, 2000, daysAgo: 1)
        aborted.completed = false
        let empty = PerformanceTest(type: .yoyoIR1, date: date(2), recordedAt: date(2))
        let typo = measured(.yoyoIR1, 20, daysAgo: 3) // außerhalb 40–5000 m
        let series = try #require(TestSeries.make([earlier, latest, aborted, empty, typo]).only)
        #expect(series.tests.map(\.id) == [earlier.id, latest.id])
        #expect(series.best?.id == latest.id && series.latest?.id == latest.id)
        #expect(series.previous?.reference.id == earlier.id)
        for test in [aborted, empty, typo] {
            #expect(!test.isComparable && test.incompleteReason != nil)
        }
        #expect(empty.result == nil && typo.result == nil)
        #expect(aborted.incompleteReason != empty.incompleteReason)
    }

    /// Grund und Vergleichbarkeit passen immer zusammen: Genau die nicht vergleichbaren Tests haben einen Grund.
    @Test func incompleteReasonExplainsExactlyTheNonComparable() {
        var tests: [PerformanceTest] = []
        for method in [TestMethod.timingGates, .appleWatch, .other] {
            for completed in [true, false] {
                for attempts in [[], [4.4], [4.4, 4.5], [2.0, 4.4]] as [[Double]] {
                    var test = sprint(attempts, method: method)
                    test.completed = completed
                    tests.append(test)
                }
                for value in [nil, 20, 160, 1200] as [Double?] {
                    for type in [PerformanceTestType.submaxRun, .yoyoIR1] {
                        var test = PerformanceTest(type: type, method: method)
                        test.exerciseHR = value
                        test.distance = value
                        test.completed = completed
                        tests.append(test)
                    }
                }
            }
        }
        for test in tests {
            #expect((test.incompleteReason == nil) == test.isComparable, "\(test.type) \(test.method) \(test.completed) \(test.attempts)")
        }
    }

    /// 30/90 Tage: Referenz ist der jüngste Test, der mindestens 30 (90) und höchstens 60 (180) Tage vor dem letzten liegt;
    /// „vorheriger“ = der Test davor, „langfristig“ = der erste der Reihe. Veränderung = neu − alt.
    @Test func changeWindowsPreviousAndLongTerm() throws {
        let tests = [200.0, 100, 65, 35, 29, 0].map { measured(.yoyoIR1, 1200 - $0, daysAgo: $0) }
        let series = try #require(TestSeries.make(tests).only)
        func daysBack(_ change: TestSeries.Change?) -> Double? { change.map { now.timeIntervalSince($0.reference.date) / day } }
        #expect(daysBack(series.change(days: 30)) == 35)
        #expect(daysBack(series.change(days: 90)) == 100)
        #expect(daysBack(series.previous) == 29)
        #expect(daysBack(series.longTerm) == 200)
        #expect(series.change(days: 30)?.delta == 35)
        #expect(series.longTerm?.delta == 200)
    }

    /// Fenstergrenzen gehören dazu (genau 30 und genau 60 Tage); mehrere im Fenster → der jüngste; ohne Test im Fenster kein
    /// Vergleich – nie gegen beliebig alte Tests. Ein einzelner Test hat keinen Vergleich.
    @Test func changeWindowBoundaries() throws {
        for edge in [30.0, 60] {
            let series = try #require(TestSeries.make([measured(.yoyoIR1, 1000, daysAgo: edge), measured(.yoyoIR1, 1100)]).only)
            #expect(series.change(days: 30)?.reference.date == date(edge), "\(edge) Tage")
        }
        let several = try #require(TestSeries.make([59.0, 45, 31, 0].map { measured(.yoyoIR1, 1000 + $0, daysAgo: $0) }).only)
        #expect(several.change(days: 30)?.reference.date == date(31))

        let gap = try #require(TestSeries.make([61.0, 29, 0].map { measured(.yoyoIR1, 1000 + $0, daysAgo: $0) }).only)
        #expect(gap.change(days: 30) == nil && gap.change(days: 90) == nil)
        #expect(gap.previous != nil && gap.longTerm != nil)

        let single = try #require(TestSeries.make([measured(.yoyoIR1, 1000)]).only)
        #expect(single.previous == nil && single.longTerm == nil && single.change(days: 30) == nil && single.change(days: 90) == nil)
    }

    /// Bewertung über die kleinste echte Veränderung des Tests und seiner Methode (bezogen auf den alten Wert): darunter
    /// gleich, darüber in Testrichtung besser bzw. schlechter.
    @Test func assessmentUsesMeaningfulChange() throws {
        let cases: [(type: PerformanceTestType, method: TestMethod, old: Double)] = [
            (.sprint30, .timingGates, 4.40), (.sprint30, .handTimed, 4.40), (.sprint30, .other, 4.40),
            (.submaxRun, .appleWatch, 160), (.yoyoIR1, .officialAudio, 1200), (.yoyoIR2, .officialAudio, 600),
        ]
        let steps: [(share: Double, assessment: TestSeries.Assessment)] = [(0.5, .same), (-0.5, .same), (1.5, .better), (-1.5, .worse)]
        for (type, method, old) in cases {
            let threshold = type.meaningfulChange(at: old, method: method)
            for (share, assessment) in steps {
                let new = old + (type.higherIsBetter ? 1 : -1) * share * threshold
                let series = try #require(TestSeries.make([measured(type, old, daysAgo: 30, method: method), measured(type, new, method: method)]).only)
                let change = try #require(series.previous)
                #expect(change.assessment == assessment, "\(type) \(method): \(old) → \(new)")
                #expect(isClose(change.delta, new - old))
            }
        }
    }

    /// Dieselbe Verbesserung ist mit Lichtschranke echt und mit Handstoppung Messrauschen – jede Reihe mit ihrer Schwelle.
    @Test func sameImprovementDependsOnMethod() throws {
        let gates = PerformanceTestType.sprint30.meaningfulChange(at: 4.4, method: .timingGates)
        let hand = PerformanceTestType.sprint30.meaningfulChange(at: 4.4, method: .handTimed)
        #expect(gates < hand)
        let faster = 4.4 - (gates + hand) / 2
        for (method, assessment) in [(TestMethod.timingGates, TestSeries.Assessment.better), (.handTimed, .same)] {
            let series = try #require(TestSeries.make([measured(.sprint30, 4.4, daysAgo: 30, method: method),
                                                       measured(.sprint30, faster, method: method)]).only)
            #expect(series.previous?.assessment == assessment, "\(method)")
        }
    }

    /// Festgelegte Nachweisgrenzen (E40, ≈ 1,8 × typischer Fehler): Sprint 0,08 s mit Lichtschranke, 0,35 s mit Hand oder
    /// anderer Messung (absolut), Belastungs-HF 3 %, Yo-Yo IR1 10 %, IR2 15 %.
    @Test func meaningfulChangePerTestAndMethod() {
        let sprint = PerformanceTestType.sprint30
        #expect(sprint.meaningfulChange(at: 4.4, method: .timingGates) == 0.08)
        #expect(sprint.meaningfulChange(at: 4.4, method: .handTimed) == 0.35)
        #expect(sprint.meaningfulChange(at: 6.0, method: .other) == 0.35) // absolut, nicht relativ zur Zeit
        #expect(isClose(PerformanceTestType.submaxRun.meaningfulChange(at: 160, method: .appleWatch), 4.8))
        #expect(isClose(PerformanceTestType.yoyoIR1.meaningfulChange(at: 1200, method: .officialAudio), 120))
        #expect(isClose(PerformanceTestType.yoyoIR2.meaningfulChange(at: 600, method: .officialAudio), 90))
    }

    /// „Im Bereich der Messgenauigkeit“ für jeden Test; Sprint/Yo-Yo „verbessert“/„verschlechtert“, Submax neutral nach
    /// Richtung („niedriger …“/„höher …“) – eine niedrigere HF ist kein sicherer Fortschritt.
    @Test func assessmentTitles() {
        for type in PerformanceTestType.allCases {
            #expect(TestSeries.Assessment.same.title(for: type) == "im Bereich der Messgenauigkeit")
        }
        for type in [PerformanceTestType.sprint30, .yoyoIR1, .yoyoIR2] {
            #expect(TestSeries.Assessment.better.title(for: type) == "verbessert")
            #expect(TestSeries.Assessment.worse.title(for: type) == "verschlechtert")
        }
        #expect(TestSeries.Assessment.better.title(for: .submaxRun).hasPrefix("niedriger"))
        #expect(TestSeries.Assessment.worse.title(for: .submaxRun).hasPrefix("höher"))
    }

    /// Texte passen zur Rechnung: Die Erklärung je Test nennt genau die Schwellen, mit denen bewertet wird, und die Sitzdauer.
    @Test func explanationNamesThresholds() {
        func german(_ value: Double) -> String {
            value.formatted(.number.precision(.fractionLength(2)).locale(Locale(identifier: "de_DE")))
        }
        let sprintText = PerformanceTestType.sprint30.explanation.fluctuation
        for method in [TestMethod.timingGates, .handTimed] {
            let threshold = PerformanceTestType.sprint30.meaningfulChange(at: 4.4, method: method)
            #expect(sprintText.contains("\(german(threshold)) s"), "\(method)")
        }
        for type in [PerformanceTestType.submaxRun, .yoyoIR1, .yoyoIR2] {
            let percent = Int(type.meaningfulChange(at: 100, method: type.methods[0]).rounded())
            #expect(type.explanation.fluctuation.contains("über \(percent) %"), "\(type)")
        }
        #expect(PerformanceTestType.submaxRun.explanation.calculation.contains("\(Int(SubmaxProtocol.recovery)) s"))
    }
}

// MARK: - Qualitätslabel

struct TestQualityTests {
    /// Die Methode bestimmt das Label: Lichtschranke, Watch-geführt und offizielles Audio standardisiert; Hand eingeschränkt;
    /// andere oder unpassende Methode manuell – immer mit mindestens einem Grund.
    @Test func methodSetsLabel() {
        let cases: [(test: PerformanceTest, level: TestQuality.Level)] = [
            (measured(.sprint30, 4.4, method: .timingGates), .standardized),
            (measured(.sprint30, 4.4, method: .handTimed), .limited),
            (measured(.sprint30, 4.4, method: .other), .manual),
            (measured(.submaxRun, 160, method: .appleWatch), .standardized),
            (measured(.submaxRun, 160, method: .other), .manual),
            (measured(.yoyoIR1, 1200, method: .officialAudio), .standardized),
            (measured(.yoyoIR1, 1200, method: .other), .manual),
            (measured(.yoyoIR2, 600, method: .officialAudio), .standardized),
            (measured(.yoyoIR1, 1200, method: .timingGates), .manual), // Methode gehört nicht zum Test
        ]
        for (test, level) in cases {
            #expect(test.quality.level == level, "\(test.type) \(test.method)")
            #expect(!test.quality.reasons.isEmpty, "\(test.type) \(test.method)")
        }
        #expect(measured(.sprint30, 4.4, method: .handTimed).quality.reasons.contains { $0.contains("Handstoppung") })
    }

    /// Gegen- und Rückenwind (nur beim Sprint) und „nicht ausgeruht“ begrenzen auf „eingeschränkt“ – mit Grund; windstill,
    /// Seitenwind und ausgeruht/unbekannt nicht. Begrenzungen heben nie an und senken nie unter „manuell“.
    @Test func conditionsLimitQuality() {
        for wind in TestWind.allCases {
            var test = measured(.sprint30, 4.4)
            test.wind = wind
            let limits = wind == .headwind || wind == .tailwind
            #expect(test.quality.level == (limits ? .limited : .standardized), "\(wind)")
            #expect(test.quality.reasons.contains { $0.contains(wind.title) } == limits, "\(wind)")
        }
        var yoyo = measured(.yoyoIR1, 1200)
        yoyo.wind = .headwind
        #expect(yoyo.quality.level == .standardized)
        for rested in [true, false, nil] as [Bool?] {
            var test = measured(.yoyoIR1, 1200)
            test.rested = rested
            #expect(test.quality.level == (rested == false ? .limited : .standardized), "\(String(describing: rested))")
        }
        var everything = measured(.sprint30, 4.4, method: .handTimed)
        everything.wind = .tailwind
        everything.rested = false
        #expect(everything.quality.level == .limited && everything.quality.reasons.count >= 3)
        var manual = measured(.sprint30, 4.4, method: .other)
        manual.wind = .headwind
        manual.rested = false
        #expect(manual.quality.level == .manual)
    }

    /// Submax der Watch ohne gültige HF-Erholung (keine Werte beim Sitzen): nur die Belastungs-HF → eingeschränkt.
    @Test func submaxWithoutRecoveryIsLimited() {
        var test = measured(.submaxRun, 160)
        #expect(test.validRecoveryDrop == 30 && test.quality.level == .standardized)
        for drop in [nil, -5, 150] as [Double?] {
            test.recoveryDrop = drop
            #expect(test.validRecoveryDrop == nil, "\(String(describing: drop))")
            #expect(test.quality.level == .limited, "\(String(describing: drop))")
            #expect(test.isComparable) // Belastungs-HF bleibt vergleichbar
        }
    }

    /// Neu eingetragen: aktuelle Protokollversion, erste nicht-automatische Methode (Submax manuell → „andere“; die Watch-Messung
    /// kommt nur über den Import), nichts vorausgefüllt.
    @Test func newTestDefaultsToFirstManualMethod() {
        #expect(PerformanceTest(type: .sprint30).method == .timingGates)
        #expect(PerformanceTest(type: .yoyoIR1).method == .officialAudio)
        #expect(PerformanceTest(type: .yoyoIR2).method == .officialAudio)
        #expect(PerformanceTest(type: .submaxRun).method == .other)
        for type in PerformanceTestType.allCases {
            let new = PerformanceTest(type: type)
            #expect(new.protocolVersion == type.protocolVersion && new.completed, "\(type)")
            #expect(new.result == nil && !new.isComparable && new.attempts.isEmpty && new.workoutID == nil, "\(type)")
            #expect(type.methods.contains(new.method) && !new.method.isAutomatic, "\(type)")
        }
    }
}

// MARK: - Eingabe

@MainActor
struct TestFormInputTests {
    /// Zahlen wie getippt: Komma oder Punkt, Leerzeichen am Rand; leer oder unlesbar → nil (nie 0).
    @Test func numberAcceptsCommaAndPoint() {
        #expect(TestForm.number("4,38") == 4.38)
        #expect(TestForm.number("4.38") == 4.38)
        #expect(TestForm.number(" 4,38 ") == 4.38)
        #expect(TestForm.number("1480") == 1480)
        for text in ["", " ", "abc", "4,3,8", "4,38 s", "inf", "nan"] {
            #expect(TestForm.number(text) == nil, "„\(text)“")
        }
    }
}

// MARK: - Submax-Lauf: Auswertung

/// HF-Wert `seconds` nach Laufende eines Submax-Workouts, das um `now` begann (negativ = während des Laufs).
private func afterRunEnd(_ seconds: Double, _ bpm: Double) -> (date: Date, bpm: Double) {
    (now.addingTimeInterval(SubmaxProtocol.countdown + SubmaxProtocol.run + seconds), bpm)
}

private func analyze(_ samples: [(date: Date, bpm: Double)]) -> SubmaxResult? {
    SubmaxAnalysis.analyze(samples: samples, start: now)
}

/// 6 Werte à 160 bpm in der letzten Laufminute.
private let lastMinute = [-50.0, -40, -30, -20, -10, -5].map { afterRunEnd($0, 160) }

struct SubmaxAnalysisTests {
    /// Belastungs-HF = Ø genau der letzten 60 s vor Laufende: Fensterbeginn gehört dazu, das Laufende nicht (das ist Erholung).
    @Test func exerciseWindowIsExactlyTheLastMinute() throws {
        let window = SubmaxProtocol.exerciseWindow
        let inside = [-window, -48, -36, -24, -12, -0.001].map { afterRunEnd($0, 150) }
        let outside = [afterRunEnd(-window - 0.001, 220), afterRunEnd(0, 220), afterRunEnd(-200, 90)]
        let result = try #require(analyze(inside + outside))
        #expect(result.exerciseHR == 150)
        #expect(result.samples == inside.count)
    }

    /// Unter 6 Werten keine Belastungs-HF (nil, nie geschätzt); ungültige Werte zählen weder im Mittel noch zur Mindestzahl;
    /// die Grenzen 30 und 230 bpm sind gültig.
    @Test func needsSixValidValues() throws {
        let five = lastMinute.prefix(SubmaxAnalysis.minimumSamples - 1).map { (date: $0.date, bpm: 150.0) }
        let invalid = ([0, 29.9, 230.1, 400, .nan, .infinity] as [Double]).map { afterRunEnd(-2, $0) }
        #expect(analyze([]) == nil)
        #expect(analyze(five) == nil)
        #expect(analyze(five + invalid) == nil)
        let result = try #require(analyze(five + invalid + [afterRunEnd(-1, 156)]))
        #expect(result.samples == SubmaxAnalysis.minimumSamples)
        #expect(result.exerciseHR == 151)

        let bounds = SubmaxAnalysis.validBPM
        let edges = try #require(analyze(five.map { (date: $0.date, bpm: bounds.lowerBound) } + [afterRunEnd(-1, bounds.upperBound)]))
        #expect(edges.samples == SubmaxAnalysis.minimumSamples)
    }

    /// HF-Erholung = Belastungs-HF − Ø der gültigen Werte 55–65 s nach Laufende (Grenzen inklusive).
    @Test func recoveryDropFromItsWindow() throws {
        let window = SubmaxProtocol.recoveryWindow
        let recovery = [afterRunEnd(window.lowerBound, 128), afterRunEnd(window.upperBound, 132)]
        let outside = [afterRunEnd(window.lowerBound - 0.001, 60), afterRunEnd(window.upperBound + 0.001, 60),
                       afterRunEnd(30, 100), afterRunEnd(60, 0)]
        let result = try #require(analyze(lastMinute + recovery + outside))
        #expect(result.exerciseHR == 160)
        #expect(result.recoveryDrop == 30)
    }

    /// Fehlende Erholung (keine oder zu wenige gültige Werte im Fenster): HF-Erholung nil – nie 0; die Belastungs-HF bleibt.
    @Test func missingRecoveryIsNil() throws {
        let tooFew = (0..<(SubmaxProtocol.minimumRecoverySamples - 1)).map { afterRunEnd(56 + Double($0), 130) }
        for recovery in [[], tooFew, tooFew + [afterRunEnd(62, 300)]] {
            let result = try #require(analyze(lastMinute + recovery))
            #expect(result.exerciseHR == 160)
            #expect(result.recoveryDrop == nil)
        }
        let enough = (0..<SubmaxProtocol.minimumRecoverySamples).map { afterRunEnd(56 + Double($0), 130) }
        #expect(analyze(lastMinute + enough)?.recoveryDrop == 30)
    }
}

// MARK: - Submax-Lauf: Ablauf und Takt

struct SubmaxProtocolTests {
    private typealias Signal = SubmaxProtocol.Signal

    /// 9 km/h über 20 m → Wende alle 8 s; Gesamtdauer = Countdown + Lauf + Sitzen; das Erholungsfenster liegt vollständig im
    /// Sitzen (Aufstehen fällt nicht hinein); Protokoll-ID = Version.
    @Test func protocolIsConsistent() {
        #expect(SubmaxProtocol.beat == 8)
        #expect(SubmaxProtocol.total == SubmaxProtocol.countdown + SubmaxProtocol.run + SubmaxProtocol.recovery)
        #expect(SubmaxProtocol.recoveryWindow.upperBound < SubmaxProtocol.recovery)
        #expect(SubmaxProtocol.id == "submax.v\(SubmaxProtocol.version)")
        #expect(PerformanceTestType.submaxRun.protocolVersion == SubmaxProtocol.version)
    }

    /// Abschnitt je Zeitpunkt: Countdown, Lauf mit Strecke 1…38 (die letzte halb) und Restzeit, Sitzen, Ende.
    @Test func stageAtEachPhase() {
        let countdown = SubmaxProtocol.countdown, run = SubmaxProtocol.run, beat = SubmaxProtocol.beat
        let shuttles = Int((run / beat).rounded(.up))
        #expect(shuttles == 38)
        let cases: [(elapsed: TimeInterval, stage: SubmaxProtocol.Stage)] = [
            (0, .countdown(remaining: countdown)),
            (countdown - 0.5, .countdown(remaining: 0.5)),
            (countdown, .run(shuttle: 1, remaining: run)),
            (countdown + beat - 0.5, .run(shuttle: 1, remaining: run - beat + 0.5)),
            (countdown + beat, .run(shuttle: 2, remaining: run - beat)),
            (countdown + run - 0.5, .run(shuttle: shuttles, remaining: 0.5)),
            (countdown + run, .recovery(remaining: SubmaxProtocol.recovery)),
            (SubmaxProtocol.total - 0.5, .recovery(remaining: 0.5)),
            (SubmaxProtocol.total, .done),
            (10_000, .done),
        ]
        for (elapsed, stage) in cases {
            #expect(SubmaxProtocol.stage(at: elapsed) == stage, "\(elapsed) s")
        }
    }

    /// Ganzer Ablauf: 3-2-1, Start, jede Wende genau einmal (37 zwischen 38 Strecken), Laufende, Ende.
    @Test func fullSequence() {
        let turns = Int((SubmaxProtocol.run / SubmaxProtocol.beat).rounded(.up)) - 1
        let expected: [Signal] = Array(repeating: .countdownTick, count: 3) + [.runStart]
            + Array(repeating: .turn, count: turns) + [.runEnd, .finished]
        #expect(SubmaxProtocol.signals(after: -1, upTo: .infinity) == expected)
        #expect(turns == 37)
    }

    /// Zeitpunkte im Intervall (vorher, jetzt]: 3-2-1 in den letzten 3 s des Countdowns, Start danach, erste Wende 8 s später,
    /// Laufende bei 310 s, Ende bei 385 s (nach 75 s Sitzen); leeres oder rückwärts laufendes Intervall → nichts.
    @Test func signalTimes() {
        let countdown = SubmaxProtocol.countdown, beat = SubmaxProtocol.beat
        let runEnd = countdown + SubmaxProtocol.run, total = SubmaxProtocol.total
        #expect(runEnd == 310 && total == 385)
        let cases: [(after: TimeInterval, upTo: TimeInterval, signals: [Signal])] = [
            (0, countdown - 3.01, []),
            (countdown - 3.01, countdown - 3, [.countdownTick]),
            (countdown - 3, countdown - 0.01, [.countdownTick, .countdownTick]),
            (countdown - 0.01, countdown, [.runStart]),
            (countdown, countdown + beat - 0.01, []),
            (countdown + beat - 0.01, countdown + beat, [.turn]),
            (runEnd - 0.01, runEnd, [.runEnd]),
            (runEnd, total - 0.01, []),
            (total - 0.01, total, [.finished]),
            (total, total + 600, []),
            (20, 20, []),
            (30, 20, []),
        ]
        for (after, upTo, signals) in cases {
            #expect(SubmaxProtocol.signals(after: after, upTo: upTo) == signals, "(\(after), \(upTo)]")
        }
    }

    /// Timer-Ticks alle 0,2 s bzw. unregelmäßig mit stark verspäteten Ticks: Zusammen ergeben sie genau den ganzen Ablauf –
    /// nichts geht verloren, nichts kommt doppelt; ein verspäteter Tick holt die verpassten Wenden je genau einmal nach.
    @Test func ticksNeverLoseOrRepeatSignals() {
        let expected = SubmaxProtocol.signals(after: -1, upTo: .infinity)
        let regular = (0...2000).map { Double($0) * 0.2 }
        let irregular: [TimeInterval] = [0, 0.7, 6.95, 7, 7.05, 9.99, 17, 27, 27.1, 100, 300, 309.999, 310, 310.0001, 384, 400]
        for ticks in [regular, irregular] {
            var previous = 0.0, signals: [Signal] = []
            for tick in ticks {
                signals += SubmaxProtocol.signals(after: previous, upTo: tick)
                previous = tick
            }
            #expect(signals == expected)
        }
        #expect(SubmaxProtocol.signals(after: 17, upTo: 27) == [.turn, .turn])
        #expect(SubmaxProtocol.signals(after: 27, upTo: 27.2) == [])
    }
}

// MARK: - Speicher und Watch-Import

/// HF-Werte „in Apple Health“: liefert die Werte im angefragten Zeitraum, zählt Abfragen, kann scheitern oder während der
/// Abfrage etwas auslösen (Nutzer löscht parallel).
@MainActor
private final class HeartRateSource {
    var samples: [(date: Date, bpm: Double)] = []
    var failing = false
    var duringRead: (@MainActor () -> Void)?
    private(set) var reads: [(start: Date, end: Date)] = []

    func read(_ start: Date, _ end: Date) throws -> [(date: Date, bpm: Double)] {
        reads.append((start, end))
        duringRead?()
        if failing { throw CocoaError(.fileReadNoPermission) }
        return samples.filter { $0.date >= start && $0.date <= end }
    }
}

/// Submax-Workout der Watch: Metadaten wie von der Watch geschrieben, Dauer ohne Angabe = vollständiger Ablauf.
private func submaxWorkout(start: Date = now, duration: TimeInterval = SubmaxProtocol.total,
                           test: String? = SubmaxProtocol.id) -> Training {
    Training(id: UUID(), date: start, duration: duration, distance: 0, energy: 45, averageHR: 150, maxHR: 168,
             session: SessionMetadata(type: .individual, load: 15, test: test))
}

/// HF alle 5 s ab Workout-Beginn bis `end` s: 160 bpm bis Laufende, danach 130 bpm → Belastungs-HF 160, Erholung 30.
private func heartRates(from start: Date, through end: TimeInterval = SubmaxProtocol.total) -> [(date: Date, bpm: Double)] {
    let runEnd = SubmaxProtocol.countdown + SubmaxProtocol.run
    return stride(from: 0.0, through: end, by: 5).map { (start.addingTimeInterval($0), $0 < runEnd ? 160 : 130) }
}

/// Eine HF weniger als nötig in der letzten Laufminute (HF noch nicht vollständig synchronisiert).
private func tooFewHeartRates(from start: Date) -> [(date: Date, bpm: Double)] {
    let runEnd = SubmaxProtocol.countdown + SubmaxProtocol.run
    return (1..<SubmaxAnalysis.minimumSamples).map { (start.addingTimeInterval(runEnd - 10 * Double($0)), 160) }
}

/// Jeder Test bekommt ein eigenes, noch nicht angelegtes Verzeichnis – wie Application Support beim ersten Start.
@MainActor
final class PerformanceTestStoreTests {
    private let directory = FileManager.default.temporaryDirectory.appending(path: "PerformanceTestStoreTests-\(UUID().uuidString)")
    private var fileURL: URL { directory.appending(path: "performanceTests.json") }
    private let health = HeartRateSource()

    deinit {
        try? FileManager.default.removeItem(at: directory)
    }

    /// Neue Instanz = App-Neustart. `yielding`: Health antwortet erst nach einem Taskwechsel (parallele Importe).
    private func relaunch(yielding: Bool = false) -> PerformanceTestStore {
        PerformanceTestStore(fileURL: fileURL, heartRates: { [health] start, end in
            if yielding { await Task.yield() }
            return try health.read(start, end)
        })
    }

    private func write(_ json: String) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try Data(json.utf8).write(to: fileURL)
    }

    private func files() throws -> Set<String> {
        Set(try FileManager.default.contentsOfDirectory(atPath: directory.path))
    }

    private func setPermissions(_ permissions: Int, of url: URL? = nil) throws {
        try FileManager.default.setAttributes([.posixPermissions: permissions], ofItemAtPath: (url ?? fileURL).path)
    }

    // MARK: Speichern, Neustart, Löschen

    /// Keine Datei: keine Tests, nichts gemerkt – und es entsteht auch keine Datei.
    @Test func missingFileMeansEmpty() {
        let store = relaunch()
        #expect(store.tests.isEmpty && store.dismissedWorkouts.isEmpty)
        #expect(PerformanceTestType.allCases.allSatisfy { store.tests($0).isEmpty })
        store.flush()
        #expect(!FileManager.default.fileExists(atPath: fileURL.path))
    }

    /// Alle Felder überstehen Speichern und Neustart; je Art ältester zuerst; gleiche ID = bearbeiten.
    @Test func everyFieldSurvivesRelaunch() throws {
        var full = sprint([4.52, 2.0, 4.38], daysAgo: 3)
        full.surface = .artificialTurf
        full.wind = .crosswind
        full.temperature = -2
        full.rested = true
        full.note = "Nach dem Aufwärmen"
        full.completed = false
        full.workoutID = UUID()
        full.recordedAt = now
        var yoyo = measured(.yoyoIR1, 1480, daysAgo: 10)
        yoyo.level = "17.2"
        let submax = measured(.submaxRun, 158, daysAgo: 20), older = measured(.sprint30, 4.45, daysAgo: 30)
        let store = relaunch()
        for test in [full, yoyo, submax, older] { store.save(test) }

        let reloaded = relaunch()
        #expect(reloaded.tests == store.tests)
        #expect(reloaded.tests[full.id] == full)
        #expect(reloaded.tests(.sprint30).map(\.id) == [older.id, full.id])
        #expect(reloaded.tests(.yoyoIR1) == [yoyo])

        var edited = full
        edited.attempts = [4.40, 4.36]
        edited.completed = true
        reloaded.save(edited)
        let afterEdit = relaunch()
        #expect(afterEdit.tests.count == 4 && afterEdit.tests[full.id] == edited)
    }

    /// Unvollständige Tests bleiben gespeichert und sichtbar, zählen aber in keiner Reihe.
    @Test func incompleteTestsAreStoredButNotCompared() {
        var aborted = measured(.yoyoIR1, 2000, daysAgo: 1)
        aborted.completed = false
        let empty = PerformanceTest(type: .yoyoIR1, date: date(2), recordedAt: date(2))
        let valid = [measured(.yoyoIR1, 1200, daysAgo: 60), measured(.yoyoIR1, 1300, daysAgo: 30)]
        let store = relaunch()
        for test in valid + [aborted, empty] { store.save(test) }

        let stored = relaunch().tests(.yoyoIR1)
        #expect(Set(stored.map(\.id)) == Set((valid + [aborted, empty]).map(\.id)))
        let series = TestSeries.make(stored)
        #expect(series.count == 1 && series.first?.tests.map(\.id) == valid.map(\.id))
        #expect(series.first?.best?.result == 1300)
    }

    /// Gelöscht bleibt gelöscht – nach flush und nach Neustart. Unbekannte IDs ändern nichts; eingetragene Tests (ohne Workout)
    /// werden nicht als Watch-Workout gemerkt.
    @Test func deletedTestStaysDeleted() {
        let keep = measured(.sprint30, 4.4, daysAgo: 7), remove = measured(.sprint30, 4.3)
        let store = relaunch()
        store.save(keep)
        store.save(remove)
        store.delete(remove.id)
        store.delete(UUID())
        store.flush()
        #expect(store.tests == [keep.id: keep])
        #expect(relaunch().tests == [keep.id: keep])
        #expect(store.dismissedWorkouts.isEmpty)
    }

    /// Bearbeiten und Löschen, während die Datei gesperrt ist (Schreiben scheitert): Die Datei hat noch die alten Fassungen –
    /// nach dem Entsperren gewinnt beim flush die neuere Fassung im Speicher, und der gelöschte Test kommt nicht zurück.
    @Test func changesWhileLockedSurviveUnlock() throws {
        let keep = measured(.sprint30, 4.4, daysAgo: 7), remove = measured(.sprint30, 4.3)
        let store = relaunch()
        store.save(keep)
        store.save(remove)

        try setPermissions(0o000)
        try setPermissions(0o500, of: directory)
        defer {
            try? setPermissions(0o755, of: directory)
            try? setPermissions(0o644)
        }
        var edited = keep
        edited.attempts = [4.31, 4.36]
        edited.note = "korrigiert"
        store.save(edited)
        store.delete(remove.id)
        store.flush() // noch gesperrt
        try setPermissions(0o755, of: directory)
        try setPermissions(0o644)
        #expect(relaunch().tests == [keep.id: keep, remove.id: remove]) // noch nicht auf der Platte

        store.flush()
        #expect(store.tests == [keep.id: edited])
        #expect(relaunch().tests == [keep.id: edited])
    }

    // MARK: Datei-Robustheit

    /// Tolerant lesen: Unbekannte Felder stören nicht, fehlende optionale Felder bekommen Standardwerte, ungültige Einzelwerte
    /// werden nil bzw. fallen aus der Liste, kaputte Einträge fallen einzeln weg – nie die ganze Datei, nichts beiseitegelegt.
    @Test func brokenEntriesAreDroppedIndividually() throws {
        let sprintID = UUID(), yoyoID = UUID(), submaxID = UUID(), workout = UUID()
        try write(#"""
        {"tests":[
          {"id":"\#(sprintID)","type":"sprint30","date":815000000,"protocolVersion":1,"method":"timingGates",
           "attempts":[4.41,"4,38",null,4.52],"recordedAt":815000100,"future":{"neu":true}},
          {"id":"\#(yoyoID)","type":"yoyoIR1","date":814000000,"method":"officialAudio","distance":1480},
          {"id":"\#(submaxID)","type":"submaxRun","date":813000000,"method":"appleWatch","exerciseHR":161,
           "wind":"orkan","rested":"ja","temperature":21.5,"workoutID":"kaputt","surface":"mond"},
          {"id":"\#(UUID())","type":"beepTest","date":814000000,"method":"other"},
          {"id":"kaputt","type":"sprint30","date":814000000,"method":"timingGates"},
          {"type":"sprint30","date":814000000,"method":"timingGates"},
          {"id":"\#(UUID())","type":"sprint30","date":"gestern","method":"timingGates"},
          {"id":"\#(UUID())","type":"sprint30","date":814000000},
          "kein Test", 42, null
        ],
        "dismissedWorkouts":["\#(workout)","kaputt",7],
        "neuesFeld":[1,2,3]}
        """#)
        let store = relaunch()
        #expect(Set(store.tests.keys) == [sprintID, yoyoID, submaxID])
        let sprint = try #require(store.tests[sprintID])
        #expect(sprint.attempts == [4.41, 4.52])
        #expect(sprint.recordedAt == Date(timeIntervalSinceReferenceDate: 815_000_100))
        let yoyo = try #require(store.tests[yoyoID])
        #expect(yoyo.protocolVersion == 1 && yoyo.completed && yoyo.attempts.isEmpty && yoyo.result == 1480)
        let submax = try #require(store.tests[submaxID])
        #expect(submax.exerciseHR == 161)
        #expect(submax.wind == nil && submax.rested == nil && submax.temperature == nil)
        #expect(submax.workoutID == nil && submax.surface == nil)
        #expect(store.dismissedWorkouts == [workout])
        #expect(try files() == ["performanceTests.json"])
    }

    /// Alte Datei ohne `recordedAt` (und ohne Version, Status, Versuche, gemerkte Workouts): erfasst = Testdatum, v1,
    /// vollständig – so zählt der Test im Index ab seinem Datum wie bisher.
    @Test func oldFileWithoutRecordedAt() throws {
        let id = UUID()
        try write(#"{"tests":[{"id":"\#(id)","type":"yoyoIR1","date":815000000,"method":"officialAudio","distance":1200}]}"#)
        let store = relaunch()
        let test = try #require(store.tests[id])
        #expect(test.date == Date(timeIntervalSinceReferenceDate: 815_000_000))
        #expect(test.recordedAt == test.date)
        #expect(test.protocolVersion == 1 && test.completed && test.attempts.isEmpty && test.isComparable)
        #expect(store.dismissedWorkouts.isEmpty)
    }

    /// Kaputte Datei → leer starten, Bytes beiseitelegen; danach entsteht eine neue gültige Datei.
    @Test func corruptFileIsMovedAside() throws {
        let bytes = #"{"tests":[{"id":"#
        try write(bytes)
        let store = relaunch()
        #expect(store.tests.isEmpty)
        let saved = measured(.sprint30, 4.4)
        store.save(saved)
        #expect(relaunch().tests == [saved.id: saved])
        let backups = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent.hasPrefix("performanceTests.corrupt-") }
        #expect(try backups.map { try Data(contentsOf: $0) } == [Data(bytes.utf8)])
    }

    /// Unlesbar → nie überschreiben (weder per Speichern noch per flush); wieder lesbar → zusammenführen, nichts verlieren.
    @Test func unreadableFileIsNeverOverwritten() throws {
        let stored = measured(.sprint30, 4.4, daysAgo: 7)
        relaunch().save(stored)
        let bytes = try Data(contentsOf: fileURL)

        try setPermissions(0o000)
        defer { try? setPermissions(0o644) }
        let store = relaunch()
        #expect(store.tests.isEmpty)
        let whileLocked = measured(.yoyoIR1, 1200)
        store.save(whileLocked)
        store.flush()
        try setPermissions(0o644)
        #expect(try Data(contentsOf: fileURL) == bytes)

        store.flush()
        let expected = [stored.id: stored, whileLocked.id: whileLocked]
        #expect(store.tests == expected)
        #expect(relaunch().tests == expected)
    }

    // MARK: Watch-Import (Submax-Lauf)

    /// Vollständiger Lauf: Test mit Watch-Methode, aktuellem Protokoll, Workout-Bezug, Belastungs-HF und Erholung, erfasst bei
    /// Workout-Ende; die HF-Abfrage deckt den ganzen Ablauf ab. Ein zweiter Import hat nichts mehr zu tun.
    @Test func importsCompleteRun() async throws {
        let workout = submaxWorkout()
        health.samples = heartRates(from: workout.date)
        let store = relaunch()
        await store.importWatchTests([workout])

        let test = try #require(store.tests.values.only)
        #expect(test.type == .submaxRun && test.method == .appleWatch && test.protocolVersion == SubmaxProtocol.version)
        #expect(test.workoutID == workout.id && test.date == workout.date)
        #expect(test.recordedAt == workout.date.addingTimeInterval(workout.duration))
        #expect(test.exerciseHR == 160 && test.recoveryDrop == 30)
        #expect(test.completed && test.isComparable && test.quality.level == .standardized)
        let query = try #require(health.reads.only)
        #expect(query.start == workout.date && query.end >= workout.date.addingTimeInterval(SubmaxProtocol.total))

        await store.importWatchTests([workout])
        #expect(health.reads.count == 1 && store.tests.count == 1)
        #expect(relaunch().tests == store.tests)
    }

    /// Zu wenige HF-Werte (noch nicht synchronisiert): als unvollständig sichtbar, nicht im Vergleich; beim nächsten Import –
    /// auch nach einem Neustart – erneut ausgewertet und als derselbe Test vervollständigt.
    @Test func tooFewHeartRatesAreRetried() async throws {
        let workout = submaxWorkout()
        health.samples = tooFewHeartRates(from: workout.date)
        await relaunch().importWatchTests([workout])
        let incomplete = try #require(relaunch().tests.values.only)
        #expect(incomplete.result == nil && !incomplete.completed && !incomplete.isComparable)
        #expect(incomplete.incompleteReason != nil)
        #expect(TestSeries.make([incomplete]).isEmpty)

        health.samples = heartRates(from: workout.date)
        let store = relaunch()
        await store.importWatchTests([workout])
        let complete = try #require(store.tests.values.only)
        #expect(complete.id == incomplete.id && complete.recordedAt == incomplete.recordedAt)
        #expect(complete.exerciseHR == 160 && complete.recoveryDrop == 30 && complete.completed)
        #expect(health.reads.count == 2)
    }

    /// Vorzeitig beendet (5-Minuten-Lauf nicht vollständig): gemessen, aber nicht vergleichbar, mit Grund – und nicht erneut
    /// ausgewertet. Direkt nach dem Lauf beendet (ohne Sitzen): vollständig, aber ohne HF-Erholung → eingeschränkt.
    @Test func endedEarlyIsIncomplete() async throws {
        let early = submaxWorkout(start: date(2), duration: SubmaxProtocol.countdown + SubmaxProtocol.run - 10)
        let noRest = submaxWorkout(start: date(1), duration: SubmaxProtocol.countdown + SubmaxProtocol.run)
        health.samples = heartRates(from: early.date, through: early.duration) + heartRates(from: noRest.date, through: noRest.duration)
        let store = relaunch()
        await store.importWatchTests([early, noRest])

        let aborted = try #require(store.tests.values.first { $0.workoutID == early.id })
        #expect(aborted.result == 160 && !aborted.completed)
        #expect(!aborted.isComparable && aborted.incompleteReason != nil)
        let short = try #require(store.tests.values.first { $0.workoutID == noRest.id })
        #expect(short.completed && short.isComparable && short.recoveryDrop == nil)
        #expect(short.quality.level == .limited)

        await store.importWatchTests([early, noRest])
        #expect(health.reads.count == 2)
    }

    /// Health nicht lesbar (z. B. gesperrt): nichts anlegen, nichts schreiben – beim nächsten Import erneut versuchen.
    @Test func unreadableHealthCreatesNothing() async throws {
        let workout = submaxWorkout()
        health.samples = heartRates(from: workout.date)
        health.failing = true
        let store = relaunch()
        await store.importWatchTests([workout])
        #expect(store.tests.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: fileURL.path))

        health.failing = false
        await store.importWatchTests([workout])
        #expect(try #require(store.tests.values.only).exerciseHR == 160)
        #expect(health.reads.count == 2)
    }

    /// Nur Workouts mit dem Submax-Protokoll: normale Einheiten und unbekannte (künftige) Protokolle bleiben unberührt – ohne
    /// Health-Abfrage.
    @Test func onlySubmaxWorkoutsAreImported() async {
        let normal = submaxWorkout(test: nil), future = submaxWorkout(test: "submax.v2")
        health.samples = heartRates(from: now)
        let store = relaunch()
        await store.importWatchTests([normal, future])
        #expect(store.tests.isEmpty && health.reads.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: fileURL.path))
    }

    /// Gelöschter Watch-Test: Sein Workout wird nie wieder übernommen – auch nicht nach Neustart (dauerhaft gemerkt).
    @Test func deletedWatchTestIsNeverReimported() async throws {
        let workout = submaxWorkout()
        health.samples = heartRates(from: workout.date)
        let store = relaunch()
        await store.importWatchTests([workout])
        store.delete(try #require(store.tests.values.only).id)
        #expect(store.dismissedWorkouts == [workout.id])
        await store.importWatchTests([workout])
        #expect(store.tests.isEmpty)

        let relaunched = relaunch()
        #expect(relaunched.dismissedWorkouts == [workout.id])
        await relaunched.importWatchTests([workout])
        #expect(relaunched.tests.isEmpty)
        #expect(health.reads.count == 1)
    }

    /// Nutzer löscht den (noch unvollständigen) Test, während Health liest: Der laufende Import legt ihn nicht wieder an.
    @Test func deleteDuringImportWins() async throws {
        let workout = submaxWorkout()
        health.samples = tooFewHeartRates(from: workout.date)
        let store = relaunch()
        await store.importWatchTests([workout])
        let pending = try #require(store.tests.values.only)

        health.samples = heartRates(from: workout.date)
        health.duringRead = { [weak store] in store?.delete(pending.id) }
        await store.importWatchTests([workout])
        #expect(store.tests.isEmpty)
        #expect(store.dismissedWorkouts == [workout.id])
        #expect(relaunch().tests.isEmpty)
    }

    /// Zwei Importe gleichzeitig (Task neu gestartet, während der erste noch liest), beide mit noch unvollständigen HF-Werten –
    /// der zweite bleibt also „offen“ und wertet erneut aus: ein Test je Workout, keine Doublette.
    @Test func parallelImportsCreateOneTest() async {
        let workout = submaxWorkout()
        health.samples = tooFewHeartRates(from: workout.date)
        let store = relaunch(yielding: true)
        async let first: Void = store.importWatchTests([workout])
        async let second: Void = store.importWatchTests([workout])
        _ = await (first, second)
        #expect(store.tests.count == 1)
        #expect(relaunch().tests.count == 1)
    }

    /// Start bei gesperrter Datei, danach entsperrt und flush (beim Aktivieren): Der Import kennt die gespeicherten und die
    /// gelöschten Tests – keine Doublette, keine Wiederkehr.
    @Test func importAfterFlushRespectsStoredState() async throws {
        let kept = submaxWorkout(start: date(7)), removed = submaxWorkout(start: date(3))
        health.samples = heartRates(from: kept.date) + heartRates(from: removed.date)
        let first = relaunch()
        await first.importWatchTests([kept, removed])
        first.delete(try #require(first.tests.values.first { $0.workoutID == removed.id }).id)

        try setPermissions(0o000)
        defer { try? setPermissions(0o644) }
        let store = relaunch()
        try setPermissions(0o644)
        store.flush()
        await store.importWatchTests([kept, removed])
        #expect(store.tests.values.map(\.workoutID) == [kept.id])
        #expect(store.dismissedWorkouts == [removed.id])
        #expect(health.reads.count == 2) // nur der erste Import hat gelesen
    }
}

// MARK: - Bekannte Fehler (Prove-It, Stand Phase 9 – schlagen fehl, bis behoben)

/// Speicher startet bei gesperrter Datei (leer, `canPersist == false`) und wird danach nicht per flush nachgeladen –
/// `ContentView` ruft `PerformanceTestStore.shared.flush()` beim Aktivieren nicht auf. Der Watch-Import prüft `pending`
/// dann gegen den nie geladenen Speicher; erst `save` mischt die Datei dazu.
@MainActor
final class PerformanceTestStoreKnownIssueTests {
    private let directory = FileManager.default.temporaryDirectory.appending(path: "PerformanceTestStoreKnownIssueTests-\(UUID().uuidString)")
    private var fileURL: URL { directory.appending(path: "performanceTests.json") }
    private let health = HeartRateSource()

    deinit {
        try? FileManager.default.removeItem(at: directory)
    }

    private func relaunch() -> PerformanceTestStore {
        PerformanceTestStore(fileURL: fileURL, heartRates: { [health] start, end in try health.read(start, end) })
    }

    private func setPermissions(_ permissions: Int) throws {
        try FileManager.default.setAttributes([.posixPermissions: permissions], ofItemAtPath: fileURL.path)
    }

    /// Doublette: Für ein längst ausgewertetes Workout legt der Import einen zweiten Test an.
    @Test func importAfterLockedStartCreatesNoDuplicate() async throws {
        let workout = submaxWorkout()
        health.samples = heartRates(from: workout.date)
        await relaunch().importWatchTests([workout])

        try setPermissions(0o000)
        defer { try? setPermissions(0o644) }
        let store = relaunch() // App-Start bei gesperrter Datei
        try setPermissions(0o644) // entsperrt, aber kein flush
        await store.importWatchTests([workout])
        #expect(store.tests.values.filter { $0.workoutID == workout.id }.count == 1)
        #expect(relaunch().tests.values.filter { $0.workoutID == workout.id }.count == 1)
    }

    /// Gelöschter Watch-Test kehrt zurück: `dismissedWorkouts` ist noch leer, der Import übernimmt das gelöschte Workout erneut
    /// und speichert es dauerhaft (E40: „gelöschte Watch-Tests nie erneut übernommen“).
    @Test func importAfterLockedStartKeepsDeletedTestDeleted() async throws {
        let workout = submaxWorkout()
        health.samples = heartRates(from: workout.date)
        let first = relaunch()
        await first.importWatchTests([workout])
        first.delete(try #require(first.tests.values.only).id)

        try setPermissions(0o000)
        defer { try? setPermissions(0o644) }
        let store = relaunch()
        try setPermissions(0o644)
        await store.importWatchTests([workout])
        #expect(store.tests.isEmpty)
        #expect(relaunch().tests.isEmpty)
    }
}

/// Phase 11.3: Bedingungen eines Tests in einer Zeile – nur Eingetragenes, ohne Angaben keine Zeile.
struct TestConditionsSummaryTests {
    @Test func onlyRecordedConditionsInOrder() {
        var test = PerformanceTest(type: .sprint30)
        #expect(TestConditions.summary(test) == nil)
        test.surface = .artificialTurf
        test.temperature = 14
        test.rested = false
        #expect(TestConditions.summary(test) == "Kunstrasen · 14 °C · nicht ausgeruht")
        test.wind = .headwind
        test.rested = true
        #expect(TestConditions.summary(test) == "Kunstrasen · Gegenwind · 14 °C · ausgeruht")
    }
}
