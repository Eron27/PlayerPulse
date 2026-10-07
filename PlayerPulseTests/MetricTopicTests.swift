import Foundation
import Testing
@testable import PlayerPulse

// Phase 12.5 (E54): Lernebene und Leerzustände – jede Kennzahl hat ihren Platz, Erklärungen sind vollständig gegliedert,
// noch nicht geschriebene Themen sind bewusst als „in Vorbereitung“ geführt (nicht erfunden).

struct MetricTopicTests {
    /// Die geforderten Kennzahlen sind alle im Register.
    @Test func registryCoversAllRequiredMetrics() {
        let required: Set<MetricTopic> = [.heartRate, .heartRateZones, .restingHR, .hrv, .sleep, .load, .rpe, .wellness, .speed, .topSpeed,
                                          .sprints, .distance, .energy, .vo2max, .performance, .readiness, .gpsQuality]
        #expect(Set(MetricTopic.allCases) == required)
        #expect(Set(MetricTopic.allCases.map(\.title)).count == MetricTopic.allCases.count)
        #expect(Set(MetricTopic.allCases.map(\.group)) == Set(MetricTopic.Group.allCases))
    }

    /// Phase 12.6: kein Thema mehr „in Vorbereitung“ – jedes hat einen Text, Erklärungstitel sind eindeutig je Text.
    @Test func noTopicIsPending() {
        #expect(MetricTopic.allCases.allSatisfy { $0.explanation != nil })
        // topSpeed und sprints teilen bewusst die Sprintanalyse – sonst ein Titel je Erklärung.
        let titles = MetricTopic.allCases.filter { $0 != .sprints }.compactMap { $0.explanation?.title }
        #expect(Set(titles).count == titles.count)
    }

    /// Jede vorhandene Erklärung beantwortet mindestens: Was ist das? · Wie berechnet? · Einordnung · Grenzen.
    @Test(arguments: MetricTopic.allCases.filter { $0.explanation != nil })
    func explanationsAreComplete(topic: MetricTopic) throws {
        let explanation = try #require(topic.explanation)
        #expect(!explanation.meaning.isEmpty && !explanation.calculation.isEmpty && !explanation.fluctuation.isEmpty)
        #expect(!explanation.limitations.isEmpty, "\(topic)")
        #expect(!explanation.dataSources.isEmpty || topic == .performance, "\(topic)")
    }

    /// Alle sieben Fragen beantwortet: auch Nutzung, Zuverlässigkeit und Herkunft (Phase 12.6) – für jedes Thema.
    @Test(arguments: MetricTopic.allCases)
    func everyTopicAnswersAllQuestions(topic: MetricTopic) throws {
        let explanation = try #require(topic.explanation)
        #expect(explanation.usage != nil && explanation.reliability != nil, "\(topic)")
        #expect(explanation.origin != nil, "\(topic)")
    }

    /// Leistungstests: Aussage, Nutzung, Bedingungen (gleiche Bedingungen wiederholen), Einordnung und Herkunft.
    @Test(arguments: PerformanceTestType.allCases)
    func testExplanationsAreComplete(type: PerformanceTestType) {
        let explanation = type.explanation
        #expect(explanation.usage != nil && explanation.assessment != nil && explanation.origin != nil)
        #expect(explanation.reliability?.contains(PerformanceTestType.sameConditions) == true)
        #expect(PerformanceTestType.overviewExplanation.reliability == PerformanceTestType.sameConditions)
    }

    /// Herkunft wie festgelegt (E55) – Schlaf und VO₂max sind Schätzungen, Ruhepuls übernommen, RPE eigene Angabe.
    @Test func originsMatchTheSource() {
        let expected: [MetricTopic: DataOrigin] = [
            .sleep: .appleEstimate, .vo2max: .appleEstimate, .energy: .appleEstimate, .gpsQuality: .appleEstimate,
            .restingHR: .healthImported, .distance: .healthImported,
            .hrv: .measured, .heartRate: .measured, .speed: .measured,
            .rpe: .selfReported, .wellness: .selfReported,
            .readiness: .personalCalculation, .load: .personalCalculation, .heartRateZones: .personalCalculation,
            .performance: .personalCalculation, .topSpeed: .personalCalculation, .sprints: .personalCalculation,
        ]
        #expect(Set(expected.keys) == Set(MetricTopic.allCases))
        for (topic, origin) in expected { #expect(topic.origin == origin, "\(topic)") }
        #expect(Set(DataOrigin.allCases.map(\.title)).count == DataOrigin.allCases.count)
        #expect(Set(DataOrigin.allCases.map(\.symbol)).count == DataOrigin.allCases.count)
    }

    /// Hoch/niedrig nur, wo es eine Regel gibt – reine Anzeigen (HF, Speed, Distanz, Kalorien) haben keine. Sprints haben
    /// seit Phase 12.11 ihre Zählregel als Einordnung (Schwelle + gemessenes Abbremsen, E62).
    @Test func assessmentOnlyWhereARuleExists() {
        for topic in [MetricTopic.heartRate, .speed, .distance, .energy] {
            #expect(topic.explanation?.assessment == nil, "\(topic)")
            #expect(ExplanationContent.assessment(topic.explanation!) == ScoreExplanation.noAssessment)
        }
        for topic in [MetricTopic.readiness, .load, .sleep, .restingHR, .hrv, .wellness, .performance, .gpsQuality, .topSpeed, .sprints] {
            #expect(topic.explanation?.assessment != nil, "\(topic)")
        }
    }

    /// Text und Rechnung laufen nicht auseinander: Zonengrenzen und Tagesform-Gewichte kommen aus den Konstanten.
    @Test func textsUseLiveConstants() throws {
        let zones = try #require(MetricTopic.heartRateZones.explanation)
        for bound in HeartRateZone.lowerBounds {
            #expect(zones.calculation.contains("\(Int(bound * 100)) %"))
        }
        let sleep = try #require(MetricTopic.sleep.explanation)
        #expect(sleep.usage?.contains("\(Readiness.weights[.sleep, default: 0]) %") == true)
    }

    /// Keine Diagnose-Versprechen und keine Werturteile: In den Aussagen (nicht in den Grenzen, wo „Keine Diagnose“ steht)
    /// kommen weder medizinische Begriffe noch „schlecht“ vor – für alle Themen und Tests.
    @Test func noDiagnosticClaims() {
        let forbidden = ["diagnos", "krank", "therapie", "patient", "symptom", "erkrank", "behandl", "arzt", "ärzt", "schlecht",
                         "gefährlich", "ungesund"]
        let explanations = MetricTopic.allCases.compactMap(\.explanation) + PerformanceTestType.allCases.map(\.explanation)
            + [PerformanceTestType.overviewExplanation]
        for explanation in explanations {
            let positive = [explanation.meaning, explanation.calculation, explanation.fluctuation, explanation.usage ?? "",
                            explanation.reliability ?? "", explanation.assessment ?? ""].joined(separator: " ").lowercased()
            for term in forbidden { #expect(!positive.contains(term), "„\(term)“ in \(explanation.title)") }
        }
        #expect(!ScoreExplanation.noAssessment.lowercased().contains("schlecht"))
    }
}

struct EmptyReasonTests {
    /// Jeder Grund hat ein eigenes Symbol und eine eigene Kennzeichnung – „Freigabe fehlt“ ist nie „Noch keine Daten“.
    @Test func reasonsAreDistinct() {
        #expect(Set(EmptyReason.allCases.map(\.symbol)).count == EmptyReason.allCases.count)
        #expect(Set(EmptyReason.allCases.map(\.label)).count == EmptyReason.allCases.count)
        #expect(EmptyReason.permission.label != EmptyReason.noData.label)
        #expect(EmptyReason.sourceUnavailable.label != EmptyReason.noData.label)
    }
}

struct MetricContextTests {
    @Test func emptyContextIsEmpty() {
        #expect(MetricContext().isEmpty)
        #expect(!MetricContext(value: "6,1 h").isEmpty)
        #expect(!MetricContext(range: "6,7–7,9 h").isEmpty)
    }

    /// Bestehende Aufrufer bleiben gültig: neue Felder sind optional und standardmäßig leer.
    @Test func existingExplanationsKeepWorking() {
        let plain = ScoreExplanation(title: "T", meaning: "M", calculation: "C", used: [], missing: [], influences: [],
                                     dataSources: [], fluctuation: "F", references: [], limitations: [])
        #expect(plain.usage == nil && plain.reliability == nil && plain.assessment == nil && plain.origin == nil)
        #expect(!plain.personalBaseline)
        #expect(Explanations.rpe.usage != nil)
    }

    /// Ein Unsicherheits-Hinweis allein macht den Kontext nicht leer.
    @Test func cautionCounts() {
        #expect(!MetricContext(caution: "vorläufig").isEmpty)
    }
}

/// Phase 12.6 (E55): persönliche Einordnung nur mit eigenem Verlauf – sonst ehrlich „noch nicht genug“, nie eine Norm.
struct ExplanationContentTests {
    private let sleep = MetricTopic.sleep.explanation!
    private let zones = MetricTopic.heartRateZones.explanation!

    @Test func withoutContextNoPersonalLines() {
        #expect(ExplanationContent.comparison(sleep, nil).isEmpty)
        #expect(ExplanationContent.comparison(sleep, MetricContext()).isEmpty)
    }

    /// Wert da, eigener Verlauf fehlt → genau der vorgegebene Satz, kein erfundener Vergleich.
    @Test func missingBaselineSaysSo() {
        #expect(ExplanationContent.comparison(sleep, MetricContext(value: "6,1 h")) == [ScoreExplanation.notEnoughPersonalData])
        #expect(ScoreExplanation.notEnoughPersonalData == "Noch nicht genug persönliche Daten für eine persönliche Einordnung.")
    }

    /// Feste Regel ohne persönlichen Vergleich (Zonen) oder reine Anzeige (Kalorien): kein „noch nicht genug“.
    @Test func ruleOrDisplayWithoutBaselineSentence() {
        #expect(ExplanationContent.comparison(zones, MetricContext(value: "HFmax 190 bpm")).isEmpty)
        #expect(ExplanationContent.comparison(MetricTopic.energy.explanation!, MetricContext(value: "540 kcal")).isEmpty)
    }

    @Test func personalComparisonIsShown() {
        let lines = ExplanationContent.comparison(sleep, MetricContext(value: "6,1 h", usual: "Ø 7,3 h", range: "6,7–7,9 h"))
        #expect(lines == ["Dein Vergleichswert: Ø 7,3 h", "Dein üblicher Bereich: 6,7–7,9 h"])
        #expect(!lines.contains(ScoreExplanation.notEnoughPersonalData))
    }

    @Test func assessmentFallsBackToNoFixedLimit() {
        #expect(ExplanationContent.assessment(MetricTopic.speed.explanation!) == "PlayerPulse bewertet diesen Wert aktuell nicht anhand einer festen Grenze.")
        #expect(ExplanationContent.assessment(sleep) == sleep.assessment)
    }
}

/// Info-Buttons öffnen das passende Thema (Phase 12.6).
struct InfoButtonTopicTests {
    @Test func insightsOpenTheirOwnTopic() {
        #expect(InsightDetailView.topic(.sleepLow) == .sleep)
        #expect(InsightDetailView.topic(.restingHRHigh) == .restingHR)
        #expect(InsightDetailView.topic(.hrvLow) == .hrv)
        #expect(InsightDetailView.topic(.loadHigh) == .load)
        #expect(InsightDetailView.topic(.speedRecord) == .topSpeed)
        #expect(InsightDetailView.topic(.testResult) == nil)
        for kind in Insight.Kind.allCases where kind != .testResult { #expect(InsightDetailView.topic(kind)?.explanation != nil, "\(kind)") }
    }

    @Test func readinessFactorsOpenTheirTopic() {
        for kind in RecoveryFactor.Kind.allCases {
            #expect(RecoveryFactorDetailView.topic(kind)?.explanation != nil, "\(kind)")
        }
        #expect(RecoveryFactorDetailView.topic(.feel) == .rpe)
    }
}
