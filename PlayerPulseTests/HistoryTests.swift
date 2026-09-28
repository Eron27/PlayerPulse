import Foundation
import Testing
@testable import PlayerPulse

// Historischer Health-Import (Phase 5): Deduplizierung, Mehrfachquellen, Plausibilität.
// Fester Zeitpunkt wie in RecoveryTests: Mittwoch 28.10.2026 12:00 MEZ (Zeitumstellung So 25.10.), Kalender Europe/Berlin.
// Schwellen stammen aus den Konstanten der Typen – die Tests prüfen die Regel, nicht die Zahl.

private let berlin: Calendar = {
    var calendar = Calendar(identifier: .iso8601)
    calendar.timeZone = TimeZone(identifier: "Europe/Berlin")!
    return calendar
}()

private let now = berlin.date(from: DateComponents(year: 2026, month: 10, day: 28, hour: 12))!

private func day(_ daysAgo: Int, _ hour: Int = 0, _ minute: Int = 0) -> Date {
    berlin.date(bySettingHour: hour, minute: minute, second: 0, of: berlin.date(byAdding: .day, value: -daysAgo, to: now)!)!
}

private func workout(_ start: Date, minutes: Double, source: HistoricalWorkout.Source = .appleWatch,
                     sport: HistoricalWorkout.Sport = .football) -> HistoricalWorkout {
    HistoricalWorkout(id: UUID(), start: start, duration: minutes * 60, sport: sport, activityName: "Fußball", isIndoor: false,
                      distance: nil, energy: nil, source: source)!
}

private func deduplicated(_ workouts: [HistoricalWorkout]) -> [HistoricalWorkout] {
    WorkoutDeduplication.deduplicated(workouts)
}

// MARK: - Deduplizierung

struct WorkoutDeduplicationTests {
    @Test func noWorkoutsStayEmpty() {
        #expect(deduplicated([]).isEmpty)
    }

    @Test func singleWorkoutIsKept() {
        let only = workout(day(3, 18), minutes: 90)
        #expect(deduplicated([only]) == [only])
    }

    /// Getrennte Einheiten bleiben alle erhalten; Ergebnis nach Start sortiert, egal in welcher Reihenfolge sie kommen.
    @Test func separateWorkoutsAreKeptAndSortedByStart() {
        let a = workout(day(5, 18), minutes: 90)
        let b = workout(day(2, 18), minutes: 60, source: .other)
        let c = workout(day(2, 8), minutes: 30, source: .playerPulse)
        #expect(deduplicated([a, b, c]).map(\.id) == [a.id, c.id, b.id])
    }

    /// Endet eine Einheit genau, wenn die nächste beginnt, überlappen sie nicht.
    @Test func touchingWorkoutsAreBothKept() {
        let first = workout(day(1, 17), minutes: 60, source: .playerPulse)
        let second = workout(first.end, minutes: 60, source: .other)
        #expect(deduplicated([second, first]).map(\.id) == [first.id, second.id])
    }

    /// Genau die Mindestüberlappung (bezogen auf die KÜRZERE Einheit) = dieselbe Einheit; knapp darunter = zwei Einheiten.
    @Test func overlapThresholdIsRelativeToShorterWorkout() {
        let long = workout(day(1, 17), minutes: 120, source: .other)
        let shortMinutes = 40.0
        let overlap = shortMinutes * WorkoutDeduplication.minimumOverlap
        // Kurze Einheit beginnt so, dass genau `overlap` Minuten in der langen liegen.
        let atThreshold = workout(long.end.addingTimeInterval(-overlap * 60), minutes: shortMinutes)
        #expect(deduplicated([long, atThreshold]).count == 1)
        let below = workout(long.end.addingTimeInterval(-(overlap - 1) * 60), minutes: shortMinutes)
        #expect(deduplicated([long, below]).count == 2)
    }

    /// Kurze Einheit komplett in einer langen: 100 % der kürzeren – auch wenn es nur ein kleiner Teil der längeren ist.
    @Test func containedShortWorkoutIsDuplicate() {
        let long = workout(day(1, 17), minutes: 180, source: .other)
        let inside = workout(day(1, 18), minutes: 20, source: .other)
        #expect(deduplicated([long, inside]).map(\.id) == [long.id])
    }

    /// PlayerPulse > Apple Watch > andere – unabhängig von Dauer und Reihenfolge.
    @Test func preferredSourceWinsOverLongerWorkout() {
        let start = day(2, 18)
        let pulse = workout(start.addingTimeInterval(10 * 60), minutes: 60, source: .playerPulse)
        let watch = workout(start, minutes: 95, source: .appleWatch)
        let other = workout(start, minutes: 100, source: .other)
        for order in [[pulse, watch, other], [other, watch, pulse], [watch, other, pulse]] {
            #expect(deduplicated(order).map(\.id) == [pulse.id])
        }
        #expect(deduplicated([other, watch]).map(\.id) == [watch.id])
        #expect(deduplicated([watch, other]).map(\.id) == [watch.id])
    }

    @Test func sourcePriorityIsOrdered() {
        #expect(HistoricalWorkout.Source.playerPulse < .appleWatch)
        #expect(HistoricalWorkout.Source.appleWatch < .other)
    }

    /// Gleiche Quelle: die längere Einheit bleibt (in beiden Reihenfolgen).
    @Test func sameSourceKeepsLongerWorkout() {
        let short = workout(day(2, 18), minutes: 60, source: .other)
        let long = workout(day(2, 17, 50), minutes: 75, source: .other)
        #expect(deduplicated([short, long]).map(\.id) == [long.id])
        #expect(deduplicated([long, short]).map(\.id) == [long.id])
    }

    /// Ein Duplikatpaar entfernt keine unabhängige Einheit am selben Tag.
    @Test func duplicatesDoNotSwallowOtherSessions() {
        let morning = workout(day(1, 8), minutes: 45, source: .other, sport: .running)
        let watch = workout(day(1, 18), minutes: 90)
        let pulse = workout(day(1, 18, 5), minutes: 85, source: .playerPulse)
        #expect(deduplicated([pulse, morning, watch]).map(\.id) == [morning.id, pulse.id])
    }
}

// MARK: - Plausibilität

struct HistoricalWorkoutPlausibilityTests {
    private func make(minutes: Double = 60, distance: Double? = nil, energy: Double? = nil) -> HistoricalWorkout? {
        HistoricalWorkout(start: day(1, 18), duration: minutes * 60, sport: .running, activityName: "Laufen",
                          distance: distance, energy: energy, source: .other)
    }

    /// Fehlstart (zu kurz) oder vergessenes Beenden (zu lang) → Workout verworfen, nie gekürzt. Grenzen gelten noch.
    @Test func implausibleDurationDropsWorkout() {
        let range = HistoricalWorkout.durationRange
        #expect(make(minutes: range.lowerBound / 60) != nil)
        #expect(make(minutes: range.upperBound / 60) != nil)
        #expect(make(minutes: range.lowerBound / 60 - 1) == nil)
        #expect(make(minutes: range.upperBound / 60 + 1) == nil)
        #expect(make(minutes: 0) == nil)
        #expect(make(minutes: -30) == nil)
        #expect(make(minutes: .nan) == nil)
        #expect(make(minutes: .infinity) == nil)
    }

    /// Unplausible Distanz/Energie → nur das Feld fehlt, das Workout bleibt.
    @Test func implausibleFieldsBecomeNil() throws {
        let distance = HistoricalWorkout.distanceRange, energy = HistoricalWorkout.energyRange
        for bad in [distance.upperBound + 1, -1, .nan, .infinity] {
            let workout = try #require(make(distance: bad))
            #expect(workout.distance == nil)
        }
        for bad in [energy.upperBound + 1, -1, .nan] {
            let workout = try #require(make(energy: bad))
            #expect(workout.energy == nil)
        }
        let valid = try #require(make(distance: distance.upperBound, energy: energy.upperBound))
        #expect(valid.distance == distance.upperBound && valid.energy == energy.upperBound)
        #expect(make(distance: 0, energy: 0)?.distance == 0)
        #expect(make()?.distance == nil && make()?.energy == nil) // nicht gemessen bleibt nil, nicht 0
    }

    @Test func endIsStartPlusDuration() throws {
        let workout = try #require(make(minutes: 90))
        #expect(workout.end == workout.start.addingTimeInterval(90 * 60))
    }
}

// MARK: - Mehrere Quellen: Schlaf und Tageswerte

struct SourcedCleaningTests {
    private func interval(_ start: Date, _ end: Date, watch: Bool) -> SourcedInterval {
        SourcedInterval(interval: DateInterval(start: start, end: end), isWatch: watch)
    }

    /// Watch und iPhone messen dieselbe Nacht: nur die Watch zählt (7 h), nicht die Vereinigung (9 h).
    @Test func watchSleepIsPreferred() {
        let nights = HealthCleaning.sleepNights(sourced: [
            interval(day(1, 22), day(0, 7), watch: false),
            interval(day(1, 23), day(0, 6), watch: true),
        ], calendar: berlin)
        #expect(nights == [DayValue(date: day(0), value: 7)])
    }

    /// Mehrere Watch-Phasen einer Nacht werden summiert; die Fremdquelle bleibt trotzdem außen vor.
    @Test func watchPhasesAreSummedWithoutOtherSources() {
        let nights = HealthCleaning.sleepNights(sourced: [
            interval(day(1, 22, 30), day(1, 23, 30), watch: true),
            interval(day(0, 0, 30), day(0, 6, 30), watch: true),
            interval(day(1, 21), day(0, 8), watch: false),
        ], calendar: berlin)
        #expect(nights == [DayValue(date: day(0), value: 7)])
    }

    /// Ohne Watch in dieser Nacht: alle Quellen, überlappend vereinigt (wie bisher). Entscheidung pro Nacht.
    @Test func withoutWatchAllSourcesAreMergedPerNight() {
        let nights = HealthCleaning.sleepNights(sourced: [
            interval(day(2, 23), day(1, 6), watch: false),
            interval(day(2, 22), day(1, 5), watch: false),
            interval(day(1, 23), day(0, 6), watch: true),
            interval(day(1, 22), day(0, 7), watch: false),
        ], calendar: berlin)
        #expect(nights == [DayValue(date: day(1), value: 8), DayValue(date: day(0), value: 7)])
    }

    @Test func noSleepSamplesGiveNoNights() {
        #expect(HealthCleaning.sleepNights(sourced: [], calendar: berlin).isEmpty)
    }

    /// Unplausible Nacht (> maxSleepHours) fällt weg – auch mit Watch-Vorrang wird nichts geschätzt.
    @Test func implausibleWatchNightIsDropped() {
        let nights = HealthCleaning.sleepNights(sourced: [interval(day(1, 6), day(0, 6), watch: true)], calendar: berlin)
        #expect(nights.isEmpty)
    }

    private func value(_ date: Date, _ value: Double, watch: Bool) -> SourcedValue {
        SourcedValue(date: date, value: value, isWatch: watch)
    }

    private func means(_ samples: [SourcedValue], valid: ClosedRange<Double> = HealthCleaning.restingHRRange) -> [DayValue] {
        HealthCleaning.dailyMeans(sourced: samples, valid: valid, calendar: berlin, now: now)
    }

    /// Watch-Werte in den letzten `sourceDecisionDays` Tagen → die GANZE Reihe nur aus der Watch (kein täglicher
    /// Quellenwechsel, der Veränderungen vortäuscht). Tage nur mit Fremdwerten fehlen dann – nie geschätzt.
    @Test func recentWatchValuesMakeWholeSeriesWatchOnly() {
        let result = means([
            value(day(0, 7), 50, watch: true), value(day(0, 8), 54, watch: true), value(day(0, 9), 70, watch: false),
            value(day(1, 7), 60, watch: false), value(day(40, 7), 64, watch: false),
        ])
        #expect(result == [DayValue(date: day(0), value: 52)])
    }

    /// Ohne Watch im Entscheidungszeitraum: alle gültigen Werte aller Quellen (auch alte Watch-Werte).
    @Test func withoutRecentWatchAllSourcesCount() {
        let old = HealthCleaning.sourceDecisionDays + 1
        let result = means([
            value(day(old, 7), 50, watch: true), value(day(1, 7), 60, watch: false), value(day(1, 8), 64, watch: false),
        ])
        #expect(result == [DayValue(date: day(old), value: 50), DayValue(date: day(1), value: 62)])
        let inside = HealthCleaning.sourceDecisionDays - 1
        #expect(means([value(day(inside, 12), 50, watch: true), value(day(1, 7), 60, watch: false)])
            == [DayValue(date: day(inside), value: 50)])
    }

    /// Zukünftige Watch-Werte (falsche Uhrzeit) entscheiden nichts.
    @Test func futureWatchValuesDoNotDecideSource() {
        let result = means([value(day(-1, 7), 50, watch: true), value(day(1, 7), 60, watch: false)])
        #expect(result.contains(DayValue(date: day(1), value: 60)))
    }

    /// Nur ungültige Watch-Werte → sie entscheiden die Quelle nicht; die gültigen der anderen Quelle zählen.
    @Test func invalidWatchValuesDoNotHideOtherSources() {
        let range = HealthCleaning.restingHRRange
        let result = means([
            value(day(0, 7), .nan, watch: true), value(day(0, 8), range.upperBound + 1, watch: true),
            value(day(0, 9), 55, watch: false),
        ])
        #expect(result == [DayValue(date: day(0), value: 55)])
    }

    /// Nur Unsinn → kein Tag, statt 0 oder eines geschätzten Werts.
    @Test func dailyMeansDropInvalidValues() {
        let range = HealthCleaning.hrvRange
        let result = means([
            value(day(0, 7), .nan, watch: true), value(day(0, 8), .infinity, watch: false),
            value(day(0, 9), range.lowerBound - 0.1, watch: false), value(day(1, 9), range.lowerBound, watch: false),
        ], valid: range)
        #expect(result == [DayValue(date: day(1), value: range.lowerBound)])
        #expect(means([]).isEmpty)
    }
}

// MARK: - Historie → Erholungsdaten

struct HealthHistoryTests {
    @Test func emptyHistoryGivesEmptyRecovery() {
        let recovery = HealthHistory().recovery
        #expect(recovery.sleepHours.isEmpty && recovery.restingHR.isEmpty && recovery.hrv.isEmpty)
        #expect(recovery.vo2max == nil)
    }

    /// Readiness sieht dieselben Tageswerte; VO₂max = jüngster Wert.
    @Test func recoveryUsesHistoryValues() {
        var history = HealthHistory()
        history.sleepHours = [DayValue(date: day(0), value: 7.5)]
        history.restingHR = [DayValue(date: day(0), value: 52)]
        history.hrv = [DayValue(date: day(0), value: 61)]
        history.vo2max = [DayValue(date: day(200), value: 44), DayValue(date: day(3), value: 47)]
        let recovery = history.recovery
        #expect(recovery.sleepHours == history.sleepHours)
        #expect(recovery.restingHR == history.restingHR)
        #expect(recovery.hrv == history.hrv)
        #expect(recovery.vo2max == DayValue(date: day(3), value: 47))
    }

    // MARK: Spiele ohne Uhr (seit 5.6 im merge statt `HealthHistory.including`)

    private func match(_ kickoff: Date, sessionMinutes: Int?, workoutID: UUID? = nil) -> MatchRecord {
        MatchRecord(date: kickoff, type: .match, minutesPlayed: 90, sessionMinutes: sessionMinutes, rpe: 7, workoutID: workoutID)
    }

    /// Spiel ohne Uhr mit Dauer → eigene Fußballeinheit ab Anstoß, Quelle manuell, gleiche ID; nach Start sortiert.
    @Test func manualMatchBecomesWorkout() throws {
        let game = match(day(2, 15), sessionMinutes: 110)
        let sessions = merged(matches: [game], history: [workout(day(5, 18), minutes: 60)])
        #expect(sessions.count == 2)
        let added = try #require(sessions.first { $0.id == game.id })
        #expect(added.start == game.date && added.duration == 110 * 60 && added.minutes == 110)
        #expect(added.sport == .football && added.source == .manual && added.kind == .match)
        #expect(sessions.map(\.start) == sessions.map(\.start).sorted())
    }

    /// Ohne (plausible) Dauer: Einheit ja (das Spiel fand statt), Minuten nein – keine erfundenen Minuten, nie 0.
    /// Mit `workoutID` auf eine fehlende Aufzeichnung (z. B. in Health gelöscht): seit 5.6 wie ein Spiel ohne Uhr.
    @Test func manualMatchWithoutDurationOrWithWatchIsSkipped() {
        let timeless = [
            match(day(2, 15), sessionMinutes: nil),
            match(day(3, 15), sessionMinutes: MatchRecord.sessionMinutesRange.upperBound + 1),
            match(day(4, 15), sessionMinutes: 2), // unter der Mindestdauer eines Workouts
        ]
        let sessions = merged(matches: timeless)
        #expect(sessions.map(\.id) == timeless.reversed().map(\.id)) // ältester zuerst
        #expect(sessions.allSatisfy { $0.minutes == nil && $0.load(.minutes) == nil && $0.load(.sessionRPE) == nil })
        let baseline = AthleteBaseline(sessions: sessions, health: HealthHistory(), window: .all, now: now, calendar: berlin)
        #expect(baseline.sessions == 3 && baseline.months.map(\.minutes) == [0] && baseline.averageSessionMinutes == nil)

        let orphan = match(day(6, 15), sessionMinutes: 100, workoutID: UUID())
        #expect(merged(matches: [orphan]).map { $0.source } == [.manual])
    }

    /// Überschneidet sich eine Watch-Aufzeichnung, bleibt die Aufzeichnung – nichts doppelt, auch nicht bei zwei Einträgen
    /// desselben Spiels. Ein Spiel an einem anderen Tag bleibt eigenständig.
    @Test func manualMatchOverlappingWatchIsDeduplicated() {
        let watch = workout(day(2, 14, 30), minutes: 120)
        let game = match(day(2, 15), sessionMinutes: 105)
        let sessions = merged(matches: [game], history: [watch])
        #expect(sessions.map(\.id) == [watch.id])
        #expect(sessions.first?.matchID == game.id)
        #expect(merged(matches: [game, match(day(2, 15), sessionMinutes: 105)], history: [watch]).map(\.id) == [watch.id])
        #expect(merged(matches: [match(day(1, 15), sessionMinutes: 100)], history: [watch]).count == 2)
    }

    // MARK: Ausschnitt für die Bereitschaft

    private func long() -> HealthHistory {
        let workouts = (0..<400).reversed().filter { !$0.isMultiple(of: 4) }.map { workout(day($0, 18), minutes: Double(40 + $0 % 50)) }
        let values = { (value: Double) in (0..<400).reversed().map { DayValue(date: day($0), value: value + Double($0 % 7)) } }
        return HealthHistory(workouts: workouts, sleepHours: values(6), restingHR: values(48), hrv: values(55),
                             vo2max: values(40), exerciseMinutes: values(30))
    }

    /// Tageswerte der letzten `days` Tage; VO₂max nur der jüngste; Workouts unverändert.
    @Test func recentKeepsWindowAndOldestWorkout() {
        let full = long()
        let days = 50
        let recent = full.recent(days: days, now: now, calendar: berlin)
        #expect(recent.sleepHours.contains { $0.date == day(days - 1) })
        #expect(!recent.sleepHours.contains { $0.date == day(days + 1) })
        #expect(recent.restingHR.count == recent.sleepHours.count && recent.hrv.count == recent.sleepHours.count)
        #expect(recent.vo2max == [full.vo2max.last!])
        // Seit 5.6 kürzt recent() nur noch Tagesreihen – Einheiten kommen als ActivitySession und bleiben vollständig.
        #expect(recent.workouts == full.workouts)
    }

    /// Die Bereitschaft ist mit dem Ausschnitt dieselbe wie mit der kompletten Historie – auch für die 7 Trend-Tage,
    /// die das Dashboard mit demselben (heute geschnittenen) Ausschnitt rechnet.
    @Test func recentGivesSameReadiness() {
        let full = long()
        for history in [full, HealthHistory(workouts: Array(full.workouts.suffix(30)))] {
            let recent = history.recent(now: now, calendar: berlin)
            for offset in 0..<7 {
                let at = berlin.date(byAdding: .day, value: -offset, to: now)!
                let a = Readiness(trainings: [], ratings: [:], health: history.recovery, history: history.workouts, now: at, calendar: berlin)
                let b = Readiness(trainings: [], ratings: [:], health: recent.recovery, history: recent.workouts, now: at, calendar: berlin)
                #expect(a.factors == b.factors, "Tag \(offset)")
                #expect(a.score == b.score, "Tag \(offset)")
            }
        }
        #expect(HealthHistory().recent(now: now, calendar: berlin).workouts.isEmpty)
    }
}
