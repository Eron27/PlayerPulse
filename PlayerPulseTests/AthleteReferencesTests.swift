import Foundation
import Testing
@testable import PlayerPulse

// Phase 7.10 (E35): Wirksame Referenzwerte mit Herkunft – Apple Health vor Profil (Profil = Rückfall), HFmax über
// `MaxHeartRate` (Test → gemessen aus Fußball/Laufen ohne ausgeblendete → 220 − Alter). Unplausibles fällt durch.

private let calendar = Calendar(identifier: .gregorian)
private let now = calendar.date(from: DateComponents(year: 2026, month: 9, day: 30, hour: 12))!
private let day: TimeInterval = 86_400

private func workout(_ daysAgo: Double, maxHR: Double, sport: HistoricalWorkout.Sport = .football, id: UUID = UUID()) -> HistoricalWorkout {
    HistoricalWorkout(id: id, start: now - daysAgo * day, duration: 3600, sport: sport, activityName: "Workout", maxHR: maxHR, source: .appleWatch)!
}

private let profile = PlayerProfile(birthDate: calendar.date(from: DateComponents(year: 1996, month: 1, day: 1)), heightCm: 180, weightKg: 75,
                                    maxHR: 195, restingHRBaseline: 55, vo2maxBaseline: 50, updatedAt: now - 10 * day)

struct AthleteReferencesTests {
    /// Health vorhanden → Health gewinnt (mit Stand); das Profil zählt nur als Rückfall.
    @Test func healthBeforeProfile() {
        var health = HealthHistory()
        health.birthDate = calendar.date(from: DateComponents(year: 2000, month: 6, day: 1))
        health.height = Reference(value: 182, source: .health, date: now - day)
        health.weight = Reference(value: 72.5, source: .health, date: now - 2 * day)
        health.restingHR = [DayValue(date: now - 3 * day, value: 50), DayValue(date: now - day, value: 48)]
        health.vo2max = [DayValue(date: now - 5 * day, value: 52)]
        let references = AthleteReferences(profile: profile, health: health, now: now, calendar: calendar)
        #expect(references.birthDate?.source == .health)
        #expect(references.age == 26)
        #expect(references.heightCm == Reference(value: 182.0, source: .health, date: now - day))
        #expect(references.weightKg?.value == 72.5)
        #expect(references.restingHR == Reference(value: 48.0, source: .health, date: now - day))
        #expect(references.vo2max?.source == .health)
        #expect(references.maxHR == Reference(value: 195.0, source: .profile, date: now - 10 * day)) // Test schlägt alles
    }

    /// Ohne Health: Profilwerte mit Quelle „Profil“; ohne beides nil.
    @Test func profileAsFallbackAndNothingInvented() {
        let references = AthleteReferences(profile: profile, health: HealthHistory(), now: now, calendar: calendar)
        #expect(references.age == 30)
        #expect(references.heightCm == Reference(value: 180.0, source: .profile, date: now - 10 * day))
        #expect(references.weightKg?.source == .profile)
        #expect(references.restingHR?.value == 55)
        #expect(references.vo2max?.value == 50)
        let empty = AthleteReferences(profile: nil, health: HealthHistory(), now: now, calendar: calendar)
        #expect(empty == AthleteReferences(profile: PlayerProfile(), health: HealthHistory(), now: now, calendar: calendar))
        #expect(empty.birthDate == nil && empty.age == nil && empty.heightCm == nil && empty.weightKg == nil)
        #expect(empty.restingHR == nil && empty.vo2max == nil && empty.maxHR == nil)
    }

    /// Unplausible Health-Werte (und ein Geburtsdatum in der Zukunft) fallen auf das Profil zurück.
    @Test func implausibleHealthValuesFallBack() {
        var health = HealthHistory()
        health.birthDate = now + day
        health.height = Reference(value: 400, source: .health, date: now)
        health.weight = Reference(value: .nan, source: .health, date: now)
        health.restingHR = [DayValue(date: now, value: 250)]
        let references = AthleteReferences(profile: profile, health: health, now: now, calendar: calendar)
        #expect(references.birthDate?.source == .profile)
        #expect(references.heightCm?.source == .profile)
        #expect(references.weightKg?.source == .profile)
        #expect(references.restingHR?.source == .profile)
    }

    /// HFmax gemessen: nur Fußball und Laufen, ausgeblendete nie – zweithöchstes Maximum; ohne Test vor 220 − Alter.
    @Test func measuredMaxHRFromVisibleFootballAndRuns() {
        let hiddenID = UUID()
        var health = HealthHistory()
        health.workouts = [workout(3, maxHR: 199), workout(5, maxHR: 196, sport: .running), workout(7, maxHR: 215, sport: .other),
                           workout(9, maxHR: 224, id: hiddenID)]
        var noTest = profile
        noTest.maxHR = nil
        let references = AthleteReferences(profile: noTest, health: health, hidden: [hiddenID], now: now, calendar: calendar)
        #expect(references.maxHR == Reference(value: 196.0, source: .measured, date: now - 5 * day))
        // Nur ein sichtbares Workout → keine Messung → 220 − Alter.
        health.workouts = [workout(3, maxHR: 199), workout(9, maxHR: 224, id: hiddenID)]
        let formula = AthleteReferences(profile: noTest, health: health, hidden: [hiddenID], now: now, calendar: calendar)
        #expect(formula.maxHR == Reference(value: 190.0, source: .formula, date: nil))
    }
}
