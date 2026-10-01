import Foundation
import Testing
@testable import PlayerPulse

// Phase 9.9: ⓘ-Erklärungen – auch ohne Daten vollständig, Zahlen aus den Konstanten, keine medizinischen Begriffe.

struct ExplanationsTests {
    private static let all: [ScoreExplanation] = [
        Explanations.readiness(nil), Explanations.load(nil), Explanations.rpe, Explanations.sprint, Explanations.gpsQuality,
    ]

    private func texts(_ explanation: ScoreExplanation) -> [String] {
        [explanation.title, explanation.meaning, explanation.calculation, explanation.fluctuation]
            + explanation.used + explanation.missing + explanation.influences + explanation.dataSources + explanation.limitations
            + explanation.references.flatMap { [$0.citation, $0.supports] }
    }

    /// Ohne Daten (neuer Nutzer, Uhr nicht getragen): Erklärung vollständig, aber keine erfundenen „verwendet/fehlt“-Zeilen.
    @Test func withoutDataNothingUsedOrMissing() {
        for explanation in [Explanations.readiness(nil), Explanations.load(nil)] {
            #expect(explanation.used.isEmpty, "\(explanation.title)")
            #expect(explanation.missing.isEmpty, "\(explanation.title)")
        }
    }

    /// Jede Erklärung hat alle Teile – kein leerer Abschnitt im ⓘ-Blatt.
    @Test func everyExplanationIsComplete() {
        for explanation in Self.all {
            #expect(!explanation.title.isEmpty)
            #expect(!explanation.meaning.isEmpty && !explanation.calculation.isEmpty && !explanation.fluctuation.isEmpty, "\(explanation.title)")
            #expect(!explanation.influences.isEmpty && !explanation.dataSources.isEmpty, "\(explanation.title)")
            #expect(!explanation.references.isEmpty && !explanation.limitations.isEmpty, "\(explanation.title)")
            #expect(texts(explanation).allSatisfy { !$0.trimmingCharacters(in: .whitespaces).isEmpty }, "\(explanation.title)")
        }
        #expect(Set(Self.all.map(\.title)).count == Self.all.count)
    }

    /// Zahlen im Text stammen aus der Rechnung – ändert sich eine Konstante, ändert sich der Text mit.
    @Test func numbersComeFromConstants() {
        let readiness = Explanations.readiness(nil).calculation
        for (kind, weight) in Readiness.weights {
            #expect(readiness.contains("\(weight) %"), "\(kind)")
        }
        #expect(Readiness.weights.values.reduce(0, +) == 100)
        #expect(readiness.contains("\(Readiness.minimumCoverage) %"))
        #expect(readiness.contains("\(Readiness.attentionCap)"))

        let load = Explanations.load(nil).calculation
        #expect(load.contains("\(LoadAnalysis.recoveryBelow) %") && load.contains("\(LoadAnalysis.highAbove) %"))
        #expect(load.contains("\(LoadAnalysis.days) Tage"))
        #expect(load.contains("\(Int(FootballLoad.minimumRatedShare * 100)) %"))

        #expect(Explanations.sprint.calculation.contains("\(Int(SprintThresholds.sprintFraction * 100)) %"))
        #expect(Explanations.gpsQuality.calculation.contains("\(Int(SpeedCleaning.maxHorizontalAccuracy)) m"))
    }

    /// Keine Diagnose-/Krankheitsbegriffe; erlaubt ist nur die ausdrückliche Verneinung („Keine Diagnose …“).
    @Test func languageStaysNonMedical() {
        let forbidden = ["diagnos", "krank", "infekt", "therapie", "patient", "symptom", "mortalität", "sterblich", "erkrank",
                         "behandl", "medikament", "arzt", "ärzt", "pathologisch"]
        for explanation in Self.all {
            for text in texts(explanation) where !text.hasPrefix("Keine Diagnose") {
                let lower = text.lowercased()
                for term in forbidden { #expect(!lower.contains(term), "„\(term)“ in \(explanation.title): \(text)") }
            }
        }
        #expect(ScoreExplanation.disclaimer.contains("Keine medizinische Diagnose"))
    }

    /// Bereitschaft sagt ausdrücklich, was sie NICHT erkennt.
    @Test func readinessStatesItsLimits() {
        #expect(Explanations.readiness(nil).limitations.contains { $0.hasPrefix("Keine Diagnose") })
        #expect(Explanations.load(nil).limitations.contains { $0.hasPrefix("Keine Verletzungsprognose") })
    }
}
