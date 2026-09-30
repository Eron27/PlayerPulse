import Foundation

/// Herzfrequenzzonen nach Anteil an der HFmax (5-Zonen-Modell: 50/60/70/80/90 %) – nur Anzeige und Orientierung.
/// HFmax immer aus `MaxHeartRate` (E35), nie eigens berechnet.
/// Die Belastung bleibt TRIMP bzw. Session-RPE (E4); Zonen verändern nichts daran. Gemeinsam für Watch und iPhone.
nonisolated enum HeartRateZone {
    /// Untergrenzen von Z1…Z5 als Anteil der HFmax.
    static let lowerBounds = [0.5, 0.6, 0.7, 0.8, 0.9]
    /// Lücken zwischen HF-Werten zählen höchstens so lange (Sensor weg, Pause) – wie bei der HF-Belastung (TRIMP).
    static let maxSampleGap: TimeInterval = 60

    /// Zone 1…5; nil unter 50 % der HFmax oder ohne plausible HFmax.
    static func zone(bpm: Double, maxHR: Double) -> Int? {
        guard MaxHeartRate.range.contains(maxHR), bpm.isFinite, bpm > 0 else { return nil }
        let share = bpm / maxHR
        return lowerBounds.lastIndex { share >= $0 }.map { $0 + 1 }
    }

    /// Zeit je Zone (Index 0 = Z1): jedes Sample gilt bis zum nächsten, höchstens 60 s; das letzte zählt nicht.
    static func durations(samples: [(date: Date, bpm: Double)], maxHR: Double) -> [TimeInterval] {
        var result = Array(repeating: 0.0, count: lowerBounds.count)
        let sorted = samples.sorted { $0.date < $1.date }
        for (sample, next) in zip(sorted, sorted.dropFirst()) {
            let gap = next.date.timeIntervalSince(sample.date)
            guard gap > 0, let zone = zone(bpm: sample.bpm, maxHR: maxHR) else { continue }
            result[zone - 1] += min(gap, maxSampleGap)
        }
        return result
    }
}
