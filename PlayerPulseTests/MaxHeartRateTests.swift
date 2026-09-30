import Foundation
import Testing
@testable import PlayerPulse

// Phase 7.10 (E35): EINE HFmax für Zonen (iPhone, Watch live) und HF-Belastung der Watch. Reihenfolge: Profil-Test,
// gemessen (zweithöchstes Workout-Maximum der letzten 12 Monate, mind. 2, nur über 220 − Alter), 220 − Alter; ohne alles nil – nie ein Standardwert.

private let now = Date(timeIntervalSinceReferenceDate: 815_000_000)
private let day: TimeInterval = 86_400

struct MaxHeartRateTests {
    /// Priorität: Test > gemessen > Formel; jede Stufe trägt ihre Quelle.
    @Test func priority() {
        let maxima: [(date: Date, bpm: Double)] = [(now - 10 * day, 201), (now - 20 * day, 198)]
        let tested = MaxHeartRate.resolve(test: 196, testDate: now - day, workoutMaxima: maxima, age: 30, now: now)
        #expect(tested == Reference(value: 196.0, source: .profile, date: now - day))
        let measured = MaxHeartRate.resolve(test: nil, testDate: nil, workoutMaxima: maxima, age: 30, now: now)
        #expect(measured == Reference(value: 198.0, source: .measured, date: now - 20 * day))
        let formula = MaxHeartRate.resolve(test: nil, testDate: nil, workoutMaxima: [], age: 30, now: now)
        #expect(formula == Reference(value: 190.0, source: .formula, date: nil))
        #expect(MaxHeartRate.resolve(test: nil, testDate: nil, workoutMaxima: [], age: nil, now: now) == nil)
    }

    /// Gemessen korrigiert nur nach oben: unter oder gleich 220 − Alter gilt die Formel; ohne Alter zählt die Messung.
    @Test func measuredOnlyRaisesFormula() {
        let low: [(date: Date, bpm: Double)] = [(now - day, 186), (now - 2 * day, 182)]
        #expect(MaxHeartRate.resolve(test: nil, testDate: nil, workoutMaxima: low, age: 30, now: now)?.source == .formula)
        let equal: [(date: Date, bpm: Double)] = [(now - day, 195), (now - 2 * day, 190)]
        #expect(MaxHeartRate.resolve(test: nil, testDate: nil, workoutMaxima: equal, age: 30, now: now)?.source == .formula)
        #expect(MaxHeartRate.resolve(test: nil, testDate: nil, workoutMaxima: low, age: nil, now: now)
                == Reference(value: 182.0, source: .measured, date: now - 2 * day))
    }

    /// Unplausibles fällt durch zur nächsten Stufe (Test außerhalb 120…230, Formel bei absurdem Alter).
    @Test func implausibleValuesFallThrough() {
        #expect(MaxHeartRate.resolve(test: 250, testDate: nil, workoutMaxima: [], age: 30, now: now)?.source == .formula)
        #expect(MaxHeartRate.resolve(test: 100, testDate: nil, workoutMaxima: [], age: nil, now: now) == nil)
        #expect(MaxHeartRate.resolve(test: nil, testDate: nil, workoutMaxima: [], age: 150, now: now) == nil) // 70 bpm
    }

    /// Gemessen: zweithöchster Wert (eine Sensorspitze wird nie HFmax), nur ≤ 12 Monate, nicht in der Zukunft, plausibel.
    @Test func measuredUsesSecondHighestRecentPlausible() {
        let maxima: [(date: Date, bpm: Double)] = [(now - day, 240), (now - 2 * day, 205), (now - 3 * day, 199), (now - 400 * day, 210),
                                                   (now + day, 220), (now - 4 * day, 185)]
        #expect(MaxHeartRate.measured(maxima, now: now) == Reference(value: 199.0, source: .measured, date: now - 3 * day))
        #expect(MaxHeartRate.measured([(now - day, 205)], now: now) == nil) // ein Workout reicht nie
        #expect(MaxHeartRate.measured([(now - 366 * day, 205), (now - day, 200)], now: now) == nil)
    }

    /// iPhone → Watch: Rundreise über den Application Context; fehlend/unbekannt/unplausibel → nil.
    @Test func contextRoundTripAndTolerantReading() {
        let reference = Reference(value: 196.0, source: .profile, date: Date(timeIntervalSince1970: 1_790_000_000))
        #expect(MaxHeartRate.reference(context: MaxHeartRate.context(reference)) == reference)
        let formula = Reference(value: 190.0, source: .formula, date: nil)
        #expect(MaxHeartRate.reference(context: MaxHeartRate.context(formula)) == formula)
        #expect(MaxHeartRate.context(nil).isEmpty)
        #expect(MaxHeartRate.reference(context: [:]) == nil)
        #expect(MaxHeartRate.reference(context: ["maxHR": 196.0, "maxHRSource": "zukunft"]) == nil)
        #expect(MaxHeartRate.reference(context: ["maxHR": 300.0, "maxHRSource": "profile"]) == nil)
        #expect(MaxHeartRate.reference(context: ["maxHR": "196", "maxHRSource": "profile"]) == nil)
    }
}
