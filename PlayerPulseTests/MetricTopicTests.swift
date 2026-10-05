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

    /// Diese Themen sind bewusst noch offen – ändert sich die Liste, ist es eine bewusste Entscheidung (neuer Text).
    @Test func pendingTopicsAreExplicit() {
        let pending = Set(MetricTopic.allCases.filter { $0.explanation == nil })
        #expect(pending == [.heartRate, .speed, .distance, .energy])
    }

    /// Jede vorhandene Erklärung beantwortet mindestens: Was ist das? · Wie berechnet? · Einordnung · Grenzen.
    @Test(arguments: MetricTopic.allCases.filter { $0.explanation != nil })
    func explanationsAreComplete(topic: MetricTopic) throws {
        let explanation = try #require(topic.explanation)
        #expect(!explanation.meaning.isEmpty && !explanation.calculation.isEmpty && !explanation.fluctuation.isEmpty)
        #expect(!explanation.limitations.isEmpty, "\(topic)")
        #expect(!explanation.dataSources.isEmpty || topic == .performance, "\(topic)")
    }

    /// Neue Texte (Phase 12.5) nennen auch, wofür PlayerPulse den Wert nutzt und wie zuverlässig er ist.
    @Test(arguments: [MetricTopic.sleep, .restingHR, .hrv, .wellness, .heartRateZones, .vo2max])
    func newTextsHaveUsageAndReliability(topic: MetricTopic) throws {
        let explanation = try #require(topic.explanation)
        #expect(explanation.usage != nil && explanation.reliability != nil)
    }

    /// Text und Rechnung laufen nicht auseinander: Zonengrenzen und Bereitschaftsgewichte kommen aus den Konstanten.
    @Test func textsUseLiveConstants() throws {
        let zones = try #require(MetricTopic.heartRateZones.explanation)
        for bound in HeartRateZone.lowerBounds {
            #expect(zones.calculation.contains("\(Int(bound * 100)) %"))
        }
        let sleep = try #require(MetricTopic.sleep.explanation)
        #expect(sleep.usage?.contains("\(Readiness.weights[.sleep, default: 0]) %") == true)
    }

    /// Keine Diagnose-Versprechen: Wo Gesundheit berührt wird, steht die Abgrenzung in den Grenzen.
    @Test func noDiagnosticClaims() {
        for topic in MetricTopic.allCases {
            guard let explanation = topic.explanation else { continue }
            let positive = [explanation.meaning, explanation.calculation, explanation.usage ?? ""].joined(separator: " ").lowercased()
            #expect(!positive.contains("diagnostiz"), "\(topic)")
            #expect(!positive.contains("erkennt krankheit"), "\(topic)")
        }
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

    /// Bestehende Erklärungen bleiben gültig: neue Felder sind optional (alte Aufrufer unverändert).
    @Test func existingExplanationsKeepWorking() {
        #expect(Explanations.rpe.usage != nil)
        #expect(Explanations.readiness(nil).reliability == nil)
    }
}
