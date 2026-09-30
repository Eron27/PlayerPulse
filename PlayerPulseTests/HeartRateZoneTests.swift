import Foundation
import Testing
@testable import PlayerPulse

// Phase 7.10: HF-Zonen (Shared, Watch live und iPhone-Detail) nach Anteil an der HFmax: Z1 ab 50 %, Z2 60, Z3 70, Z4 80, Z5 90 %.
// Nur Anzeige – nichts wird geschätzt: ohne plausible HFmax keine Zone, Lücken zwischen Samples gedeckelt (Spec: 30 s,
// umgesetzt 60 s wie die HF-Belastung).

private let t0 = Date(timeIntervalSinceReferenceDate: 815_000_000)

struct HeartRateZoneTests {
    /// Grenzen inklusiv nach unten: genau 50/60/70/80/90 % gehört zur höheren Zone, knapp darunter zur niedrigeren.
    @Test func boundaries() {
        let cases: [(bpm: Double, zone: Int?)] = [(99.9, nil), (100, 1), (119.9, 1), (120, 2), (139.9, 2), (140, 3),
                                                   (159.9, 3), (160, 4), (179.9, 4), (180, 5), (200, 5), (215, 5)]
        for (bpm, zone) in cases {
            #expect(HeartRateZone.zone(bpm: bpm, maxHR: 200) == zone, "\(bpm) bpm")
        }
        // Andere HFmax: Anteil, nicht absolute Werte (190: 60 % = 114 bpm).
        #expect(HeartRateZone.zone(bpm: 114, maxHR: 190) == 2)
        #expect(HeartRateZone.zone(bpm: 113.9, maxHR: 190) == 1)
        #expect(HeartRateZone.zone(bpm: 171, maxHR: 190) == 5)
    }

    /// Unter 50 % oder ungültige Werte: keine Zone.
    @Test func belowFiftyPercentOrInvalidBpm() {
        #expect(HeartRateZone.zone(bpm: 60, maxHR: 200) == nil)
        #expect(HeartRateZone.zone(bpm: 0, maxHR: 200) == nil)
        #expect(HeartRateZone.zone(bpm: -120, maxHR: 200) == nil)
        #expect(HeartRateZone.zone(bpm: .nan, maxHR: 200) == nil)
        #expect(HeartRateZone.zone(bpm: .infinity, maxHR: 200) == nil)
    }

    /// Unplausible HFmax (wie das Profil: 120…230) → keine Zonen statt falscher.
    @Test func invalidMaxHR() {
        for maxHR in [0, -190, 119, 231, .nan, .infinity] as [Double] {
            #expect(HeartRateZone.zone(bpm: 150, maxHR: maxHR) == nil, "HFmax \(maxHR)")
        }
        #expect(HeartRateZone.zone(bpm: 115, maxHR: 120) == 5)
        #expect(HeartRateZone.zone(bpm: 115, maxHR: 230) == 1)
    }
}

struct HeartRateZoneDurationTests {
    private func samples(_ values: [(seconds: TimeInterval, bpm: Double)]) -> [(date: Date, bpm: Double)] {
        values.map { (t0.addingTimeInterval($0.seconds), $0.bpm) }
    }

    /// Jedes Sample gilt bis zum nächsten; das letzte hat kein Ende und zählt nicht. Immer 5 Werte (Z1…Z5).
    @Test func timePerZone() {
        let durations = HeartRateZone.durations(samples: samples([(0, 110), (10, 130), (15, 150), (25, 170), (30, 190), (35, 150)]), maxHR: 200)
        #expect(durations == [10, 5, 10, 5, 5])
    }

    /// Unter 50 % zählt in keiner Zone; Reihenfolge der Eingabe egal.
    @Test func belowZoneAndUnsorted() {
        let values = samples([(0, 80), (10, 150), (20, 80), (25, 150)])
        #expect(HeartRateZone.durations(samples: values, maxHR: 200) == [0, 0, 10, 0, 0])
        #expect(HeartRateZone.durations(samples: Array(values.reversed()), maxHR: 200) == [0, 0, 10, 0, 0])
    }

    /// Lücken (Sensor weg, Pause) zählen höchstens `maxSampleGap` – nichts wird hochgerechnet; genau die Grenze zählt voll.
    @Test func gapsAreCapped() {
        let cap = HeartRateZone.maxSampleGap
        #expect(cap == 60)
        #expect(HeartRateZone.durations(samples: samples([(0, 150), (600, 150)]), maxHR: 200) == [0, 0, cap, 0, 0])
        #expect(HeartRateZone.durations(samples: samples([(0, 150), (cap, 150)]), maxHR: 200) == [0, 0, cap, 0, 0])
        #expect(HeartRateZone.durations(samples: samples([(0, 150), (cap - 1, 150)]), maxHR: 200) == [0, 0, cap - 1, 0, 0])
    }

    /// Leer, ein Sample, doppelte Zeitstempel, ungültige HFmax: nur Nullen, nie ein erfundener Wert.
    @Test func emptySingleDuplicateInvalid() {
        #expect(HeartRateZone.durations(samples: [], maxHR: 200) == [0, 0, 0, 0, 0])
        #expect(HeartRateZone.durations(samples: samples([(0, 150)]), maxHR: 200) == [0, 0, 0, 0, 0])
        #expect(HeartRateZone.durations(samples: samples([(0, 150), (0, 190), (10, 150)]), maxHR: 200).reduce(0, +) == 10)
        #expect(HeartRateZone.durations(samples: samples([(0, 150), (10, 150)]), maxHR: 0) == [0, 0, 0, 0, 0])
    }

    /// Summe = abgedeckte Zeit: 90 min mit 5-s-Samples im Zonenbereich ergeben 90 min minus das letzte Intervall.
    @Test func sumMatchesCoveredTime() {
        let values = samples((0...1080).map { (Double($0) * 5, 100 + Double($0 % 100)) })
        #expect(HeartRateZone.durations(samples: values, maxHR: 200).reduce(0, +) == 5400)
    }
}
