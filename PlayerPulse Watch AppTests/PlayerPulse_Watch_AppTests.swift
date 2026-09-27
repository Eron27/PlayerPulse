import Foundation
import Testing
@testable import PlayerPulse_Watch_App

struct TrainingLoadTests {
    @Test func zoneBoundaries() {
        // HFmax 190: 50 % = 95, 60 % = 114, 90 % = 171
        #expect(TrainingLoad.zoneWeight(bpm: 94, maxHR: 190) == 0)
        #expect(TrainingLoad.zoneWeight(bpm: 95, maxHR: 190) == 1)
        #expect(TrainingLoad.zoneWeight(bpm: 114, maxHR: 190) == 2)
        #expect(TrainingLoad.zoneWeight(bpm: 171, maxHR: 190) == 5)
        #expect(TrainingLoad.zoneWeight(bpm: 200, maxHR: 190) == 5)
    }

    @Test func ninetyMinutesInZoneFour() {
        // 90 min bei 162 bpm (85 % von 190), alle 5 s ein Messwert → 90 × 4 = 360
        let start = Date(timeIntervalSince1970: 0)
        let samples = (0...1080).map { TrainingLoad.Sample(date: start.addingTimeInterval(Double($0) * 5), bpm: 162) }
        #expect(TrainingLoad.edwards(samples, maxHR: 190) == 360)
    }

    @Test func sensorGapsDoNotCount() {
        let start = Date(timeIntervalSince1970: 0)
        let samples = [
            TrainingLoad.Sample(date: start, bpm: 171),
            TrainingLoad.Sample(date: start.addingTimeInterval(300), bpm: 171),
        ]
        #expect(TrainingLoad.edwards(samples, maxHR: 190) == 0)
        #expect(TrainingLoad.edwards([], maxHR: 190) == 0)
    }

    @MainActor @Test func titleUsesGermanWeekday() {
        // 29.09.2026 ist ein Dienstag
        let tuesday = Calendar(identifier: .gregorian).date(from: DateComponents(year: 2026, month: 9, day: 29, hour: 18))!
        #expect(WorkoutManager.title(for: tuesday) == "Dienstagstraining")
    }
}
