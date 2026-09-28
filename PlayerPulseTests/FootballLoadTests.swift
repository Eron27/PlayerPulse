import Foundation
import Testing
@testable import PlayerPulse

// Fußball-Belastung (Phase 5.5): je Messgröße eine eigene Analyse, Hauptbelastung Session-RPE → HF → Trainingsminuten.
// Fester Zeitpunkt wie in RecoveryTests: Mittwoch 28.10.2026 12:00 MEZ, Kalender Europe/Berlin. „Tag d“ = d Tage vor heute.

private let berlin: Calendar = {
    var calendar = Calendar(identifier: .iso8601)
    calendar.timeZone = TimeZone(identifier: "Europe/Berlin")!
    return calendar
}()

private let now = berlin.date(from: DateComponents(year: 2026, month: 10, day: 28, hour: 12))!

private func day(_ daysAgo: Int, _ hour: Int = 0) -> Date {
    berlin.date(bySettingHour: hour, minute: 0, second: 0, of: berlin.date(byAdding: .day, value: -daysAgo, to: now)!)!
}

private func training(_ daysAgo: Int, hour: Int = 10, minutes: Double = 90, load: Double? = 100, type: SessionType = .training) -> Training {
    Training(id: UUID(), date: day(daysAgo, hour), duration: minutes * 60, distance: 0, energy: 0, averageHR: nil, maxHR: nil,
             session: SessionMetadata(type: type, load: load))
}

private func rate(_ trainings: [Training], _ rpe: Int) -> [UUID: TrainingFeedback] {
    Dictionary(uniqueKeysWithValues: trainings.map { ($0.id, TrainingFeedback(workoutID: $0.id, rpe: rpe, date: $0.date, type: $0.type)!) })
}

/// Spiel ohne Uhr, Anstoß 18 Uhr – mindestens 6 h von jedem Training um 10 Uhr entfernt (sonst gälte es als Duplikat).
private func manual(_ daysAgo: Int, sessionMinutes: Int? = 100, rpe: Int? = 8, workoutID: UUID? = nil) -> MatchRecord {
    MatchRecord(date: day(daysAgo, 18), type: .match, minutesPlayed: 90, sessionMinutes: sessionMinutes, rpe: rpe, workoutID: workoutID)
}

private func historical(_ daysAgo: Int, minutes: Double = 60, sport: HistoricalWorkout.Sport = .running) -> HistoricalWorkout {
    HistoricalWorkout(start: day(daysAgo, 7), duration: minutes * 60, sport: sport, activityName: sport.title, source: .appleWatch)!
}

private func football(_ trainings: [Training] = [], ratings: [UUID: TrainingFeedback] = [:], matches: [MatchRecord] = [],
                      history: [HistoricalWorkout] = []) -> FootballLoad {
    FootballLoad(trainings: trainings, ratings: ratings, matches: matches, history: history, now: now, calendar: berlin)
}

/// Jeden Tag 90 min mit HF-Belastung 100, 5 Wochen: Quotient 100 % in jeder Messgröße.
private let steady = (0...34).map { training($0) }
private let steadyHistory = (0...34).map { historical($0) }

// MARK: - Hauptbelastung

struct FootballLoadSelectionTests {
    /// Session-RPE = RPE × Dauer inkl. Aufwärmen: Training 7 × 90 = 630, Spiel ohne Uhr 8 × 95 = 760 (Einsatzminuten zählen nicht).
    @Test func sessionRPEIsRatingTimesSessionMinutes() {
        let session = training(0, load: 250)
        let game = MatchRecord(date: day(1, 18), type: .match, minutesPlayed: 70, sessionMinutes: 95, rpe: 8)
        let load = football([session], ratings: rate([session], 7), matches: [game])
        #expect(Array(load.sessionRPE.dailyLoads.suffix(2)) == [760, 630])
        #expect(load.sessionRPE.acuteByType == [.training: 630, .match: 760])
        #expect(load.sessions == 2 && load.rated == 2 && load.ratedShare == 1)
    }

    /// Genug bewertet → Session-RPE ist Hauptbelastung, auch wenn HF und Minuten ebenfalls einen Status hätten.
    @Test func ratedSessionsMakeSessionRPEPrimary() throws {
        let load = football(steady, ratings: rate(steady, 5), history: steadyHistory)
        #expect(load.candidates.map(\.metric) == [.sessionRPE, .heartRate, .minutes])
        let primary = try #require(load.primary)
        #expect(primary.metric == .sessionRPE)
        #expect(primary.acute == 7 * 5 * 90)
        #expect(load.shown?.metric == .sessionRPE)
    }

    /// Ohne Bewertungen → HF (nur PlayerPulse-Einheiten), Session-RPE ist gar keine Kandidatin.
    /// Seit 5.6 (E29) zählen Minuten aus JEDER Einheit mit bekannter Dauer – auch aus PlayerPulse-Einheiten ohne Health-Historie;
    /// nil nur ohne jede Einheit mit Dauer (z. B. nur Spiele ohne Uhr ohne Dauerangabe).
    @Test func withoutRatingsHeartRateIsPrimary() throws {
        let load = football(steady)
        #expect(load.ratedShare == 0)
        #expect(load.minutes?.acute == Double(7 * 90))
        #expect(load.candidates.map(\.metric) == [.heartRate, .minutes])
        #expect(try #require(load.primary).metric == .heartRate)
        #expect(load.supplementary.map(\.metric) == [.minutes]) // Session-RPE ohne Werte erscheint nicht als „0“
        #expect(football(matches: [manual(1, sessionMinutes: nil)]).minutes == nil)
    }

    /// HF ohne Status (zu kurz), Historie mit Status → Minuten sind Hauptbelastung, die kurze HF steht nur ergänzend da.
    @Test func minutesTakeOverWhenHeartRateHasNoStatus() throws {
        let recentHR = (0...9).map { training($0, load: 300) }
        let load = football(recentHR, history: steadyHistory)
        #expect(load.heartRate.status == nil)
        #expect(try #require(load.primary).metric == .minutes)
        #expect(load.supplementary.map(\.metric) == [.heartRate])
    }

    /// Grenze: genau 80 % bewertet → Session-RPE; eine Bewertung weniger → HF.
    @Test func minimumRatedShareIsInclusive() throws {
        let window = (0..<10).map { training($0 * 3) } // Tage 0…27
        let older = (28...34).map { training($0) }      // außerhalb der 28 Tage, zählt nicht zum Anteil
        let needed = Int((Double(window.count) * FootballLoad.minimumRatedShare).rounded(.up))
        let enough = football(window + older, ratings: rate(Array(window.prefix(needed)) + older, 5))
        #expect(enough.sessions == window.count && enough.rated == needed)
        #expect(enough.ratedShare >= FootballLoad.minimumRatedShare)
        #expect(try #require(enough.primary).metric == .sessionRPE)

        let tooFew = football(window + older, ratings: rate(Array(window.prefix(needed - 1)) + older, 5))
        #expect(tooFew.ratedShare < FootballLoad.minimumRatedShare)
        #expect(!tooFew.candidates.contains { $0.metric == .sessionRPE })
        #expect(try #require(tooFew.primary).metric == .heartRate)
    }

    /// Bewertet heißt: ergibt einen gültigen Session-RPE-Wert. Spiel ohne Dauer oder ohne RPE ist eine Einheit, aber unbewertet.
    @Test func ratedMeansValidSessionRPE() {
        let zeroDuration = training(3, minutes: 0)
        let load = football([zeroDuration], ratings: rate([zeroDuration], 6),
                            matches: [manual(1, sessionMinutes: nil), manual(2, rpe: nil), manual(4)])
        #expect(load.sessions == 4)
        #expect(load.rated == 1)
        #expect(load.ratedShare == 0.25)
    }
}

// MARK: - Spiele ohne Uhr

struct FootballLoadManualMatchTests {
    /// Spiele ohne Uhr zählen als Einheiten – bewertet heben, unbewertet senken den Anteil.
    @Test func manualMatchesCountAsSessions() {
        let matches = [manual(1), manual(2, rpe: nil)]
        #expect(Set(merged([training(5)], matches: matches).filter { $0.source == .manual }.map(\.id)) == Set(matches.map(\.id)))
        let load = football([training(5)], matches: matches)
        #expect(load.sessions == 3)
        #expect(load.rated == 1)
    }

    /// Überlappt eine Watch-Aufzeichnung mit Aufwärmen … Abpfiff, ist es dasselbe Spiel: nicht doppelt – weder Einheit noch Belastung.
    @Test func overlappingWatchRecordingIsNotCountedTwice() {
        let watch = Training(id: UUID(), date: day(2, 17), duration: 120 * 60, distance: 0, energy: 0, averageHR: nil, maxHR: nil,
                             session: SessionMetadata(type: .match, load: 300))
        let game = manual(2, sessionMinutes: 100, rpe: 9)
        let sessions = merged([watch], ratings: rate([watch], 8), matches: [game])
        #expect(sessions.map(\.id) == [watch.id] && sessions.first?.matchID == game.id)
        let load = football([watch], ratings: rate([watch], 8), matches: [game])
        #expect(load.sessions == 1 && load.rated == 1)
        #expect(load.sessionRPE.acute == 8 * 120)
    }

    /// Mit dem Workout verknüpft → das Workout zählt, der Datensatz nie zusätzlich. Die eigene Bewertung der Aufzeichnung (7)
    /// gewinnt über die RPE aus dem Spiel-Formular (8) – Belastung = 7 × Dauer der Aufzeichnung.
    /// Fehlt die verknüpfte Aufzeichnung (gelöscht, nicht synchronisiert), zählt das Spiel seit 5.6 selbst (Fensterregel/eigenständig).
    @Test func linkedMatchIsNotASession() {
        let own = training(5)
        let linked = manual(1, workoutID: own.id)
        #expect(merged([own], matches: [linked]).map(\.id) == [own.id])
        let load = football([own], ratings: rate([own], 7), matches: [linked])
        #expect(load.sessions == 1 && load.rated == 1)
        #expect(load.sessionRPE.acute == Double(7 * 90)) // nicht 7 × 90 + 8 × 100

        let orphan = manual(1, workoutID: UUID())
        #expect(merged([own], matches: [orphan]).map(\.id) == [own.id, orphan.id])
        #expect(football([own], matches: [orphan]).sessionRPE.acute == 8 * 100)
    }

    /// 28-Tage-Fenster für den Anteil: Tag 27 zählt, Tag 28 und künftige Einheiten nicht.
    @Test func windowIsTwentyEightDays() {
        let load = football([training(27), training(28), training(-1)], matches: [manual(27), manual(28), manual(-1)])
        #expect(load.sessions == 2)
        #expect(load.rated == 1)
    }
}

// MARK: - Fußball aus anderen Apps, HF-Anteil

struct FootballLoadExternalTests {
    private func external(_ daysAgo: Int, minutes: Double = 60, sport: HistoricalWorkout.Sport = .football,
                          source: HistoricalWorkout.Source = .other) -> HistoricalWorkout {
        HistoricalWorkout(start: day(daysAgo, 7), duration: minutes * 60, sport: sport, activityName: sport.title, source: source)!
    }

    private func rateWorkouts(_ workouts: [HistoricalWorkout], _ rpe: Int) -> [UUID: TrainingFeedback] {
        Dictionary(uniqueKeysWithValues: workouts.map { ($0.id, TrainingFeedback(workoutID: $0.id, rpe: rpe, date: $0.start, type: .training)!) })
    }

    /// Session-RPE eines fremden Workouts: RPE × Workout-Dauer, als Training; ohne gültige Bewertung nil.
    @Test func sessionRPEEntryOfExternalWorkout() {
        let workout = external(2, minutes: 60)
        let rated = ActivitySession(workout: workout, rating: rateWorkouts([workout], 6)[workout.id])
        #expect(rated.load(.sessionRPE)
            == LoadEntry(date: workout.start, load: 360, type: .training, metric: .sessionRPE, source: .otherApp, sessionID: workout.id))
        for rpe in [nil, 0, 11] as [Int?] {
            var session = ActivitySession(workout: workout, rating: nil)
            session.rating = rpe.map { ActivitySession.Rating(rpe: $0, source: .phone) }
            #expect(session.load(.sessionRPE) == nil, "\(String(describing: rpe))")
        }
    }

    /// Unbewerteter Fußball aus anderen Apps ist eine Einheit ohne RPE und ohne HF – er senkt beide Anteile.
    /// 8 von 10 → Session-RPE und HF bleiben Kandidaten; 8 von 11 → keine von beiden, es bleiben die Minuten.
    @Test func externalFootballLowersBothShares() throws {
        let own = (0..<8).map { training($0 * 3) } // Tage 0…21, alle bewertet und mit HF
        let ratings = rate(own, 6)
        let two = [external(1), external(4)]
        let atLimit = football(own, ratings: ratings, history: two)
        #expect(atLimit.sessions == 10 && atLimit.rated == 8 && atLimit.measured == 8)
        #expect(atLimit.candidates.map(\.metric) == [.sessionRPE, .heartRate, .minutes])

        let below = football(own, ratings: ratings, history: two + [external(7)])
        #expect(below.sessions == 11)
        #expect(below.candidates.map(\.metric) == [.minutes])
        #expect(try #require(below.shown).metric == .minutes)
    }

    /// Bewerteter Fußball aus einer anderen App zählt als bewertet und geht in die Session-RPE ein – nie in HF oder als 0.
    @Test func ratedExternalWorkoutCounts() throws {
        let workout = external(1, minutes: 75)
        let load = football(ratings: rateWorkouts([workout], 8), history: [workout])
        #expect(load.sessions == 1 && load.rated == 1 && load.measured == 0)
        #expect(load.sessionRPE.acute == 8 * 75)
        #expect(load.heartRate.historyDays == 0)
        #expect(load.candidates.map(\.metric) == [.sessionRPE, .minutes])
        #expect(try #require(load.shown).metric == .sessionRPE)
    }

    /// Nur Fußball ist eine Fußballeinheit: ein bewerteter Lauf oder die PlayerPulse-Einheit in der Historie zählen hier nicht
    /// (zusätzlich); das Spiel ohne Uhr steht genau einmal da (früher per `including`, seit 5.6 im merge).
    @Test func onlyForeignFootballIsExternal() {
        let run = external(1, sport: .running)
        let ownTraining = training(2)
        let ownInHistory = HistoricalWorkout(id: ownTraining.id, start: ownTraining.date, duration: ownTraining.duration,
                                             sport: .football, activityName: "Fußball", source: .playerPulse)!
        let game = manual(3)
        let sessions = merged([ownTraining], ratings: rateWorkouts([run], 7), matches: [game], history: [run, ownInHistory])
        #expect(sessions.map(\.id) == [game.id, ownTraining.id, run.id])
        let load = football([ownTraining], ratings: rateWorkouts([run], 7), matches: [game], history: [run, ownInHistory])
        #expect(load.sessions == 2) // PlayerPulse-Einheit + Spiel ohne Uhr
        #expect(load.rated == 1)    // nur das Spiel
        // Fußball-Belastung: der bewertete Lauf (7 × 60) darf nicht in die Session-RPE – sonst stiege sie, ohne dass der Lauf
        // im Bewertungsanteil zählt.
        #expect(load.sessionRPE.acute == 800)
    }

    /// Spielwoche ohne Uhr: 2 HF-Trainings + 2 Spiele ohne Uhr → HF deckt nur 50 % ab und ist nicht Hauptbelastung.
    @Test func matchWeekWithoutWatchFallsBackToMinutes() throws {
        let own = [training(2), training(5)]
        let games = [manual(1, rpe: nil), manual(4, rpe: nil)]
        let load = football(own, matches: games, history: steadyHistory)
        #expect(load.sessions == 4 && load.measured == 2 && load.measuredShare == 0.5)
        #expect(!load.candidates.contains { $0.metric == .heartRate })
        #expect(try #require(load.primary).metric == .minutes)
        #expect(load.supplementary.map(\.metric) == [.heartRate]) // HF der beiden Trainings bleibt als eigene Zahl sichtbar
    }

    /// Auch eine HF-Analyse MIT Status verliert, wenn zu viele Einheiten ohne HF sind (hier 28 von 36 < 80 %).
    @Test func heartRateWithStatusNeedsMeasuredShare() throws {
        let games = (0..<8).map { manual($0 * 3 + 1, rpe: nil) }
        let load = football(steady, matches: games, history: steadyHistory)
        #expect(load.heartRate.status != nil)
        #expect(load.measuredShare < FootballLoad.minimumRatedShare)
        #expect(try #require(load.primary).metric == .minutes)

        let readiness = Readiness(trainings: steady, ratings: [:], health: RecoveryData(), matches: games, history: steadyHistory,
                                  now: now, calendar: berlin)
        #expect(readiness.factors.first { $0.kind == .load }?.detail.contains("(Trainingsminuten)") == true)
    }

    /// PlayerPulse-Einheiten ohne HF-Messung (Sensorausfall, Uhr vergessen) sind Einheiten, aber nicht gemessen:
    /// 28 mit HF + 8 ohne → 78 % → HF ist nicht Hauptbelastung, obwohl sie einen Status hätte.
    @Test func unmeasuredPlayerPulseSessionsLowerHeartRateShare() throws {
        let unmeasured = (0..<8).map { training($0 * 3 + 1, hour: 16, load: nil) }
        let load = football(steady + unmeasured, history: steadyHistory)
        #expect(load.sessions == 36 && load.measured == 28)
        #expect(load.heartRate.status != nil)
        #expect(!load.candidates.contains { $0.metric == .heartRate })
        #expect(try #require(load.primary).metric == .minutes)
    }

    /// Genug bewertet, aber Session-RPE erst seit 10 Tagen: HF ist Hauptwert, Session-RPE ergänzend „noch kurzer Verlauf“ –
    /// nicht „unvollständig“, und der Grund steht dabei.
    @Test func shortSessionRPEHistoryIsLabelledAsSuch() throws {
        let recent = (0...9).map { training($0) }
        let old = (28...34).map { training($0) } // nur HF, außerhalb des Bewertungsfensters
        let load = football(recent + old, ratings: rate(recent, 5))
        #expect(load.ratedShare == 1)
        #expect(load.sessionRPE.status == nil)
        #expect(try #require(load.shown).metric == .heartRate)
        let text = try #require(load.supplementaryText)
        #expect(text.contains("Session-RPE \(7 * 5 * 90) (noch kurzer Verlauf)"))
        #expect(!text.contains("unvollständig"))
        #expect(try #require(load.basis).contains("Session-RPE hat noch keine 2 Wochen Verlauf"))
    }

    /// Spiel ohne Uhr + Aufzeichnung derselben Partie mit einer anderen App (z. B. Garmin → Health): Die Fensterregel (E20)
    /// gilt auch gegen fremde Aufzeichnungen – dieselbe Partie zählt einmal (Aufzeichnung gewinnt und wird seit 5.6 zum Spiel).
    @Test func manualMatchOverlappingForeignRecordingCountsOnce() {
        let game = manual(2, sessionMinutes: 100, rpe: 8)
        let recording = HistoricalWorkout(start: day(2, 17), duration: 120 * 60, sport: .football, activityName: "Fußball", source: .other)!
        let sessions = merged(matches: [game], history: [recording])
        #expect(sessions.map(\.id) == [recording.id])
        #expect(sessions.first?.matchID == game.id && sessions.first?.kind == .match)
        let load = football(ratings: rateWorkouts([recording], 8), matches: [game], history: [recording])
        #expect(load.sessions == 1)
        #expect(load.sessionRPE.acute == 8 * 120)
    }
}

// MARK: - Anzeige: Hauptwert + ergänzend, nie gemischt

struct FootballLoadDisplayTests {
    /// Jede Analyse rechnet nur ihre Messgröße: Session-RPE (630 + 760), HF (nur Watch: 250), Minuten (Health-Workouts: 90 + 45).
    @Test func eachAnalysisHoldsOnlyItsOwnMetric() throws {
        let session = training(0, load: 250)
        let game = manual(1, sessionMinutes: 95, rpe: 8)
        let history = [HistoricalWorkout(id: session.id, start: session.date, duration: session.duration, sport: .football,
                                         activityName: "Fußball", source: .playerPulse)!, historical(2, minutes: 45)]
        let load = football([session], ratings: rate([session], 7), matches: [game], history: history)
        #expect(load.sessionRPE.metric == .sessionRPE && load.sessionRPE.acute == 630 + 760)
        #expect(load.heartRate.metric == .heartRate && load.heartRate.acute == 250)
        let minutes = try #require(load.minutes)
        // Minuten aller Einheiten mit Dauer: Training 90 + Lauf 45 + Spiel ohne Uhr 95 (E24, früher per `including`).
        #expect(minutes.metric == .minutes && minutes.acute == 90 + 45 + 95)
    }

    /// Hauptwert Session-RPE, HF und Minuten nur ergänzend – jede Messgröße genau einmal.
    /// Minuten seit 5.6 aus allen Einheiten: 7 × (90 PlayerPulse + 60 Lauf) = 1050 (früher nur die Historie: 420).
    @Test func supplementaryListsOtherMetricsOnce() throws {
        let load = football(steady, ratings: rate(steady, 5), history: steadyHistory)
        #expect(load.supplementary.map(\.metric) == [.heartRate, .minutes])
        let text = try #require(load.supplementaryText)
        #expect(text.contains("HF-Belastung 700"))
        #expect(text.contains("Trainingsminuten 1050 min"))
        #expect(!text.contains("Session-RPE"))
    }

    /// Lückenhafte Session-RPE (unter 80 % bewertet) ist nie Hauptwert – ergänzend nur als „unvollständig“ gekennzeichnet.
    @Test func incompleteSessionRPEIsMarked() throws {
        let load = football(steady, ratings: rate(steady.filter { $0.date >= day(6) }, 5))
        #expect(try #require(load.shown).metric == .heartRate)
        #expect(load.supplementary.map(\.metric) == [.sessionRPE, .minutes]) // Minuten seit 5.6 auch aus PlayerPulse-Einheiten
        #expect(try #require(load.supplementaryText).contains("Session-RPE 3150 (unvollständig)"))
    }

    /// Ergänzend nur mit Belastung in den letzten 7 Tagen; ohne weitere Messgröße kein Text.
    @Test func supplementaryNeedsRecentLoad() {
        let oldHR = (8...34).map { training($0) }
        let load = football(oldHR, history: steadyHistory.filter { $0.start < day(20) })
        #expect(load.heartRate.acute == 0 && load.minutes?.acute == 0)
        #expect(load.supplementary.isEmpty)
        #expect(load.supplementaryText == nil)
    }

    /// Grund der Wahl steht dabei: „Session-RPE ab 80 % bewerteter Einheiten – 7 von 28 …“.
    @Test func basisExplainsTheChoice() throws {
        let window = steady.filter { $0.date >= day(27) }
        let partly = football(steady, ratings: rate(window.filter { $0.date >= day(6) }, 5))
        let basis = try #require(partly.basis)
        #expect(basis.contains("\(Int(FootballLoad.minimumRatedShare * 100)) %"))
        #expect(basis.contains("7 von \(window.count)"))

        let rated = try #require(football(steady, ratings: rate(steady, 5)).basis)
        #expect(rated.contains("Session-RPE"))
        #expect(football().basis == nil)
    }

    /// Eigenschaften über viele Kombinationen: nie dieselbe Messgröße doppelt, ergänzend nie die gezeigte, nur mit Belastung;
    /// Reihenfolge Session-RPE → HF → Minuten; die Bereitschaft nutzt dieselbe Hauptbelastung.
    @Test func invariantsHoldForAllCombinations() {
        let trainingSets: [[Training]] = [[], steady, (0...34).map { training($0, load: nil) },
                                          (0...9).map { training($0) }]
        let historySets: [[HistoricalWorkout]] = [[], steadyHistory, Array(steadyHistory.prefix(5))]
        let matchSets: [[MatchRecord]] = [[], [manual(2)], [manual(3, rpe: nil)]] // Anstoß ≥ 42 h her: keine 24-h-Spielregel
        let order: [LoadMetric] = [.sessionRPE, .heartRate, .minutes]
        for trainings in trainingSets {
            for ratingCase in 0..<3 {
                let ratings = ratingCase == 0 ? [:] : rate(ratingCase == 1 ? trainings : Array(trainings.prefix(trainings.count / 2)), 6)
                for history in historySets {
                    for matches in matchSets {
                        let load = football(trainings, ratings: ratings, matches: matches, history: history)
                        let label = "T\(trainings.count) R\(ratingCase) H\(history.count) M\(matches.count)"
                        let supplementary = load.supplementary.map(\.metric)
                        #expect(Set(supplementary).count == supplementary.count, "\(label)")
                        #expect(!supplementary.contains { $0 == load.shown?.metric }, "\(label)")
                        #expect(load.supplementary.allSatisfy { $0.acute > 0 }, "\(label)")
                        #expect(load.candidates.map(\.metric) == order.filter(load.candidates.map(\.metric).contains), "\(label)")
                        #expect(load.candidates.contains { $0.metric == .sessionRPE } == (load.ratedShare >= FootballLoad.minimumRatedShare), "\(label)")
                        // Ohne Fußballeinheiten fehlt keine HF-Messung – HF bleibt Kandidatin („keine Belastung in 4 Wochen“).
                        #expect(load.candidates.contains { $0.metric == .heartRate } == (load.sessions == 0 || load.measuredShare >= FootballLoad.minimumRatedShare), "\(label)")
                        #expect(load.primary.map { $0.metric == load.shown?.metric && $0.status != nil } ?? true, "\(label)")
                        #expect(load.shown.map { $0.historyDays > 0 } ?? true, "\(label)")
                        #expect((load.shown == nil) == (load.basis == nil), "\(label)")

                        let factor = Readiness(trainings: trainings, ratings: ratings, health: RecoveryData(), matches: matches,
                                               history: history, now: now, calendar: berlin).factors.first { $0.kind == .load }
                        #expect((factor == nil) == (load.primary == nil), "\(label)") // kein Spiel < 24 h in diesen Fällen
                        if let primary = load.primary, primary.percent != nil {
                            #expect(factor?.detail.contains("(\(primary.metric.title))") == true, "\(label)")
                        }
                    }
                }
            }
        }
    }
}
