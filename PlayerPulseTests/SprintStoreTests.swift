import Foundation
import Testing
@testable import PlayerPulse

// Phase 7 (E33): `speeds.json` ist nur ein versionierter Cache der Höchstgeschwindigkeit je Workout – die Route bleibt in Health.
// Der Leser ist injiziert (kein HealthKit im Test). Dateilogik wie die anderen Stores (JSONFile): fehlt → leer, unlesbar → nie
// überschreiben, kaputt → beiseitelegen.

/// Routen je Workout; zählt jeden Lesezugriff. Wirft für `failing`.
@MainActor
private final class RouteStub {
    var routes: [UUID: [SpeedSample]] = [:]
    var failing: Set<UUID> = []
    private(set) var calls: [UUID] = []
    /// Wird vor der Antwort mit der Nummer des Zugriffs aufgerufen (1, 2, …).
    var onRead: ((Int) -> Void)?

    func read(_ id: UUID) throws -> [SpeedSample] {
        calls.append(id)
        onRead?(calls.count)
        if failing.contains(id) { throw CocoaError(.fileReadNoPermission) }
        return routes[id] ?? []
    }
}

private func byID(_ entries: [SprintStore.Entry]) -> [SprintStore.Entry] {
    entries.sorted { $0.workoutID.uuidString < $1.workoutID.uuidString }
}

private let now = Date(timeIntervalSinceReferenceDate: 815_000_000)
private let day: TimeInterval = 24 * 3600

/// Anhaltende Höchstgeschwindigkeit `top` (m/s) über 2 s, sonst Traben – 1 Hz ab `start`.
private func route(top: Double, start: Date) -> [SpeedSample] {
    [3, 6, top, top, top, 6, 3].enumerated().map {
        SpeedSample(date: start.addingTimeInterval(600 + Double($0.offset)), speed: $0.element, speedAccuracy: 0.3, horizontalAccuracy: 5)
    }
}

private func football(daysAgo: Double, kind: ActivitySession.Kind = .teamTraining, workout: Bool = true,
                      timeline: [MatchTimeline.Event]? = nil, id: UUID = UUID()) -> ActivitySession {
    let start = now.addingTimeInterval(-daysAgo * day)
    return ActivitySession(id: id, source: .playerPulse, kind: kind, start: start, duration: 5400, title: "Training", isIndoor: false,
                           distance: nil, energy: nil, heartRate: nil, hasRoute: nil, rating: nil, football: nil,
                           workoutID: workout ? id : nil, matchID: nil,
                           timeline: timeline.map { MatchTimeline(activitySessionID: id, events: $0) })
}

@MainActor
final class SprintStoreTests {
    private let directory = FileManager.default.temporaryDirectory.appending(path: "SprintStoreTests-\(UUID().uuidString)")
    private var fileURL: URL { directory.appending(path: "speeds.json") }
    private let stub = RouteStub()

    deinit {
        try? FileManager.default.removeItem(at: directory)
    }

    private func makeStore() -> SprintStore {
        SprintStore(fileURL: fileURL, read: { [stub] id in try stub.read(id) })
    }

    private func stored() -> [SprintStore.Entry]? {
        guard case .loaded(let entries) = JSONFile(url: fileURL).read([SprintStore.Entry].self) else { return nil }
        return entries
    }

    private func write(_ entries: [SprintStore.Entry]) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try JSONEncoder().encode(entries).write(to: fileURL)
    }

    private func setPermissions(_ permissions: Int) throws {
        try FileManager.default.setAttributes([.posixPermissions: permissions], ofItemAtPath: fileURL.path)
    }

    /// Einheit mit GPS-Route, Höchstgeschwindigkeit `top`.
    private func withRoute(_ top: Double, daysAgo: Double, kind: ActivitySession.Kind = .teamTraining) -> ActivitySession {
        let session = football(daysAgo: daysAgo, kind: kind)
        stub.routes[session.workoutID!] = route(top: top, start: session.start)
        return session
    }

    // MARK: Cache

    /// Höchstgeschwindigkeit wird gerechnet, gespeichert (mit Version) und danach nicht erneut gelesen – auch nach Neustart.
    @Test func cachesMaxSpeedOnce() async throws {
        let session = withRoute(8.5, daysAgo: 2)
        let store = makeStore()
        await store.update(sessions: [session], now: now)
        let entry = try #require(store.entries[session.workoutID!])
        #expect(entry.maxSpeed == 8.5)
        #expect(entry.version == SpeedCleaning.version)
        #expect(entry.date == session.start)
        #expect(stored() == [entry])

        await store.update(sessions: [session], now: now)
        let relaunched = makeStore()
        #expect(relaunched.entries == store.entries)
        await relaunched.update(sessions: [session], now: now)
        #expect(stub.calls.filter { $0 == session.workoutID }.count == 2) // 1× Cache + 1× `latest` nach dem Neustart
    }

    /// Alte Einheit ohne Route: „keine GPS-Daten“ (nil) wird gemerkt – nie geschätzt, nicht erneut gelesen.
    @Test func oldWorkoutWithoutRouteIsCachedAsNoGPS() async throws {
        let session = football(daysAgo: 1.01)
        let store = makeStore()
        await store.update(sessions: [session], now: now)
        let entry = try #require(store.entries[session.workoutID!])
        #expect(entry.maxSpeed == nil)
        #expect(store.best(sessions: [session]) == nil)
        #expect(store.latest == nil)
        await store.update(sessions: [session], now: now)
        #expect(stub.calls.count == 1)
        #expect(stored()?.map(\.maxSpeed) == [nil])
    }

    /// Junge Einheit ohne Route (< 24 h): nicht dauerhaft merken – die Route kann nachkommen.
    @Test func youngWorkoutWithoutRouteIsRetried() async throws {
        let session = football(daysAgo: 0.5)
        let store = makeStore()
        await store.update(sessions: [session], now: now)
        #expect(store.entries.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: fileURL.path))

        stub.routes[session.workoutID!] = route(top: 8, start: session.start) // Route kommt nach
        await store.update(sessions: [session], now: now)
        #expect(store.entries[session.workoutID!]?.maxSpeed == 8)
        #expect(store.latest?.session == session)
    }

    /// Genau 24 h nach dem Start gilt „keine GPS-Daten“ als endgültig.
    @Test func noRouteGracePeriodBoundary() async {
        let atLimit = football(daysAgo: 1)
        let store = makeStore()
        await store.update(sessions: [atLimit], now: now)
        #expect(store.entries[atLimit.workoutID!] != nil)
        #expect(store.entries[atLimit.workoutID!]?.maxSpeed == nil)
    }

    /// Lesefehler (z. B. iPhone gesperrt): nichts merken, beim nächsten Lauf erneut – nie „keine GPS-Daten“ daraus machen.
    @Test func readErrorIsNotCached() async {
        let session = withRoute(8.5, daysAgo: 3)
        stub.failing = [session.workoutID!]
        let store = makeStore()
        await store.update(sessions: [session], now: now)
        #expect(store.entries.isEmpty)
        #expect(store.latest == nil)
        #expect(!FileManager.default.fileExists(atPath: fileURL.path))

        stub.failing = []
        await store.update(sessions: [session], now: now)
        #expect(store.entries[session.workoutID!]?.maxSpeed == 8.5)
    }

    /// Andere Algorithmus-Version (älter oder neuer) → neu rechnen und überschreiben.
    @Test func otherVersionIsRecomputed() async throws {
        let old = withRoute(8.5, daysAgo: 3), newer = withRoute(8, daysAgo: 2)
        try write([.init(workoutID: old.workoutID!, version: SpeedCleaning.version - 1, maxSpeed: 10.9, date: old.start),
                   .init(workoutID: newer.workoutID!, version: SpeedCleaning.version + 1, maxSpeed: nil, date: newer.start)])
        let store = makeStore()
        await store.update(sessions: [old, newer], now: now)
        #expect(Set(stub.calls) == [old.workoutID!, newer.workoutID!])
        #expect(store.entries[old.workoutID!] == .init(workoutID: old.workoutID!, version: SpeedCleaning.version, maxSpeed: 8.5, date: old.start,
                                                        medianAccuracy: 5, sprintBase: 8.5)) // GPS-Genauigkeit (E39), Sprintbasis (E62)
        #expect(store.entries[newer.workoutID!]?.maxSpeed == 8)
        #expect(store.entries[newer.workoutID!]?.version == SpeedCleaning.version)
        #expect(byID(stored() ?? []) == byID(Array(store.entries.values)))
    }

    /// Alle fehlenden werden gerechnet, neueste zuerst; nach jedem 10er-Block wird gespeichert.
    @Test func processesAllMissingNewestFirstInBatches() async throws {
        let sessions = (0..<25).map { withRoute(7 + Double($0) / 10, daysAgo: 30 - Double($0)) } // ältester zuerst (wie merge)
        var storedBeforeRead: [Int: Int] = [:]
        stub.onRead = { [unowned self] call in storedBeforeRead[call] = stored()?.count ?? 0 }
        let store = makeStore()
        await store.update(sessions: sessions, now: now)
        #expect(Array(stub.calls.prefix(25)) == sessions.reversed().map(\.workoutID!))
        #expect(store.entries.count == 25)
        #expect(storedBeforeRead[10] == 0)
        #expect(storedBeforeRead[11] == 10)
        #expect(storedBeforeRead[21] == 20)
        #expect(stored()?.count == 25)
    }

    /// Abbruch (Einheiten ändern sich, `.task(id:)` startet neu): nach dem laufenden Lesen Schluss, Gerechnetes bleibt.
    @Test func cancelledUpdateKeepsWhatIsDone() async throws {
        let sessions = (0..<5).map { withRoute(8, daysAgo: 10 - Double($0)) }
        let store = makeStore()
        stub.onRead = { call in if call == 3 { withUnsafeCurrentTask { $0?.cancel() } } }
        await Task { await store.update(sessions: sessions, now: now) }.value
        #expect(stub.calls.count == 3)
        #expect(store.entries.count == 3)
        #expect(stored()?.count == 3)
        #expect(store.latest == nil)

        stub.onRead = nil
        await store.update(sessions: sessions, now: now)
        #expect(Set(stub.calls.dropFirst(3).prefix(2)) == Set(sessions.prefix(2).map(\.workoutID!)))
        #expect(store.entries.count == 5)
    }

    /// Nur Fußball-Einheiten mit Workout werden gelesen – Lauf/Sonstiges und Spiele ohne Uhr nie.
    @Test func readsOnlyFootballWorkouts() async {
        let run = withRoute(9, daysAgo: 2, kind: .run)
        let other = withRoute(9, daysAgo: 2, kind: .other)
        let manual = football(daysAgo: 2, kind: .match, workout: false)
        let store = makeStore()
        await store.update(sessions: [run, other, manual], now: now)
        #expect(stub.calls.isEmpty)
        #expect(store.entries.isEmpty)
        #expect(store.latest == nil)
        #expect(store.best(sessions: [run, other, manual]) == nil)
    }

    // MARK: Bestleistung

    /// Bestwert nur über die übergebenen (sichtbaren) Fußball-Einheiten; Anzahl und „vorläufig“ unter 3 Einheiten.
    @Test func bestOverVisibleFootballSessions() async throws {
        let a = withRoute(8, daysAgo: 5), b = withRoute(9, daysAgo: 4), c = withRoute(8.5, daysAgo: 3, kind: .match)
        let noGPS = football(daysAgo: 2)
        let store = makeStore()
        await store.update(sessions: [a, b, c, noGPS], now: now)

        let best = try #require(store.best(sessions: [a, b, c, noGPS]))
        #expect(best == SprintStore.Best(speed: 9, sprintBase: 9, sessionID: b.id, date: b.start, sessions: 3))
        #expect(!best.isProvisional)

        // b ausgeblendet → fehlt in `sessions` → zählt nicht.
        let withoutB = try #require(store.best(sessions: [a, c, noGPS]))
        #expect(withoutB == SprintStore.Best(speed: 8.5, sprintBase: 8.5, sessionID: c.id, date: c.start, sessions: 2))
        #expect(withoutB.isProvisional)

        // Gleiche Aufzeichnung, aber keine Fußball-Einheit mehr → zählt nicht.
        var bAsRun = b
        bAsRun.kind = .run
        #expect(store.best(sessions: [a, bAsRun])?.speed == 8)
        #expect(store.best(sessions: []) == nil)
    }

    // MARK: Letzte Einheit

    /// `latest` = neueste Fußball-Einheit MIT GPS-Geschwindigkeit, gegen die Bestleistung (29,8 von 31,5 km/h → 95 %).
    @Test func latestIsNewestSessionWithGPS() async throws {
        let best = withRoute(31.5 / 3.6, daysAgo: 20)
        let last = withRoute(29.8 / 3.6, daysAgo: 3, kind: .match)
        let newestWithoutGPS = football(daysAgo: 2)
        let store = makeStore()
        await store.update(sessions: [best, last, newestWithoutGPS], now: now)
        let report = try #require(store.latest)
        #expect(report.session == last)
        #expect(report.best == 31.5 / 3.6)
        #expect(Int(((report.shareOfBest ?? 0) * 100).rounded()) == 95)
        #expect(report.main.threshold == 7)
        #expect(!report.isSeparated)
    }

    /// Unverändert → nicht neu gelesen; späte Timeline → neu gerechnet (jetzt getrennt); Lesefehler → alter Bericht bleibt.
    @Test func latestIsRecomputedOnlyWhenSessionOrBestChanges() async throws {
        let id = UUID()
        let plain = football(daysAgo: 3, kind: .match, id: id)
        stub.routes[id] = route(top: 8, start: plain.start)
        let store = makeStore()
        await store.update(sessions: [plain], now: now)
        #expect(store.latest?.isSeparated == false)
        await store.update(sessions: [plain], now: now)
        #expect(stub.calls.count == 1)

        let kickoff = MatchTimeline.Event(date: plain.start.addingTimeInterval(300), kind: .matchStart, source: .watch)
        let withTimeline = football(daysAgo: 3, kind: .match, timeline: [kickoff], id: id)
        stub.failing = [id]
        await store.update(sessions: [withTimeline], now: now)
        #expect(store.latest?.session == plain) // Lesefehler: bisheriger Bericht bleibt

        stub.failing = []
        await store.update(sessions: [withTimeline], now: now)
        #expect(store.latest?.session == withTimeline)
        #expect(store.latest?.isSeparated == true)
        #expect(store.entries[id]?.maxSpeed == 8) // Cache unverändert
    }

    /// Abbruch während des Lesens für `latest` → kein halber Bericht; der neu gestartete Lauf rechnet ihn.
    @Test func cancelledDuringLatestReadSetsNothing() async {
        let session = withRoute(8, daysAgo: 2)
        await makeStore().update(sessions: [session], now: now) // Cache gefüllt
        let store = makeStore()
        stub.onRead = { _ in withUnsafeCurrentTask { $0?.cancel() } }
        await Task { await store.update(sessions: [session], now: now) }.value
        #expect(stub.calls.count == 2)
        #expect(store.latest == nil)
        stub.onRead = nil
        await store.update(sessions: [session], now: now)
        #expect(store.latest?.session == session)
    }

    /// Keine Einheit mit GPS → kein Bericht, keine Bestleistung (Karte zeigt den ehrlichen Hinweis).
    @Test func noGPSAnywhere() async {
        let sessions = [football(daysAgo: 5), football(daysAgo: 4)]
        let store = makeStore()
        await store.update(sessions: sessions, now: now)
        #expect(store.latest == nil)
        #expect(store.best(sessions: sessions) == nil)
    }

    // MARK: Datei-Robustheit

    /// Keine Fußball-Einheit → es entsteht keine Datei.
    @Test func missingFileStaysMissingWithoutWork() async {
        let store = makeStore()
        await store.update(sessions: [], now: now)
        store.flush()
        #expect(store.entries.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: fileURL.path))
    }

    /// Einträge anderer (z. B. ausgeblendeter) Einheiten bleiben beim Speichern erhalten.
    @Test func keepsEntriesOfOtherSessions() async throws {
        let hiddenID = UUID()
        let hidden = SprintStore.Entry(workoutID: hiddenID, version: SpeedCleaning.version, maxSpeed: 10, date: now.addingTimeInterval(-9 * day))
        try write([hidden])
        let session = withRoute(8, daysAgo: 2)
        let store = makeStore()
        await store.update(sessions: [session], now: now)
        #expect(store.best(sessions: [session])?.speed == 8)
        #expect(byID(stored() ?? []) == byID([hidden, store.entries[session.workoutID!]!]))
    }

    /// Kaputte Datei → beiseitelegen (Bytes erhalten), neu rechnen, neue gültige Datei.
    @Test func corruptFileIsMovedAside() async throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let bytes = Data(#"[{"workoutID":"#.utf8)
        try bytes.write(to: fileURL)
        let session = withRoute(8, daysAgo: 2)
        let store = makeStore()
        #expect(store.entries.isEmpty)
        await store.update(sessions: [session], now: now)
        #expect(stored()?.map(\.maxSpeed) == [8])
        let backups = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent.hasPrefix("speeds.corrupt-") }
        #expect(try backups.map { try Data(contentsOf: $0) } == [bytes])
    }

    /// Unlesbar → nie überschreiben; wieder lesbar → Datei und Gerechnetes zusammen.
    @Test func unreadableFileIsNeverOverwritten() async throws {
        let first = withRoute(8, daysAgo: 5)
        await makeStore().update(sessions: [first], now: now)
        let bytes = try Data(contentsOf: fileURL)

        try setPermissions(0o000)
        defer { try? setPermissions(0o644) }
        let store = makeStore()
        #expect(store.entries.isEmpty)
        let second = withRoute(9, daysAgo: 2)
        await store.update(sessions: [second], now: now)
        #expect(store.entries[second.workoutID!]?.maxSpeed == 9)
        store.flush() // noch gesperrt: nichts schreiben
        try setPermissions(0o644)
        #expect(try Data(contentsOf: fileURL) == bytes)

        store.flush()
        #expect(Set((stored() ?? []).map(\.workoutID)) == [first.workoutID!, second.workoutID!])
    }

    /// Während der Sperre neu Gerechnetes (aktuelle Version) gewinnt beim Nachladen gegen den veralteten Eintrag der Datei.
    @Test func recomputedEntryWinsOverStaleFile() async throws {
        let session = withRoute(8.5, daysAgo: 3)
        try write([.init(workoutID: session.workoutID!, version: SpeedCleaning.version - 1, maxSpeed: 10.9, date: session.start)])
        try setPermissions(0o000)
        defer { try? setPermissions(0o644) }
        let store = makeStore()
        await store.update(sessions: [session], now: now)
        try setPermissions(0o644)

        store.flush()
        #expect(store.entries[session.workoutID!]?.maxSpeed == 8.5)
        #expect(stored()?.map(\.maxSpeed) == [8.5])
        #expect(stored()?.map(\.version) == [SpeedCleaning.version])
    }

    /// Andere Speicher im selben Verzeichnis bleiben unberührt – auch beim Beiseitelegen einer kaputten Datei.
    @Test func otherStoresAreUntouched() async throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let others = ["feedback.json", "matches.json", "hidden.json", "wellness.json", "timelines.json", "profile.json"]
        let contents = Dictionary(uniqueKeysWithValues: others.map { ($0, Data("[\"\($0)\"]".utf8)) })
        for (name, data) in contents { try data.write(to: directory.appending(path: name)) }
        try Data("kaputt".utf8).write(to: fileURL)

        let store = makeStore()
        await store.update(sessions: [withRoute(8, daysAgo: 2)], now: now)
        store.flush()
        _ = makeStore()

        for (name, data) in contents { #expect(try Data(contentsOf: directory.appending(path: name)) == data) }
        let names = Set(try FileManager.default.contentsOfDirectory(atPath: directory.path))
        #expect(names.count == others.count + 2) // + speeds.json + genau ein speeds.corrupt-…
        #expect(names.contains("speeds.json"))
    }
}
