import Foundation
import Testing
@testable import PlayerPulse

// Phase 5.5: Health ohne eigenes Workout, Löschen/Ausblenden.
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

private func series(_ daysAgo: some Sequence<Int>, _ value: Double) -> [DayValue] {
    daysAgo.map { DayValue(date: day($0), value: value) }
}

private func workout(_ daysAgo: Int, minutes: Double = 60, sport: HistoricalWorkout.Sport = .running,
                     source: HistoricalWorkout.Source = .appleWatch, id: UUID = UUID()) -> HistoricalWorkout {
    HistoricalWorkout(id: id, start: day(daysAgo, 7), duration: minutes * 60, sport: sport, activityName: sport.title, source: source)!
}

private func training(_ daysAgo: Int, hour: Int = 10, load: Double? = 100, type: SessionType = .training) -> Training {
    Training(id: UUID(), date: day(daysAgo, hour), duration: 90 * 60, distance: 0, energy: 0, averageHR: nil, maxHR: nil,
             session: SessionMetadata(type: type, load: load))
}

// MARK: - Health ohne eigenes Workout

struct DataStateTests {
    private func state(trainingsLoaded: Bool = true, hasTrainings: Bool = false, historyLoaded: Bool = true,
                       hasHistory: Bool = false, hasMatches: Bool = false) -> DataState {
        DataState.of(trainingsLoaded: trainingsLoaded, hasTrainings: hasTrainings, historyLoaded: historyLoaded,
                     hasHistory: hasHistory, hasMatches: hasMatches)
    }

    /// Neue Installation: Trainings noch nicht da, oder keine Trainings und die Historie lädt noch → Laden, nicht „leer“.
    @Test func freshInstallIsLoading() {
        #expect(state(trainingsLoaded: false, historyLoaded: false) == .loading)
        #expect(state(trainingsLoaded: false, historyLoaded: true, hasHistory: true) == .loading)
        #expect(state(historyLoaded: false) == .loading)
        #expect(state(historyLoaded: false, hasMatches: true) == .loading)
    }

    /// Jahre an Health-Daten, aber noch keine PlayerPulse-Einheit → Übersicht und Historie sichtbar.
    @Test func healthHistoryWithoutPlayerPulseIsReady() {
        #expect(state(hasHistory: true) == .ready)
    }

    /// Nur Spiele ohne Uhr (kein Workout, keine Health-Daten) reichen ebenfalls.
    @Test func manualMatchesAloneAreReady() {
        #expect(state(hasMatches: true) == .ready)
    }

    /// PlayerPulse-Einheiten sind da → sofort anzeigen, ohne auf die (langsamere) Historie zu warten.
    @Test func trainingsAreReadyWithoutWaitingForHistory() {
        #expect(state(hasTrainings: true, historyLoaded: false) == .ready)
        #expect(state(hasTrainings: true) == .ready)
    }

    /// Leer nur, wenn alles geladen ist und es weder Einheiten noch Historie noch Spiele gibt.
    @Test func emptyOnlyWhenNothingExists() {
        #expect(state() == .empty)
        for (trainings, history, matches) in [(true, false, false), (false, true, false), (false, false, true)] {
            #expect(state(hasTrainings: trainings, hasHistory: history, hasMatches: matches) != .empty)
        }
    }
}

struct HealthHistoryIsEmptyTests {
    @Test func emptyHistoryIsEmpty() {
        #expect(HealthHistory().isEmpty)
    }

    /// Jede einzelne Reihe (oder ein Workout) macht die Historie nicht-leer – z. B. nur Schlaf, ohne jedes Workout.
    @Test func anySeriesOrWorkoutMakesItNonEmpty() {
        let value = [DayValue(date: day(1), value: 7)]
        let histories = [
            HealthHistory(workouts: [workout(3)]),
            HealthHistory(sleepHours: value),
            HealthHistory(restingHR: value),
            HealthHistory(hrv: value),
            HealthHistory(vo2max: value),
            HealthHistory(exerciseMinutes: value),
        ]
        for (index, history) in histories.enumerated() {
            #expect(!history.isEmpty, "Reihe \(index)")
        }
    }
}

/// Wer (noch) nicht mit PlayerPulse aufzeichnet, bekommt trotzdem Bereitschaft, Belastung und Basislinie aus Health.
struct HealthWithoutPlayerPulseTests {
    /// Nur Laufen aus Apple Fitness, jeden Tag 45 min, 5 Wochen.
    private let runs = (0...34).map { workout($0, minutes: 45) }

    /// Nur Schlaf + Ruhepuls: Bereitschaft ohne Belastung (Faktor fehlt, nie 0) – genug Abdeckung für einen Score.
    @Test func readinessFromSleepAndRestingHROnly() throws {
        let health = RecoveryData(sleepHours: series(0...28, 8), restingHR: series(0...28, 50))
        let r = Readiness(trainings: [], ratings: [:], health: health, now: now, calendar: berlin)
        #expect(r.factors.map(\.kind) == [.sleep, .restingHR])
        #expect(r.missing.contains(.load))
        #expect(try #require(r.score) == 100)
    }

    /// Nur Schlaf: ein Faktor allein reicht nie für einen Score – aber er wird angezeigt.
    @Test func sleepAloneIsShownWithoutScore() {
        let r = Readiness(trainings: [], ratings: [:], health: RecoveryData(sleepHours: series(0...28, 8)), now: now, calendar: berlin)
        #expect(r.factors.map(\.kind) == [.sleep])
        #expect(r.score == nil)
    }

    /// Nur Läufe: Belastung = Trainingsminuten, ohne Session-RPE- oder HF-Voraussetzung.
    @Test func footballLoadFromRunsOnly() throws {
        let load = FootballLoad(trainings: [], ratings: [:], matches: [], history: runs, now: now, calendar: berlin)
        #expect(load.sessions == 0 && load.rated == 0 && load.ratedShare == 0)
        #expect(load.sessionRPE.historyDays == 0 && load.heartRate.historyDays == 0)
        #expect(load.measured == 0 && load.measuredShare == 0)
        // Läufe sind keine Fußballeinheiten; HF bleibt formal Kandidatin (0 Einheiten), hat aber keine Daten → Minuten.
        #expect(load.candidates.map(\.metric) == [.heartRate, .minutes])
        #expect(load.shown?.metric == .minutes)
        let primary = try #require(load.primary)
        #expect(primary.metric == .minutes)
        #expect(primary.acute == 7 * 45)
        #expect(primary.status == .normal)
        #expect(load.shown?.metric == .minutes)
        #expect(load.supplementary.isEmpty)
    }

    /// Readiness mit denselben Läufen: Belastungsfaktor aus Minuten, klar als „alle Workouts aus Apple Health“ benannt.
    @Test func readinessLoadFromRunsOnly() throws {
        let r = Readiness(trainings: [], ratings: [:], health: RecoveryData(sleepHours: series(0...28, 8)), history: runs,
                          now: now, calendar: berlin)
        let load = try #require(r.factors.first { $0.kind == .load })
        #expect(load.detail.contains("(Trainingsminuten)"))
        #expect(load.detail.contains("alle Workouts aus Apple Health"))
        #expect(r.score != nil)
    }

    /// Weniger als 2 Wochen Läufe: kein Status, aber angezeigt wird die Messgröße mit Daten (nicht „keine Belastung“).
    @Test func shortRunHistoryIsShownWithoutStatus() throws {
        let load = FootballLoad(trainings: [], ratings: [:], matches: [], history: Array(runs.prefix(5)), now: now, calendar: berlin)
        #expect(load.primary == nil)
        let shown = try #require(load.shown)
        #expect(shown.metric == .minutes)
        #expect(shown.status == nil)
        #expect(shown.acute == 5 * 45)
    }

    /// Gar nichts: keine Hauptbelastung, nichts anzuzeigen, kein „0“.
    @Test func noDataMeansNoLoad() {
        let load = FootballLoad(trainings: [], ratings: [:], matches: [], history: [], now: now, calendar: berlin)
        #expect(load.minutes == nil)
        #expect(load.primary == nil && load.shown == nil)
        #expect(load.supplementary.isEmpty)
        #expect(load.ratedShare == 0)
    }

    /// Basislinie aus Läufen bzw. nur aus Schlaf – ohne jede PlayerPulse-Einheit.
    @Test func baselineFromRunsOrSleepOnly() throws {
        let fromRuns = AthleteBaseline(history: HealthHistory(workouts: runs), window: .days90, now: now, calendar: berlin)
        #expect(fromRuns.sessions == 35)
        #expect(fromRuns.sessionsBySport == [.running: 35])
        #expect(try #require(fromRuns.minutesPerWeek) == 7 * 45)

        let fromSleep = AthleteBaseline(history: HealthHistory(sleepHours: series(0...20, 7.5)), window: .days30, now: now, calendar: berlin)
        #expect(fromSleep.sessions == 0 && fromSleep.minutesPerWeek == nil)
        #expect(try #require(fromSleep.sleep).mean == 7.5)
    }
}

// MARK: - Löschen / Ausblenden

/// Seit 5.6 an `ActivitySession.Source` (E29).
struct WorkoutSourceTests {
    /// Aus Apple Health löschen nur, was PlayerPulse selbst erstellt hat – alles andere nur ausblenden.
    /// Spiele ohne Uhr (manuell) löscht die Spiele-Liste im eigenen Speicher, nie über Health.
    @Test func onlyPlayerPulseWorkoutsCanBeDeleted() {
        #expect(ActivitySession.Source.playerPulse.canDelete)
        #expect(!ActivitySession.Source.appleWatch.canDelete)
        #expect(!ActivitySession.Source.otherApp.canDelete)
        #expect(!ActivitySession.Source.manual.canDelete)
        #expect(ActivitySession.Source.allCases.filter(\.canDelete) == [.playerPulse])
    }

    @Test func sourcesAreLabelled() {
        #expect(ActivitySession.Source.allCases.map(\.title) == ["PlayerPulse", "Apple Watch", "andere App", "manuell"])
    }
}

struct PlayerPulseOwnershipTests {
    private typealias Key = PlayerPulseMetadata

    /// Wie aus HealthKit gelesen: Werte als NSString/NSNumber.
    private func healthKit(_ metadata: [String: Any]) throws -> [String: Any] {
        let data = try PropertyListSerialization.data(fromPropertyList: metadata, format: .binary, options: 0)
        return try #require(try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
    }

    /// Seit Phase 3.5 mit Art, davor (Phase 1–3) nur mit Belastung – jeder der beiden Schlüssel genügt, auch Belastung 0.
    @Test func eitherKeyMarksPlayerPulse() throws {
        #expect(Key.isPlayerPulse(try healthKit([Key.sessionType: "match", Key.load: 287.5])))
        #expect(Key.isPlayerPulse(try healthKit([Key.sessionType: "training"])))
        #expect(Key.isPlayerPulse(try healthKit([Key.load: 312.0, "PlayerPulseTitle": "Dienstagstraining"])))
        #expect(Key.isPlayerPulse(try healthKit([Key.load: 0])))
        #expect(Key.isPlayerPulse(SessionMetadata(type: .individual).healthKitMetadata))
    }

    /// Ohne Metadaten, leer oder nur fremde Schlüssel (Apple, andere Apps, nie geschriebene PlayerPulse-Felder) → fremd.
    @Test func withoutOwnKeysItIsForeign() throws {
        #expect(!Key.isPlayerPulse(nil))
        #expect(!Key.isPlayerPulse([:]))
        #expect(!Key.isPlayerPulse(try healthKit([
            "HKIndoorWorkout": false, "HKExternalUUID": "abc-123", "HKTimeZone": "Europe/Berlin",
            "PlayerPulseTitle": "Dienstagstraining", "PlayerPulseOpponent": "FC Musterstadt",
            "playerpulseload": 100, "PlayerPulseLoad ": 100,
        ])))
    }
}

/// Ausblenden seit 5.6 im merge (`hidden`), statt `HealthHistory.excluding`.
struct HiddenSessionTests {
    private let full = [workout(3), workout(2, sport: .football), workout(1)]

    /// Nur die ausgeblendete Einheit fällt weg; Reihenfolge der übrigen bleibt.
    @Test func excludesOnlyHiddenWorkouts() {
        #expect(merged(history: full, hidden: [full[1].id]).map(\.id) == [full[0].id, full[2].id])
    }

    /// Leere Menge oder unbekannte IDs ändern nichts.
    @Test func emptyOrUnknownIdsChangeNothing() {
        #expect(merged(history: full, hidden: []).map(\.id) == full.map(\.id))
        #expect(merged(history: full, hidden: [UUID()]).map(\.id) == full.map(\.id))
    }

    /// Ausgeblendet zählt nirgends: weder in der Minuten-Belastung noch in der Basislinie oder „Diese Woche“.
    @Test func hiddenWorkoutLeavesLoadAndBaseline() {
        let steady = (0...34).map { workout($0, minutes: 45) }
        let extra = workout(1, minutes: 300, sport: .other, source: .other) // z. B. fälschlich erfasste Radtour
        let all = merged(history: steady + [extra])
        let visible = merged(history: steady + [extra], hidden: [extra.id])

        let load = { (s: [ActivitySession]) in FootballLoad(sessions: s, now: now, calendar: berlin) }
        #expect(load(all).minutes?.acute == Double(7 * 45 + 300))
        #expect(load(visible).minutes?.acute == Double(7 * 45))
        #expect(load(visible).primary?.status == .normal)

        let baseline = { (s: [ActivitySession]) in AthleteBaseline(sessions: s, health: HealthHistory(), window: .days30, now: now, calendar: berlin) }
        #expect(baseline(all).sessions == 31)
        #expect(baseline(visible).sessions == 30)
        #expect(WeekSummary(sessions: all, now: now, calendar: berlin).sessions == WeekSummary(sessions: visible, now: now, calendar: berlin).sessions + 1)
    }

    /// Eine ausgeblendete eigene Einheit fällt ebenso weg – auch aus HF- und Session-RPE-Belastung.
    @Test func hiddenPlayerPulseSessionLeavesEveryMetric() {
        let own = training(1)
        let ratings = [own.id: TrainingFeedback.rating(own.id, 8, date: own.date)]
        let visible = FootballLoad(sessions: merged([own], ratings: ratings), now: now, calendar: berlin)
        #expect(visible.sessionRPE.acute == 720 && visible.heartRate.acute == 100 && visible.minutes?.acute == 90)
        let hidden = FootballLoad(sessions: merged([own], ratings: ratings, hidden: [own.id]), now: now, calendar: berlin)
        #expect(hidden.sessions == 0 && hidden.sessionRPE.historyDays == 0 && hidden.heartRate.historyDays == 0 && hidden.minutes == nil)
    }
}

/// Historie-Liste (seit 5.6 aus `ActivitySession.merge`, `matches: []` wie in HistoryView): PlayerPulse-Einheiten live aus den
/// Trainings, alle anderen Health-Workouts aus der Historie – jede einmal. Die Liste zeigt neueste zuerst (umgekehrt).
struct HistoryEntryListTests {
    private func list(_ trainings: [Training], _ history: [HistoricalWorkout], hidden: Set<UUID> = [], showHidden: Bool = false) -> [ActivitySession] {
        // Wie HistoryView: Ausgeblendete nur mit „Ausgeblendete zeigen“ – sonst fallen sie im merge weg.
        Array(merged(trainings, history: history, hidden: showHidden ? [] : hidden).reversed())
    }

    /// Dieselbe PlayerPulse-Einheit steht in Trainings UND Historie → ein Eintrag (aus den Trainings); fremde aus der Historie.
    @Test func eachWorkoutOnceNewestFirst() {
        let own = training(1)
        let ownInHistory = HistoricalWorkout(id: own.id, start: own.date, duration: own.duration, sport: .football,
                                             activityName: "Fußball", source: .playerPulse)!
        let run = workout(3), other = workout(0, sport: .other, source: .other)
        let entries = list([own], [run, ownInHistory, other])
        #expect(entries.map(\.id) == [other.id, own.id, run.id])
        #expect(entries.map(\.source) == [.otherApp, .playerPulse, .appleWatch])
        #expect(entries[1].workoutID == own.id && entries[1].title == own.type.title) // aus dem Training, nicht aus der Historie
    }

    /// PlayerPulse-Workout nur in der Historie (Trainings noch nicht geladen) → nicht doppelt als fremdes Workout.
    @Test func playerPulseHistoryEntriesComeOnlyFromTrainings() {
        let pulse = workout(2, sport: .football, source: .playerPulse)
        #expect(list([], [pulse]).isEmpty)
    }

    /// Löschen nur für PlayerPulse-Einheiten; alles andere ist nur ausblendbar.
    @Test func onlyOwnEntriesAreDeletable() {
        let entries = list([training(1)], [workout(2), workout(3, source: .other)])
        #expect(entries.map(\.source.canDelete) == [true, false, false])
    }

    /// Ausgeblendete fehlen – mit „Ausgeblendete zeigen“ erscheinen sie markiert, damit man sie wieder einblenden kann.
    @Test func hiddenOnlyWhenRequested() {
        let own = training(1), run = workout(2), ride = workout(3, sport: .other, source: .other)
        let hidden: Set<UUID> = [own.id, ride.id]
        #expect(list([own], [run, ride], hidden: hidden).map(\.id) == [run.id])
        let all = list([own], [run, ride], hidden: hidden, showHidden: true)
        #expect(all.map(\.id) == [own.id, run.id, ride.id])
        #expect(all.map { hidden.contains($0.id) } == [true, false, true])
    }
}

/// Jeder Test bekommt ein eigenes, noch nicht angelegtes Verzeichnis – wie Application Support beim ersten Start.
@MainActor
final class HiddenWorkoutsTests {
    private let directory = FileManager.default.temporaryDirectory.appending(path: "HiddenWorkoutsTests-\(UUID().uuidString)")
    private var fileURL: URL { directory.appending(path: "hidden.json") }

    deinit {
        try? FileManager.default.removeItem(at: directory)
    }

    private func relaunch() -> Set<UUID> {
        HiddenWorkouts(fileURL: fileURL).hidden
    }

    private func setPermissions(_ permissions: Int) throws {
        try FileManager.default.setAttributes([.posixPermissions: permissions], ofItemAtPath: fileURL.path)
    }

    @Test func missingFileMeansNothingHidden() {
        #expect(HiddenWorkouts(fileURL: fileURL).hidden.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: fileURL.path))
    }

    /// Ausblenden bleibt über einen Neustart erhalten; doppelt ausblenden ist harmlos.
    @Test func hiddenSurvivesRelaunch() {
        let store = HiddenWorkouts(fileURL: fileURL)
        let a = UUID(), b = UUID()
        store.hide(a)
        store.hide(b)
        store.hide(a)
        #expect(store.hidden == [a, b])
        #expect(relaunch() == [a, b])
    }

    /// Wieder einblenden: nur diese ID, dauerhaft; unbekannte ID ändert nichts.
    @Test func showRestoresOnlyThatWorkout() {
        let store = HiddenWorkouts(fileURL: fileURL)
        let a = UUID(), b = UUID()
        store.hide(a)
        store.hide(b)
        store.show(a)
        store.show(UUID())
        #expect(store.hidden == [b])
        #expect(relaunch() == [b])
        store.show(b)
        #expect(relaunch().isEmpty)
    }

    /// Kaputte Datei → nichts ausgeblendet, Datei beiseitegelegt (nicht überschrieben); danach entsteht eine neue gültige Datei.
    @Test func corruptFileIsMovedAside() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let bytes = Data("[\"kein-uuid\"".utf8)
        try bytes.write(to: fileURL)
        let store = HiddenWorkouts(fileURL: fileURL)
        #expect(store.hidden.isEmpty)
        let id = UUID()
        store.hide(id)
        #expect(relaunch() == [id])
        let backups = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent.hasPrefix("hidden.corrupt-") }
        #expect(try backups.map { try Data(contentsOf: $0) } == [bytes])
    }

    /// Unlesbar → nie überschreiben; wieder lesbar → zusammenführen, nichts verlieren.
    @Test func unreadableFileIsNeverOverwritten() throws {
        let stored = UUID()
        HiddenWorkouts(fileURL: fileURL).hide(stored)
        let bytes = try Data(contentsOf: fileURL)

        try setPermissions(0o000)
        defer { try? setPermissions(0o644) }
        let store = HiddenWorkouts(fileURL: fileURL)
        #expect(store.hidden.isEmpty)
        let whileLocked = UUID()
        store.hide(whileLocked)
        #expect(store.hidden == [whileLocked]) // die Liste blendet sofort aus
        try setPermissions(0o644)
        #expect(try Data(contentsOf: fileURL) == bytes)

        let afterUnlock = UUID()
        store.hide(afterUnlock)
        #expect(store.hidden == [stored, whileLocked, afterUnlock])
        #expect(relaunch() == [stored, whileLocked, afterUnlock])
    }

    /// Beim Öffnen der App (flush): Während der Sperre Ausgeblendetes landet zusammengeführt auf der Platte.
    @Test func flushWritesChangesMadeWhileLocked() throws {
        let stored = UUID()
        HiddenWorkouts(fileURL: fileURL).hide(stored)

        try setPermissions(0o000)
        defer { try? setPermissions(0o644) }
        let store = HiddenWorkouts(fileURL: fileURL)
        let whileLocked = UUID()
        store.hide(whileLocked)
        store.flush() // noch gesperrt: nichts schreiben
        try setPermissions(0o644)
        #expect(relaunch() == [stored])

        store.flush()
        #expect(store.hidden == [stored, whileLocked])
        #expect(relaunch() == [stored, whileLocked])
    }
}
