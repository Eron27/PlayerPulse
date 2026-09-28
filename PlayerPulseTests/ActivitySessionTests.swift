import Foundation
import Testing
@testable import PlayerPulse

// Phase 5.6 (E29): ActivitySession – das eine Modell für jede Einheit, aus den Quellen zusammengesetzt, nie gespeichert.
// Fester Zeitpunkt wie in RecoveryTests: Mittwoch 28.10.2026 12:00 MEZ, Kalender Europe/Berlin. „Tag d“ = d Tage vor heute.

private let berlin: Calendar = {
    var calendar = Calendar(identifier: .iso8601)
    calendar.timeZone = TimeZone(identifier: "Europe/Berlin")!
    return calendar
}()

private let now = berlin.date(from: DateComponents(year: 2026, month: 10, day: 28, hour: 12))!

private func day(_ daysAgo: Int, _ hour: Int = 10) -> Date {
    berlin.date(bySettingHour: hour, minute: 0, second: 0, of: berlin.date(byAdding: .day, value: -daysAgo, to: now)!)!
}

private func training(_ daysAgo: Int = 0, minutes: Double = 90, type: SessionType = .training, load: Double? = nil,
                      distance: Double = 0, energy: Double = 0, averageHR: Double? = nil, maxHR: Double? = nil) -> Training {
    Training(id: UUID(), date: day(daysAgo), duration: minutes * 60, distance: distance, energy: energy, averageHR: averageHR,
             maxHR: maxHR, session: SessionMetadata(type: type, load: load))
}

private func workout(_ sport: HistoricalWorkout.Sport = .football, source: HistoricalWorkout.Source = .appleWatch, minutes: Double = 60,
                     name: String = "Fußball", indoor: Bool = false, distance: Double? = nil, energy: Double? = nil,
                     averageHR: Double? = nil, maxHR: Double? = nil) -> HistoricalWorkout {
    HistoricalWorkout(start: day(1, 18), duration: minutes * 60, sport: sport, activityName: name, isIndoor: indoor,
                      distance: distance, energy: energy, averageHR: averageHR, maxHR: maxHR, source: source)!
}

// MARK: - Arten

struct ActivitySessionKindTests {
    /// Jede Trainingsart hat genau eine Art der Einheit, und zurück kommt dieselbe Trainingsart (für LoadEntry.type).
    /// Läuft über allCases: eine neu angehängte Trainingsart ist automatisch mitgeprüft.
    @Test func sessionTypeRoundTrips() {
        #expect(SessionType.allCases.map(ActivitySession.Kind.init) == [.teamTraining, .match, .friendly, .individual])
        for type in SessionType.allCases {
            #expect(ActivitySession.Kind(type).sessionType == type, "\(type)")
        }
    }

    /// Aufwärmen gehört zum Mannschaftstraining (E7), Lauf und Sonstiges zählen in Aufschlüsselungen als individuell.
    @Test func kindsWithoutSessionTypeMapSensibly() {
        #expect(ActivitySession.Kind.allCases.map(\.sessionType) == [.training, .match, .friendly, .individual, .training, .individual, .individual])
    }

    @Test func footballAndMatchKinds() {
        #expect(ActivitySession.Kind.allCases.filter(\.isFootball) == [.teamTraining, .match, .friendly, .individual, .warmup])
        #expect(ActivitySession.Kind.allCases.filter(\.isMatch) == [.match, .friendly])
        #expect(ActivitySession.Kind.allCases.filter(\.isMatch).allSatisfy { $0.isFootball })
    }

    /// Sportart für Basislinie/Statistik folgt der Art: Fußball, Laufen, Sonstiges.
    @Test func sportFollowsKind() {
        let sports = ActivitySession.Kind.allCases.map { kind -> HistoricalWorkout.Sport in
            var session = ActivitySession(training: training(), rating: nil)
            session.kind = kind
            return session.sport
        }
        #expect(sports == [.football, .football, .football, .football, .football, .running, .other])
    }
}

// MARK: - Quellen

struct ActivitySessionSourceTests {
    /// PlayerPulse-Workout: alles aus dem Training, HF-Belastung (TRIMP) erhalten, Bewertung mit ihrer Quelle.
    @Test func fromPlayerPulseTraining() {
        let source = training(2, minutes: 95, type: .friendly, load: 287.5, distance: 8400, energy: 720, averageHR: 151, maxHR: 188)
        let rating = TrainingFeedback.rating(source.id, 8, date: source.date, type: .friendly, source: .phone)
        let session = ActivitySession(training: source, rating: rating)
        #expect(session.id == source.id && session.workoutID == source.id)
        #expect(session.source == .playerPulse)
        #expect(session.kind == .friendly)
        #expect(session.start == source.date && session.duration == 95 * 60 && session.end == source.date.addingTimeInterval(95 * 60))
        #expect(session.title == SessionType.friendly.title)
        #expect(!session.isIndoor)
        #expect(session.distance == 8400 && session.energy == 720)
        #expect(session.heartRate == ActivitySession.HeartRate(average: 151, max: 188, load: 287.5))
        #expect(session.rating == ActivitySession.Rating(rpe: 8, source: .phone))
        #expect(session.hasRoute == nil) // nicht geprüft – die Route lädt die Detailansicht per workoutID
        #expect(session.football == nil && session.matchID == nil)
        #expect(session.minutes == 95)
    }

    /// Training speichert „nicht gemessen“ als 0 – in der Einheit ist es wieder eine Lücke (nil), nie 0.
    /// Ohne jede HF-Messung gibt es gar keinen HF-Block; eine gemessene Belastung 0 bleibt 0.
    @Test func unmeasuredPlayerPulseValuesStayNil() {
        let bare = ActivitySession(training: training(), rating: nil)
        #expect(bare.distance == nil && bare.energy == nil && bare.heartRate == nil && bare.rating == nil)
        #expect(bare.loads.map(\.metric) == [.minutes])

        let zeroLoad = ActivitySession(training: training(load: 0), rating: nil)
        #expect(zeroLoad.heartRate == ActivitySession.HeartRate(average: nil, max: nil, load: 0))
        #expect(zeroLoad.load(.heartRate)?.load == 0)

        let pulseOnly = ActivitySession(training: training(averageHR: 140), rating: nil)
        #expect(pulseOnly.heartRate?.average == 140 && pulseOnly.heartRate?.load == nil)
        #expect(pulseOnly.load(.heartRate) == nil)
    }

    /// Workout-App der Apple Watch bzw. andere App: Quelle, Art aus der Sportart, Name/Indoor/Distanz/Energie/HF aus Health.
    /// Eine HF-Belastung hat ein fremdes Workout nie (E3) – auch wenn Health Pulswerte hat.
    @Test func fromHealthWorkout() {
        let watch = workout(.football, source: .appleWatch, minutes: 75, distance: 7300, energy: 610, averageHR: 148, maxHR: 190)
        let session = ActivitySession(workout: watch, rating: nil)
        #expect(session.id == watch.id && session.workoutID == watch.id)
        #expect(session.source == .appleWatch)
        #expect(session.kind == .teamTraining) // Unbekanntes wird als Training gelesen (E9)
        #expect(session.start == watch.start && session.duration == 75 * 60)
        #expect(session.title == "Fußball")
        #expect(session.distance == 7300 && session.energy == 610)
        #expect(session.heartRate == ActivitySession.HeartRate(average: 148, max: 190, load: nil))
        #expect(session.load(.heartRate) == nil)
        #expect(session.hasRoute == nil && session.football == nil && session.matchID == nil && session.rating == nil)

        let run = ActivitySession(workout: workout(.running, source: .other, name: "Laufen (drinnen)", indoor: true), rating: nil)
        #expect(run.source == .otherApp && run.kind == .run && run.sport == .running)
        #expect(run.title == "Laufen (drinnen)" && run.isIndoor)
        #expect(run.distance == nil && run.energy == nil && run.heartRate == nil) // nicht gemessen bleibt nil

        let ride = ActivitySession(workout: workout(.other, source: .other, name: "Radfahren"), rating: nil)
        #expect(ride.kind == .other && ride.sport == .other && !ride.kind.isFootball)
    }

    /// HF aus den Workout-Statistiken nur plausibel (30…250 bpm) – Grenzen gelten, außerhalb nil (nie korrigiert).
    @Test func implausibleHeartRateOfHealthWorkoutIsDropped() {
        let range = HistoricalWorkout.heartRateRange
        let edges = workout(averageHR: range.lowerBound, maxHR: range.upperBound)
        #expect(edges.averageHR == range.lowerBound && edges.maxHR == range.upperBound)
        for bad in [range.lowerBound - 1, range.upperBound + 1, 0, -1, .nan, .infinity] {
            let w = workout(averageHR: bad, maxHR: bad)
            #expect(w.averageHR == nil && w.maxHR == nil, "\(bad)")
            #expect(ActivitySession(workout: w, rating: nil).heartRate == nil, "\(bad)")
        }
        #expect(ActivitySession(workout: workout(averageHR: 150, maxHR: 400), rating: nil).heartRate
            == ActivitySession.HeartRate(average: 150, max: nil, load: nil))
    }

    /// Spiel ohne Uhr: Start = Anstoß, Dauer = eingegebene Dauer inkl. Aufwärmen, RPE vom iPhone, alle Spieldaten bereinigt.
    @Test func fromManualMatch() throws {
        let match = MatchRecord(date: day(3, 15), type: .friendly, opponent: "  FC Test ", position: "ZM", minutesPlayed: 75,
                                sessionMinutes: 110, role: .starter, goals: 1, assists: 2, teamGoals: 3, goalsConceded: 1, rpe: 7,
                                notes: " Knie ok ")
        let session = ActivitySession(match: match)
        #expect(session.id == match.id && session.matchID == match.id && session.workoutID == nil)
        #expect(session.source == .manual && session.kind == .friendly)
        #expect(session.start == match.date && session.duration == 110 * 60 && session.minutes == 110)
        #expect(session.title == "Spiel ohne Uhr")
        #expect(session.hasRoute == false) // ohne Uhr gibt es sicher keine Route
        #expect(session.distance == nil && session.energy == nil && session.heartRate == nil)
        #expect(session.rating == ActivitySession.Rating(rpe: 7, source: .phone))
        let football = try #require(session.football)
        #expect(football.kickoff == match.date)
        #expect(football.opponent == "FC Test" && football.position == "ZM" && football.notes == "Knie ok")
        #expect(football.minutesPlayed == 75 && football.role == .starter && football.goals == 1 && football.assists == 2)
        #expect(football.teamGoals == 3 && football.goalsConceded == 1 && football.result == .win)
    }

    /// Spielart: nur Testspiel bleibt Testspiel, alles andere (nil, unbekannte Trainingsart) ist ein Spiel.
    @Test func manualMatchKind() {
        let kinds = ([nil, .match, .friendly, .training, .individual] as [SessionType?]).map {
            ActivitySession(match: MatchRecord(date: day(1), type: $0)).kind
        }
        #expect(kinds == [.match, .match, .friendly, .match, .match])
    }

    /// Minimaler Datensatz (nur Anstoß): Einheit ja, aber keine Dauer, kein Ende, keine Belastung, keine Spieldaten – alles nil.
    @Test func minimalManualMatchHasOnlyGaps() throws {
        let session = ActivitySession(match: MatchRecord(date: day(1)))
        #expect(session.duration == nil && session.end == nil && session.minutes == nil)
        #expect(session.rating == nil && session.loads.isEmpty)
        let football = try #require(session.football)
        #expect(football.opponent == nil && football.minutesPlayed == nil && football.goals == nil && football.result == nil)
    }

    /// Ungültiges aus einer alten oder manipulierten Datei wird in der Einheit nil – nie geklemmt, nie 0.
    @Test func manualMatchUsesSanitizedValues() {
        let session = ActivitySession(match: MatchRecord(date: day(1), minutesPlayed: 200, sessionMinutes: 0, goals: -1, rpe: 11))
        #expect(session.duration == nil && session.rating == nil)
        #expect(session.football?.minutesPlayed == nil && session.football?.goals == nil)
    }
}

// MARK: - Dauer

struct ActivitySessionMinutesTests {
    /// Minuten nur für plausible Dauer (5 min … 6 h wie E23); Grenzen gelten, sonst nil – nie 0, kein NaN.
    @Test func minutesOnlyForPlausibleDuration() {
        let range = HistoricalWorkout.durationRange
        #expect(ActivitySession(training: training(minutes: range.lowerBound / 60), rating: nil).minutes == range.lowerBound / 60)
        #expect(ActivitySession(training: training(minutes: range.upperBound / 60), rating: nil).minutes == range.upperBound / 60)
        for minutes in [0, -1, range.lowerBound / 60 - 1, range.upperBound / 60 + 1, .nan, .infinity] as [Double] {
            let session = ActivitySession(training: training(minutes: minutes), rating: nil)
            #expect(session.minutes == nil, "\(minutes)")
            #expect(session.loads.isEmpty, "\(minutes)")
        }
        // Vergessen beendet: die Einheit bleibt (sichtbar, löschbar), nur ohne Minuten.
        let forgotten = ActivitySession(training: training(minutes: 9 * 60), rating: nil)
        #expect(forgotten.duration == 9 * 3600 && forgotten.end != nil && forgotten.minutes == nil)
    }

    /// Spiel ohne Uhr mit gültiger, aber sehr kurzer Dauer (1–4 min) ist unplausibel für Belastung → keine Minuten, keine Session-RPE.
    @Test func veryShortManualMatchHasNoMinutes() {
        let short = ActivitySession(match: MatchRecord(date: day(1), sessionMinutes: 4, rpe: 8))
        #expect(short.duration == 4 * 60 && short.minutes == nil && short.load(.sessionRPE) == nil)
        #expect(ActivitySession(match: MatchRecord(date: day(1), sessionMinutes: 5, rpe: 8)).load(.sessionRPE)?.load == 40)
    }
}

// MARK: - Belastung je Messgröße

struct ActivitySessionLoadTests {
    /// Eine Einheit, drei getrennte Werte: Session-RPE 8 × 90 = 720, HF-Belastung 350, Zeit 90 min – nie verrechnet,
    /// jeder Wert mit Messgröße (= Methode), Quelle und Einheit. Reihenfolge = LoadMetric.allCases (Priorität).
    @Test func eachMetricSeparatelyWithSourceAndSession() {
        let source = training(0, minutes: 90, type: .match, load: 350)
        let session = ActivitySession(training: source, rating: .rating(source.id, 8, date: source.date, type: .match))
        func entry(_ load: Double, _ metric: LoadMetric) -> LoadEntry {
            LoadEntry(date: source.date, load: load, type: .match, metric: metric, source: .playerPulse, sessionID: source.id)
        }
        #expect(session.load(.sessionRPE) == entry(720, .sessionRPE))
        #expect(session.load(.heartRate) == entry(350, .heartRate))
        #expect(session.load(.minutes) == entry(90, .minutes))
        #expect(session.loads == [entry(720, .sessionRPE), entry(350, .heartRate), entry(90, .minutes)])
        #expect(LoadMetric.allCases == [.sessionRPE, .heartRate, .minutes])
    }

    /// Welche Messgrößen es gibt, hängt nur an den Daten: fremde Workouts haben nie HF-Belastung, Spiele ohne Uhr auch nicht;
    /// unbewertet fehlt Session-RPE (Lücke, nie 0), ohne Dauer fehlen Session-RPE und Minuten.
    @Test func availableMetricsPerSource() {
        let rated = { (id: UUID) in TrainingFeedback.rating(id, 6) }
        let watchWorkout = workout(minutes: 60, averageHR: 150)
        let cases: [(ActivitySession, [LoadMetric], ActivitySession.Source)] = [
            (ActivitySession(training: training(load: 200), rating: nil), [.heartRate, .minutes], .playerPulse),
            (ActivitySession(workout: watchWorkout, rating: rated(watchWorkout.id)), [.sessionRPE, .minutes], .appleWatch),
            (ActivitySession(workout: workout(.running, source: .other), rating: nil), [.minutes], .otherApp),
            (ActivitySession(match: MatchRecord(date: day(1), sessionMinutes: 100, rpe: 8)), [.sessionRPE, .minutes], .manual),
            (ActivitySession(match: MatchRecord(date: day(1), rpe: 8)), [], .manual),
        ]
        for (session, metrics, source) in cases {
            #expect(session.loads.map(\.metric) == metrics, "\(source)")
            #expect(session.loads.allSatisfy { $0.source == source && $0.sessionID == session.id && $0.date == session.start }, "\(source)")
        }
    }

    /// Session-RPE nutzt die Dauer der ganzen Einheit inkl. Aufwärmen – nie Einsatzminuten (E6).
    @Test func sessionRPEUsesSessionMinutesNotMinutesPlayed() {
        let bench = ActivitySession(match: MatchRecord(date: day(1), minutesPlayed: 0, sessionMinutes: 100, rpe: 5))
        let full = ActivitySession(match: MatchRecord(date: day(1), minutesPlayed: 90, sessionMinutes: 100, rpe: 5))
        #expect(bench.load(.sessionRPE)?.load == 500 && full.load(.sessionRPE)?.load == 500)
    }

    /// LoadAnalysis(sessions:) verrechnet genau eine Messgröße: dieselben Einheiten ergeben je Messgröße ihre eigene Summe.
    @Test func analysisOfSessionsTakesOneMetric() {
        let own = training(0, minutes: 90, load: 350)
        let sessions = [
            ActivitySession(training: own, rating: .rating(own.id, 8, date: own.date)),
            ActivitySession(match: MatchRecord(date: day(1, 18), sessionMinutes: 100, rpe: 6)),
            ActivitySession(workout: workout(.running, source: .other, minutes: 30), rating: nil),
        ]
        let acute = LoadMetric.allCases.map { LoadAnalysis(sessions: sessions, metric: $0, now: now, calendar: berlin).acute }
        #expect(acute == [Double(720 + 600), 350, Double(90 + 100 + 30)])
        for metric in LoadMetric.allCases {
            let viaSessions = LoadAnalysis(sessions: sessions, metric: metric, now: now, calendar: berlin)
            let viaEntries = LoadAnalysis(entries: sessions.flatMap(\.loads), metric: metric, now: now, calendar: berlin)
            #expect(viaSessions.metric == metric)
            #expect(viaSessions.dailyLoads == viaEntries.dailyLoads, "\(metric)")
            #expect(viaSessions.acuteByType == viaEntries.acuteByType, "\(metric)")
        }
    }
}

// MARK: - Auswertungen über Einheiten

struct SessionAnalysisTests {
    /// Fußballeinheiten = alle Fußball-Arten (auch Aufwärmen, individuell); Lauf/Sonstiges nicht. Bewertet = gültige Session-RPE
    /// (Bewertung UND plausible Dauer), gemessen = HF-Belastung.
    @Test func footballLoadCountsFootballKindsOnly() {
        let sessions = ActivitySession.Kind.allCases.enumerated().map { index, kind -> ActivitySession in
            let source = training(index % 3, minutes: kind == .individual ? 2 : 60, load: index.isMultiple(of: 2) ? 100 : nil)
            var session = ActivitySession(training: source, rating: .rating(source.id, 6, date: source.date))
            session.kind = kind
            return session
        }
        let load = FootballLoad(sessions: sessions, now: now, calendar: berlin)
        #expect(load.sessions == 5) // teamTraining, match, friendly, individual, warmup
        #expect(load.rated == 4)    // individual: 2 min → keine Session-RPE
        #expect(load.measured == 3) // Index 0, 2, 4 (teamTraining, friendly, warmup)
        #expect(load.minutes?.acute == Double(6 * 60))
    }

    /// Gemessen = HF-Belastung (TRIMP), nicht bloß Pulswerte: Workout-App-Fußball und PlayerPulse ohne TRIMP zählen als ungemessen.
    @Test func measuredMeansHeartRateLoadNotPulse() {
        let pulseOnly = training(1, averageHR: 150, maxHR: 180)
        let foreign = workout(.football, source: .appleWatch, averageHR: 148, maxHR: 190)
        let sessions = [ActivitySession(training: pulseOnly, rating: nil), ActivitySession(workout: foreign, rating: nil)]
        #expect(sessions.allSatisfy { $0.heartRate != nil })
        let load = FootballLoad(sessions: sessions, now: now, calendar: berlin)
        #expect(load.sessions == 2 && load.measured == 0 && load.heartRate.historyDays == 0)
    }

    /// Woche, Basislinie, Wochenvergleich: Einheiten ohne (plausible) Dauer zählen als Einheit, aber nie mit geschätzten Minuten.
    @Test func timelessSessionsCountButAddNoMinutes() throws {
        let timed = ActivitySession(training: training(0, minutes: 60), rating: nil)
        let forgotten = ActivitySession(training: training(1, minutes: 9 * 60), rating: nil)
        let noDuration = ActivitySession(match: MatchRecord(date: day(0, 18), rpe: 8))
        let sessions = [forgotten, timed, noDuration]

        let week = WeekSummary(sessions: sessions, now: now, calendar: berlin)
        #expect(week.sessions == 3)
        #expect(week.duration == 60 * 60)
        #expect(week.days.map(\.minutes) == [0, 0, 60, 0, 0, 0, 0]) // Mo 26.10. … heute Mi

        let baseline = AthleteBaseline(sessions: sessions, health: HealthHistory(), window: .days30, now: now, calendar: berlin)
        #expect(baseline.sessions == 3 && baseline.averageSessionMinutes == 60)
        #expect(baseline.sessionsBySport == [.football: 3])

        let usual = (7..<40).map { ActivitySession(training: training($0, minutes: 60), rating: nil) }
        let comparison = try #require(WeekComparison.current(sessions: usual + sessions, now: now, calendar: berlin))
        #expect(comparison.minutes == 60)
    }
}
