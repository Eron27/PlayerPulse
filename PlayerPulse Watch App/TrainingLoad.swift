import Foundation

/// Edwards-TRIMP: Minuten pro HF-Zone × Zonengewicht (50–60 % HFmax = 1 … ≥ 90 % = 5).
nonisolated enum TrainingLoad {
    nonisolated struct Sample {
        let date: Date
        let bpm: Double
    }

    static func zoneWeight(bpm: Double, maxHR: Double) -> Double {
        // Ganzzahliger Vergleich statt Prozentrechnung: 114 bpm bei 190 max ist exakt 60 %.
        Double((5...9).filter { bpm * 10 >= maxHR * Double($0) }.count)
    }

    /// Jeder Messwert gilt bis zum nächsten. Lücken > 60 s zählen nicht (Sensor hatte keinen Kontakt).
    static func edwards(_ samples: [Sample], maxHR: Double) -> Double {
        let weightedSeconds = zip(samples, samples.dropFirst()).reduce(0.0) { sum, pair in
            let seconds = pair.1.date.timeIntervalSince(pair.0.date)
            guard seconds > 0, seconds <= 60 else { return sum }
            return sum + zoneWeight(bpm: pair.0.bpm, maxHR: maxHR) * seconds
        }
        return weightedSeconds / 60
    }

    // ponytail: 220 − Alter streut ±10 bpm; manueller HFmax-Wert kommt mit dem Spielerprofil.
    static func maxHR(age: Int?) -> Double {
        age.map { Double(220 - $0) } ?? 190
    }
}
