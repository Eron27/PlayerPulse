import Foundation
import Testing
@testable import PlayerPulse

// Phase 5.6 (E29): ActivitySession.merge setzt jede Einheit genau einmal zusammen – Datenintegrität, Verknüpfen von Spielen
// ohne Uhr (E20), keine Doppelzählung und was daraus für Belastung und Bereitschaft folgt.
// Fester Zeitpunkt wie in RecoveryTests: Mittwoch 28.10.2026 12:00 MEZ, Kalender Europe/Berlin. „Tag d“ = d Tage vor heute.

private let berlin: Calendar = {
    var calendar = Calendar(identifier: .iso8601)
    calendar.timeZone = TimeZone(identifier: "Europe/Berlin")!
    return calendar
}()

private let now = berlin.date(from: DateComponents(year: 2026, month: 10, day: 28, hour: 12))!

private func day(_ daysAgo: Int, _ hour: Int = 0, _ minute: Int = 0) -> Date {
    berlin.date(bySettingHour: hour, minute: minute, second: 0, of: berlin.date(byAdding: .day, value: -daysAgo, to: now)!)!
}

/// PlayerPulse-Aufzeichnung (live aus dem TrainingStore).
private func own(_ start: Date, minutes: Double = 90, type: SessionType = .training, load: Double? = 100) -> Training {
    Training(id: UUID(), date: start, duration: minutes * 60, distance: 0, energy: 0, averageHR: nil, maxHR: nil,
             session: SessionMetadata(type: type, load: load))
}

/// Aufzeichnung einer anderen App bzw. der Workout-App der Apple Watch (aus der Health-Historie).
private func recording(_ start: Date, minutes: Double = 120, sport: HistoricalWorkout.Sport = .football,
                       source: HistoricalWorkout.Source = .other) -> HistoricalWorkout {
    HistoricalWorkout(start: start, duration: minutes * 60, sport: sport, activityName: sport.title, source: source)!
}

/// Spiel ohne Uhr (Spiel-Formular).
private func game(_ kickoff: Date, type: SessionType? = .match, sessionMinutes: Int? = 100, rpe: Int? = 8, minutesPlayed: Int? = 90,
                  opponent: String? = "FC Test", workoutID: UUID? = nil) -> MatchRecord {
    MatchRecord(date: kickoff, type: type, opponent: opponent, minutesPlayed: minutesPlayed, sessionMinutes: sessionMinutes,
                rpe: rpe, workoutID: workoutID)
}

private func rate(_ ids: [UUID], _ rpe: Int) -> [UUID: TrainingFeedback] {
    Dictionary(uniqueKeysWithValues: ids.map { ($0, TrainingFeedback.rating($0, rpe)) })
}

/// Aufwärmen … Abpfiff eines Spiels ohne Uhr (E20) – dieselbe Regel wie im merge.
private func window(_ match: MatchRecord) -> DateInterval {
    DateInterval(start: match.date.addingTimeInterval(-Readiness.warmupBeforeKickoff),
                 duration: Readiness.warmupBeforeKickoff + Readiness.manualMatchDuration)
}

private func overlaps(_ session: ActivitySession, _ match: MatchRecord) -> Bool {
    session.end.map { window(match).intersects(DateInterval(start: session.start, end: max(session.start, $0))) } ?? false
}

private extension Readiness {
    func factor(_ kind: RecoveryFactor.Kind) -> RecoveryFactor? { factors.first { $0.kind == kind } }
}

// MARK: - Datenintegrität

struct SessionMergeIntegrityTests {
    /// Deterministischer Zufall: dieselben Fälle bei jedem Lauf.
    private struct Seeded: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return state >> 11 | state << 53
        }
    }

    private struct Scenario {
        var trainings: [Training] = []
        var workouts: [HistoricalWorkout] = []
        var matches: [MatchRecord] = []
        var ratings: [UUID: TrainingFeedback] = [:]
        var hidden: Set<UUID> = []
    }

    /// Viele Einheiten dicht beieinander (3 Tage, halbstündlich), damit sich Aufzeichnungen und Spielfenster oft überlappen.
    private func scenario(_ seed: UInt64) -> Scenario {
        var g = Seeded(state: seed)
        func time() -> Date { day(Int.random(in: 0...2, using: &g), Int.random(in: 8...21, using: &g), [0, 30].randomElement(using: &g)!) }
        func chance(_ p: Double) -> Bool { Double.random(in: 0..<1, using: &g) < p }
        var s = Scenario()
        s.trainings = (0..<Int.random(in: 0...3, using: &g)).map { _ in
            own(time(), minutes: [0, 20, 60, 90, 120, 500].randomElement(using: &g)!, type: SessionType.allCases.randomElement(using: &g)!,
                load: chance(0.5) ? 100 : nil)
        }
        s.workouts = (0..<Int.random(in: 0...4, using: &g)).map { _ in
            let source = [HistoricalWorkout.Source.appleWatch, .other, .playerPulse].randomElement(using: &g)!
            // PlayerPulse-Workouts stehen auch in der Historie – meist dasselbe wie ein Training (gleiche UUID).
            if source == .playerPulse, let copy = s.trainings.randomElement(using: &g), copy.duration >= 300 {
                return HistoricalWorkout(id: copy.id, start: copy.date, duration: min(copy.duration, 6 * 3600), sport: .football,
                                         activityName: "Fußball", source: .playerPulse)!
            }
            return recording(time(), minutes: [20, 45, 90, 120].randomElement(using: &g)!,
                             sport: HistoricalWorkout.Sport.allCases.randomElement(using: &g)!, source: source)
        }
        let recordingIDs = s.trainings.map(\.id) + s.workouts.map(\.id)
        s.matches = (0..<Int.random(in: 0...3, using: &g)).map { _ in
            let link: UUID? = chance(0.6) ? nil : chance(0.7) ? recordingIDs.randomElement(using: &g) : UUID()
            return game(time(), type: [nil, .match, .friendly, .training].randomElement(using: &g)!,
                        sessionMinutes: chance(0.8) ? 100 : nil, rpe: chance(0.7) ? 7 : nil, workoutID: link)
        }
        for id in recordingIDs + s.matches.map(\.id) where chance(0.15) { s.hidden.insert(id) }
        for id in recordingIDs where chance(0.5) { s.ratings[id] = TrainingFeedback.rating(id, [3, 6, 9].randomElement(using: &g)!) }
        return s
    }

    /// Jede Aufzeichnung und jedes nicht verknüpfte Spiel genau einmal, nichts Ausgeblendetes, IDs eindeutig, ältester zuerst,
    /// Werte der Aufzeichnungen unverändert. Ein Spiel fehlt nur als Duplikat (seine Aufzeichnung trägt schon ein anderes Spiel).
    @Test func noSessionIsLostOrDuplicated() {
        for seed in UInt64(1)...3000 { // ~0,3 s; Fälle 934, 2131, 2700, 2982 zeigen den Turnier-Fehler
            let s = scenario(seed)
            let result = ActivitySession.merge(trainings: s.trainings, workouts: s.workouts, matches: s.matches, ratings: s.ratings,
                                               hidden: s.hidden)
            let label = "Fall \(seed)"
            let ids = result.map(\.id)
            #expect(Set(ids).count == ids.count, "\(label): doppelte Einheit")
            #expect(zip(result, result.dropFirst()).allSatisfy { $0.start <= $1.start }, "\(label): nicht sortiert")
            #expect(!result.contains { s.hidden.contains($0.id) || $0.matchID.map(s.hidden.contains) == true }, "\(label): ausgeblendet")
            let linkedMatches = result.compactMap(\.matchID)
            #expect(Set(linkedMatches).count == linkedMatches.count, "\(label): Spiel doppelt verknüpft")

            // Aufzeichnungen: PlayerPulse aus den Trainings, andere aus der Historie – jede genau einmal, Werte unverändert.
            let ownIDs = Set(s.trainings.map(\.id))
            for training in s.trainings where !s.hidden.contains(training.id) {
                let found = result.filter { $0.id == training.id }
                #expect(found.count == 1, "\(label): Training fehlt/doppelt")
                guard let session = found.first else { continue }
                #expect(session.source == .playerPulse && session.start == training.date && session.duration == training.duration, "\(label)")
                #expect(session.heartRate?.load == training.load, "\(label)")
                #expect(session.kind == (session.matchID == nil ? ActivitySession.Kind(training.type) : session.kind), "\(label)")
            }
            for workout in s.workouts where workout.source != .playerPulse && !ownIDs.contains(workout.id) && !s.hidden.contains(workout.id) {
                let found = result.filter { $0.id == workout.id }
                #expect(found.count == 1, "\(label): Workout fehlt/doppelt")
                #expect(found.first.map { $0.start == workout.start && $0.duration == workout.duration && $0.source != .playerPulse } == true, "\(label)")
            }
            // PlayerPulse-Workouts der Historie ohne Training erscheinen nicht (sonst doppelt, sobald die Trainings geladen sind).
            for workout in s.workouts where workout.source == .playerPulse && !ownIDs.contains(workout.id) {
                #expect(!ids.contains(workout.id), "\(label): PlayerPulse aus der Historie")
            }

            let recordings = result.filter { $0.source != .manual }
            var manualCount = 0
            for match in s.matches.map(\.sanitized) where !s.hidden.contains(match.id) {
                let target = recordings.first { $0.workoutID == match.workoutID }
                if let session = result.first(where: { $0.id == match.id }) {
                    // Eigenständig: Ziel fehlt und keine Fußball-Aufzeichnung überlappt Aufwärmen … Abpfiff.
                    manualCount += 1
                    #expect(session.source == .manual && session.matchID == match.id && session.start == match.date, "\(label)")
                    #expect(target == nil, "\(label): Ziel vorhanden, trotzdem eigenständig")
                    // Maßgeblich ist die Sportart der Aufzeichnung selbst: ein per `workoutID` zum Spiel gemachtes „Sonstiges“-Workout
                    // war beim Verknüpfen dieses Spiels ggf. noch kein Fußball (Grenzfall, siehe Bericht).
                    let football = recordings.filter { session in
                        ownIDs.contains(session.id) || s.workouts.first { $0.id == session.id }?.sport == .football
                    }
                    #expect(!football.contains { overlaps($0, match) }, "\(label): Überlappung ignoriert")
                } else if let linked = recordings.first(where: { $0.matchID == match.id }) {
                    // Verknüpft: ausdrücklich das Ziel, sonst eine überlappende Fußball-Aufzeichnung; Spiel-Formular liefert Art + Kontext.
                    if let target { #expect(linked.id == target.id, "\(label): falsches Ziel") }
                    else { #expect(linked.kind.isFootball && overlaps(linked, match), "\(label): falsche Aufzeichnung") }
                    #expect(linked.kind == (match.type == .friendly ? .friendly : .match), "\(label)")
                    #expect(linked.football == ActivitySession.FootballDetails(match), "\(label)")
                    let own = s.ratings[linked.id].map { ActivitySession.Rating(rpe: $0.rpe, source: $0.source) }
                    #expect(linked.rating == (own ?? match.rpe.map { ActivitySession.Rating(rpe: $0, source: .phone) }), "\(label)")
                } else {
                    // Weggefallen nur als Duplikat: das Ziel trägt bereits ein anderes Spiel bzw. ALLE überlappenden
                    // Fußball-Aufzeichnungen tun das. Sonst ist ein Spiel verloren gegangen (siehe tournamentMatchesLink…).
                    let holders = target.map { [$0] } ?? recordings.filter { $0.kind.isFootball && overlaps($0, match) }
                    #expect(!holders.isEmpty, "\(label): Spiel ohne Grund weggefallen")
                    #expect(holders.allSatisfy { $0.matchID != nil && $0.matchID != match.id }, "\(label): Spiel verloren")
                }
            }
            #expect(result.count == recordings.count + manualCount, "\(label)")
            let expectedRecordings = s.trainings.filter { !s.hidden.contains($0.id) }.count
                + s.workouts.filter { $0.source != .playerPulse && !ownIDs.contains($0.id) && !s.hidden.contains($0.id) }.count
            #expect(recordings.count == expectedRecordings, "\(label)")
        }
    }

    @Test func emptySourcesGiveNoSessions() {
        #expect(ActivitySession.merge(trainings: [], workouts: [], matches: [], ratings: [:]).isEmpty)
        #expect(ActivitySession.merge(trainings: [], workouts: [], matches: [], ratings: rate([UUID()], 5), hidden: [UUID()]).isEmpty)
    }

    /// Dieselbe UUID live als Training UND in der Historie – auch wenn die Historie sie (z. B. wegen fehlender Metadaten) nicht als
    /// PlayerPulse erkennt: eine Einheit, aus dem Training.
    @Test func sameWorkoutFromBothSourcesOnce() {
        let training = own(day(1, 10), type: .match, load: 250)
        let copy = HistoricalWorkout(id: training.id, start: training.date, duration: training.duration, sport: .football,
                                     activityName: "Fußball", source: .appleWatch)!
        let result = merged([training], history: [copy])
        #expect(result.count == 1 && result.first?.source == .playerPulse && result.first?.heartRate?.load == 250)
    }

    /// Bewertungen hängen an der Einheit (Schlüssel = Workout-UUID); verwaiste Bewertungen erzeugen keine Einheit.
    @Test func ratingsAttachToTheirSessionOnly() {
        let training = own(day(1, 10)), other = recording(day(2, 18))
        let result = merged([training], ratings: rate([training.id], 6).merging(rate([UUID()], 9)) { $1 }, history: [other])
        #expect(result.map(\.id) == [other.id, training.id])
        #expect(result.map(\.rating) == [nil, ActivitySession.Rating(rpe: 6, source: .watch)])
    }

    /// Ohne mehrdeutige Spielfenster ist das Ergebnis unabhängig von der Reihenfolge der Eingaben
    /// (TrainingStore liefert neueste zuerst, die Historie älteste zuerst, Spiele kommen aus einem Dictionary).
    @Test func inputOrderDoesNotMatterForUnambiguousInput() {
        let trainings = [own(day(1, 18), type: .match), own(day(3, 10)), own(day(5, 18))]
        let workouts = [recording(day(2, 17)), recording(day(4, 7), minutes: 45, sport: .running, source: .appleWatch)]
        let matches = [game(day(1, 18, 30)), game(day(2, 18)), game(day(6, 15), type: .friendly), game(day(5, 19), workoutID: trainings[2].id)]
        let ratings = rate([trainings[0].id, workouts[1].id], 7)
        let reference = merged(trainings, ratings: ratings, matches: matches, history: workouts)
        #expect(reference.count == 6) // 5 Aufzeichnungen + 1 eigenständiges Spiel
        #expect(merged(trainings.reversed(), ratings: ratings, matches: matches.reversed(), history: workouts.reversed()) == reference)
        let permuted = merged([trainings[1], trainings[2], trainings[0]], ratings: ratings,
                              matches: [matches[2], matches[0], matches[3], matches[1]], history: workouts)
        #expect(permuted == reference)
    }
}

// MARK: - Spiele ohne Uhr verknüpfen (E20) – keine Doppelzählung

struct SessionMergeMatchLinkTests {
    /// Spiel ohne Uhr + PlayerPulse-Aufzeichnung derselben Partie: EINE Einheit – Belastung von der Uhr (8 × 120), Kontext vom
    /// Formular, Art aus dem Formular. Der Spiel-Datensatz erscheint nicht zusätzlich.
    @Test func watchRecordingAndMatchEntryAreOneSession() throws {
        let watch = own(day(2, 17), minutes: 120, type: .match, load: 300)
        let entry = game(day(2, 18), type: .friendly, sessionMinutes: 100, rpe: 9)
        let result = merged([watch], ratings: rate([watch.id], 8), matches: [entry])
        #expect(result.map(\.id) == [watch.id])
        let session = try #require(result.first)
        #expect(session.matchID == entry.id && session.football == ActivitySession.FootballDetails(entry))
        #expect(session.kind == .friendly)
        #expect(session.rating == ActivitySession.Rating(rpe: 8, source: .watch)) // Bewertung der Aufzeichnung gewinnt
        #expect(session.loads.map(\.load) == [Double(8 * 120), 300, 120])
        let load = FootballLoad(sessions: result, now: now, calendar: berlin)
        #expect(load.sessions == 1 && load.rated == 1 && load.measured == 1)
        #expect(load.sessionRPE.acute == Double(8 * 120) && load.minutes?.acute == Double(120))
    }

    /// Workout-App ohne Bewertung + Spiel-Formular mit RPE: zählt als bewertet – RPE aus dem Formular × Dauer der AUFZEICHNUNG.
    @Test func unratedWorkoutAppRecordingTakesMatchRPE() throws {
        let workoutApp = recording(day(1, 17, 30), minutes: 120, source: .appleWatch)
        let entry = game(day(1, 18), sessionMinutes: 100, rpe: 7)
        let result = merged(matches: [entry], history: [workoutApp])
        let session = try #require(result.first)
        #expect(result.count == 1 && session.id == workoutApp.id && session.source == .appleWatch)
        #expect(session.kind == .match)
        #expect(session.rating == ActivitySession.Rating(rpe: 7, source: .phone))
        #expect(session.load(.sessionRPE)?.load == Double(7 * 120))
        #expect(session.load(.heartRate) == nil) // fremd: nie HF-Belastung (E3)
        let load = FootballLoad(sessions: result, now: now, calendar: berlin)
        #expect(load.sessions == 1 && load.rated == 1 && load.ratedShare == 1)
        #expect(load.sessionRPE.acute == 7 * 120)

        // Formular ohne RPE → bleibt unbewertet (Lücke, nie 0).
        let unrated = merged(matches: [game(day(1, 18), rpe: nil)], history: [workoutApp])
        #expect(unrated.first?.rating == nil && unrated.first?.load(.sessionRPE) == nil)
    }

    /// Ungültige RPE aus einer alten/manipulierten matches.json (der Store liest ungeprüft) wird beim Verknüpfen nie zur Bewertung.
    @Test func invalidMatchRPEFromFileIsNotTakenOver() {
        let workoutApp = recording(day(1, 17, 30), source: .appleWatch)
        let raw = game(day(1, 18), rpe: 12, workoutID: workoutApp.id)
        let result = merged(matches: [raw], history: [workoutApp])
        #expect(result.map(\.id) == [workoutApp.id])
        #expect(result.first?.rating == nil && result.first?.load(.sessionRPE) == nil)
    }

    /// Radfahrt zum Platz (Apple Watch, endet beim Aufwärmen): kein Fußball → nimmt das Spiel NICHT auf.
    /// Beide bleiben eigene Einheiten; die Spiel-Belastung kommt aus dem Formular (8 × 100), Minuten aus beiden.
    @Test func bikeRideToThePitchDoesNotSwallowMatch() {
        let ride = recording(day(1, 17), minutes: 40, sport: .other, source: .appleWatch)
        let entry = game(day(1, 18))
        let result = merged(matches: [entry], history: [ride])
        #expect(result.map(\.id) == [ride.id, entry.id])
        #expect(result.map(\.kind) == [.other, .match])
        #expect(result.first?.matchID == nil && result.first?.football == nil)
        let load = FootballLoad(sessions: result, now: now, calendar: berlin)
        #expect(load.sessions == 1 && load.rated == 1)
        #expect(load.sessionRPE.acute == 800 && load.minutes?.acute == Double(40 + 100))

        // Lauf zum Aufwärmen + Fußball-Aufzeichnung im selben Fenster: die Fußball-Aufzeichnung wird das Spiel.
        let run = recording(day(1, 17), minutes: 30, sport: .running, source: .appleWatch)
        let football = recording(day(1, 17, 50), minutes: 110)
        let both = merged(matches: [entry], history: [run, football])
        #expect(both.first { $0.id == football.id }?.matchID == entry.id)
        #expect(both.first { $0.id == run.id }?.matchID == nil && both.first { $0.id == run.id }?.kind == .run)
        #expect(both.count == 2)
    }

    /// Zwei Einträge desselben Spiels + eine Aufzeichnung → eine Einheit; der frühere Eintrag liefert den Kontext,
    /// der zweite fällt als Duplikat weg (bleibt in der Spiele-Liste). Kein zweites Spiel in Belastung oder Anteil.
    @Test func twoEntriesOfOneMatchCountOnce() {
        let watch = own(day(2, 17), minutes: 120, type: .match)
        let first = game(day(2, 18), opponent: "FC Erst"), second = game(day(2, 18, 15), opponent: "FC Zweit")
        for matches in [[first, second], [second, first]] {
            let result = merged([watch], matches: matches)
            #expect(result.map(\.id) == [watch.id])
            #expect(result.first?.football?.opponent == "FC Erst")
            #expect(FootballLoad(sessions: result, now: now, calendar: berlin).sessions == 1)
        }
    }

    /// Ausdrückliche Verknüpfung gewinnt über die Fensterregel – auch wenn eine andere Aufzeichnung näher liegt.
    @Test func explicitLinkWinsOverWindow() {
        let near = own(day(2, 17, 30), minutes: 120, type: .match)
        let chosen = recording(day(2, 14), minutes: 60)
        let entry = game(day(2, 18), workoutID: chosen.id)
        let result = merged([near], matches: [entry], history: [chosen])
        #expect(result.first { $0.id == chosen.id }?.matchID == entry.id)
        #expect(result.first { $0.id == near.id }?.matchID == nil)
        #expect(result.count == 2)
    }

    /// Verknüpfte Aufzeichnung ausgeblendet oder nicht (mehr) da → Fensterregel, sonst eigenständig – das Spiel geht nie verloren.
    @Test func hiddenOrMissingLinkTargetFallsBackToWindowRule() {
        let target = own(day(3, 10), type: .match)
        let overlapping = recording(day(2, 17, 30))
        let entry = game(day(2, 18), workoutID: target.id)

        let hiddenTarget = merged([target], matches: [entry], history: [overlapping], hidden: [target.id])
        #expect(hiddenTarget.map(\.id) == [overlapping.id] && hiddenTarget.first?.matchID == entry.id)

        let standalone = merged([target], matches: [entry], hidden: [target.id])
        #expect(standalone.map(\.id) == [entry.id] && standalone.first?.source == .manual)

        let missing = merged(matches: [entry])
        #expect(missing.map(\.id) == [entry.id] && missing.first?.load(.sessionRPE)?.load == Double(800))
    }

    /// Ausgeblendete Aufzeichnung fällt vor dem Verknüpfen weg: das Spiel steht für sich und zählt genau einmal.
    @Test func hiddenRecordingLeavesMatchStandalone() {
        let watch = own(day(2, 17), minutes: 120, type: .match)
        let entry = game(day(2, 18))
        let result = merged([watch], ratings: rate([watch.id], 9), matches: [entry], hidden: [watch.id])
        #expect(result.map(\.id) == [entry.id])
        let load = FootballLoad(sessions: result, now: now, calendar: berlin)
        #expect(load.sessions == 1 && load.sessionRPE.acute == 800 && load.heartRate.historyDays == 0)
    }

    /// Ausgeblendetes Spiel: weder eigene Einheit noch Kontext einer Aufzeichnung.
    @Test func hiddenMatchIsIgnoredEverywhere() {
        let watch = own(day(2, 17), minutes: 120, type: .match)
        let entry = game(day(2, 18))
        #expect(merged(matches: [entry], hidden: [entry.id]).isEmpty)
        let result = merged([watch], matches: [entry], hidden: [entry.id])
        #expect(result.map(\.id) == [watch.id] && result.first?.matchID == nil && result.first?.football == nil)
    }

    /// Spiel ohne Uhr ohne überlappende Aufzeichnung → eigene Einheit; Aufzeichnung knapp vor dem Aufwärmen bleibt getrennt.
    @Test func matchWithoutRecordingStandsAlone() {
        let entry = game(day(2, 18))
        let before = own(day(2, 15, 44), minutes: 30) // endet 16:14, Aufwärmen ab 17:15
        let after = recording(day(2, 19, 46), minutes: 60) // Abpfiff 19:45
        let result = merged([before], matches: [entry], history: [after])
        #expect(result.map(\.id) == [before.id, entry.id, after.id])
        #expect(result.allSatisfy { $0.id == entry.id ? $0.source == .manual : $0.matchID == nil })
    }

    /// Hallenturnier: zwei Spiele, beide mit der Uhr aufgezeichnet (13:30–15:00, 15:30–17:00), Einträge mit Anstoß 14:00 / 16:00.
    /// Spiel 1 überlappt BEIDE Aufzeichnungen (Fenster bis 15:45). Erwartet: jedes Spiel an „seine“ Aufzeichnung, keins verloren –
    /// unabhängig davon, in welcher Reihenfolge die Aufzeichnungen kommen (TrainingStore liefert neueste zuerst).
    @Test func tournamentMatchesLinkToTheirOwnRecordings() {
        let first = own(day(1, 13, 30), type: .match), second = own(day(1, 15, 30), type: .match)
        let a = game(day(1, 14), opponent: "A"), b = game(day(1, 16), opponent: "B")
        let oldestFirst = merged([first, second], matches: [a, b])
        #expect(oldestFirst.map(\.matchID) == [a.id, b.id])
        let newestFirst = merged([second, first], matches: [a, b])
        #expect(newestFirst.map(\.matchID) == [a.id, b.id])
        #expect(newestFirst.compactMap(\.football?.opponent) == ["A", "B"])
    }
}

// MARK: - Folgen für die Bereitschaft

struct SessionMergeReadinessTests {
    /// Gleichmäßige HF-Woche um 5 Uhr (weit weg von allen Spielfenstern unten): Belastungsfaktor mit Status.
    private let steady = (0...34).map { own(day($0, 5), load: 100) }

    private func loadFactor(_ trainings: [Training], matches: [MatchRecord] = [], history: [HistoricalWorkout] = []) -> RecoveryFactor? {
        Readiness(sessions: merged(steady + trainings, matches: matches, history: history), health: RecoveryData(), now: now, calendar: berlin)
            .factor(.load)
    }

    /// PlayerPulse als „Training“ gestartet, per Spiel-Formular als Spiel erfasst → die Einheit ist ein Spiel:
    /// Spielregel (< 24 h ab Ende der Aufzeichnung) greift – ohne Formular nicht.
    @Test func playerPulseTrainingWithMatchEntryTriggersMatchRule() throws {
        let recorded = own(day(1, 22, 30), type: .training, load: nil) // endet 00:00 → vor 12 h
        let entry = game(day(1, 23))
        let withEntry = try #require(loadFactor([recorded], matches: [entry]))
        #expect(withEntry.rating == .attention)
        #expect(withEntry.detail.contains("Spiel vor 12 h"))
        let withoutEntry = try #require(loadFactor([recorded]))
        #expect(!withoutEntry.detail.contains("Spiel vor"))
        #expect(merged([recorded], matches: [entry]).first?.kind == .match)
    }

    /// Fremde Aufzeichnung (z. B. Garmin) + Formular: Spielende = Ende der Aufzeichnung, nicht Anstoß + 105 min.
    @Test func foreignRecordingEndIsMatchEnd() throws {
        let garmin = recording(day(1, 20), minutes: 240) // 20:00–00:00 → Ende vor 12 h; Anstoß + 105 min wäre 22:30 (vor 13,5 h)
        let factor = try #require(loadFactor([], matches: [game(day(1, 20, 45))], history: [garmin]))
        #expect(factor.detail.contains("Spiel vor 12 h"))
        #expect(factor.rating == .attention)
    }

    /// Nur Bank (0 Einsatzminuten) → kein Spielabzug, auch wenn eine Aufzeichnung verknüpft ist; unbekannte Minuten zählen.
    @Test func benchOnlyLinkedMatchHasNoPenalty() throws {
        let recorded = own(day(1, 22, 30), type: .match, load: nil)
        let base = try #require(loadFactor([]))
        #expect(try #require(loadFactor([recorded], matches: [game(day(1, 23), minutesPlayed: 0)])) == base)
        #expect(try #require(loadFactor([recorded], matches: [game(day(1, 23), minutesPlayed: nil)])).rating == .attention)
    }

    /// Empfinden vergleicht nur Mannschaftstrainings: eine PlayerPulse-„Training“-Aufzeichnung, die per Formular ein Spiel ist,
    /// fällt heraus (RPE 10 würde sonst das Empfinden verschlechtern). Bewertetes Fußballtraining aus einer anderen App zählt mit.
    @Test func feelIgnoresLinkedMatchesAndCountsForeignTeamTraining() throws {
        let baseline = [8, 10, 12, 14].map { own(day($0, 10), load: nil) }
        let recent = [1, 3].map { own(day($0, 10), load: nil) }
        let hard = own(day(2, 17), type: .training, load: nil)
        let ratings = rate((baseline + recent).map(\.id), 5).merging(rate([hard.id], 10)) { $1 }
        func feel(_ matches: [MatchRecord], history: [HistoricalWorkout] = [], extra: [UUID: TrainingFeedback] = [:]) -> RecoveryFactor? {
            Readiness(sessions: merged(baseline + recent + [hard], ratings: ratings.merging(extra) { $1 }, matches: matches, history: history),
                      health: RecoveryData(), now: now, calendar: berlin).factor(.feel)
        }
        #expect(try #require(feel([])).rating == .attention)            // hartes „Training“ zählt mit
        #expect(try #require(feel([game(day(2, 18))])).score == 100)     // als Spiel erfasst → kein Training mehr

        let foreign = recording(day(4, 7), minutes: 60, source: .other) // Mannschaftstraining aus einer anderen App
        #expect(try #require(feel([game(day(2, 18))], history: [foreign], extra: rate([foreign.id], 10))).rating != .good)
    }
}
