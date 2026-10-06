import Foundation
import Testing
@testable import PlayerPulse

// Phase 12.10 (E62): Robuste Sprint-Erkennung. Ein Wert zählt erst, wenn GPS danach ein Abbremsen misst – Höchstwert und
// Sprint. Die Schwelle kommt aus der Sprintbasis (höchstes über zwei Punkte gehaltenes Tempo), nicht aus einem Einzelpunkt.
// Regressionstests mit den echten Einheiten vom 01.10. und 06.10. (`RealSpeedData`).

private let t0 = Date(timeIntervalSinceReferenceDate: 815_000_000)
private let kmh = 1 / 3.6

private func sample(_ seconds: TimeInterval, _ speed: Double) -> SpeedSample {
    SpeedSample(date: t0.addingTimeInterval(seconds), speed: speed, speedAccuracy: nil, horizontalAccuracy: 5)
}

/// 1 Hz ab `start`, Werte in km/h.
private func series(_ kmhValues: [Double], from start: TimeInterval = 0) -> [SpeedSample] {
    kmhValues.enumerated().map { sample(start + Double($0.offset), $0.element * kmh) }
}

private func rounded(_ speed: Double?) -> Double? {
    speed.map { ($0 * 3.6 * 10).rounded() / 10 }
}

/// Echte Einheit aus `RealSpeedData`: Position = Sekunde, leer = kein GPS-Punkt.
private func real(_ text: String) -> [SpeedSample] {
    text.split(separator: ",", omittingEmptySubsequences: false).enumerated().compactMap { second, value in
        Double(value).map { sample(TimeInterval(second), $0) }
    }
}

private let units: [(name: String, samples: [SpeedSample])] = [
    ("01.10. Training", real(RealSpeedData.training0110)), ("01.10. Testspiel", real(RealSpeedData.friendly0110)),
    ("06.10. Training", real(RealSpeedData.training0610)), ("06.10. Testspiel", real(RealSpeedData.friendly0610)),
]

private func session(duration: TimeInterval, id: UUID = UUID(), start: Date = t0) -> ActivitySession {
    ActivitySession(id: id, source: .playerPulse, kind: .teamTraining, start: start, duration: duration, title: "Training",
                    isIndoor: false, distance: nil, energy: nil, heartRate: nil, hasRoute: nil, rating: nil, football: nil,
                    workoutID: id, matchID: nil, timeline: nil)
}

// MARK: - Regeln (synthetisch)

struct SprintConfirmationTests {
    /// Muster vom 06.10.: Rampe 10 → 29 → 36 km/h direkt vor einer GPS-Lücke – weder Höchstwert noch Sprint noch Basis.
    @Test func spikeBeforeGapCountsNowhere() {
        let samples = series([5, 5, 5, 10.4, 28.6, 35.7]) + series([12, 10, 8, 6], from: 31)
        let analysis = SpeedAnalysis(samples: samples)
        #expect(rounded(analysis.maxSpeed) == 12)
        #expect(analysis.sprintBase.map { $0 < 28 * kmh } == true)
        #expect(analysis.efforts(above: 20 * kmh).isEmpty)
    }

    /// Einzelner hoher Punkt mit Abbremsen: Höchstwert ja (bestätigt), Sprint nein (ein Punkt), Basis nur das gehaltene Tempo.
    @Test func singlePeakIsNoSprint() {
        let analysis = SpeedAnalysis(samples: series([10, 18, 24.9, 31.5, 24.1, 8]))
        #expect(rounded(analysis.maxSpeed) == 31.5)
        #expect(rounded(analysis.sprintBase) == 24.9)
        #expect(analysis.efforts(above: 26 * kmh).isEmpty)
    }

    /// Plausibler Sprint: Anstieg, mehrere schnelle Punkte, Abbremsen – Beginn und Ende sind der erste und letzte Punkt
    /// über der Schwelle (nicht der Anlauf), Distanz trapezförmig.
    @Test func plausibleSprintWithStartAndEnd() throws {
        let analysis = SpeedAnalysis(samples: series([4, 12, 21.3, 23.3, 24.5, 25.3, 22.2, 19.7, 12]))
        let effort = try #require(analysis.efforts(above: 20.3 * kmh).first)
        #expect(analysis.efforts(above: 20.3 * kmh).count == 1)
        #expect(effort.start == t0.addingTimeInterval(2) && effort.end == t0.addingTimeInterval(6))
        #expect(rounded(effort.peakSpeed) == 25.3)
        #expect(abs(effort.distance - (21.3 + 23.3 * 2 + 24.5 * 2 + 25.3 * 2 + 22.2) / 2 * kmh) < 1e-9)
    }

    /// Mehrere schnelle Punkte, aber in eine Lücke oder bis zum Ende gelaufen: unbestätigt, kein Sprint (nichts geschätzt –
    /// Ende, Dauer und Distanz wären unbekannt).
    @Test func runIntoGapOrEndIsUnconfirmed() {
        #expect(SpeedAnalysis(samples: series([5, 20.4, 26.9, 22.7, 26.1]) + series([8, 6], from: 75)).efforts(above: 20 * kmh).isEmpty)
        #expect(SpeedAnalysis(samples: series([5, 21, 24, 25])).efforts(above: 20 * kmh).isEmpty)
        #expect(SpeedAnalysis(samples: series([5, 21, 24, 25, 15])).efforts(above: 20 * kmh).count == 1)
    }

    /// Mindestkriterien bleiben bewusst: ≥ 2 Punkte, ≥ 1 s, ≤ 10 s. Keine zusätzliche Mindestdistanz – ein kurzer Antritt
    /// über 1 s (≈ 7 m) zählt (bei 1 Hz wäre eine feinere Grenze Scheingenauigkeit).
    @Test func minimumCriteriaUnchanged() throws {
        let short = try #require(SpeedAnalysis(samples: series([19, 27, 25.4, 11])).efforts(above: 20 * kmh).first)
        #expect(short.duration == 1 && short.distance < 8)
        #expect(SpeedAnalysis(samples: series([19, 27, 11])).efforts(above: 20 * kmh).isEmpty)
        let long = series([10] + Array(repeating: 22, count: 12) + [10])
        #expect(SpeedAnalysis(samples: long).efforts(above: 20 * kmh, maxDuration: SpeedCleaning.maxHighSpeedDuration).isEmpty)
    }

    /// Mehrere Sprints chronologisch; ein Lauf in die Lücke dazwischen fällt weg, die anderen bleiben.
    @Test func multipleSprints() {
        let samples = series([5, 22, 24, 15, 6, 23, 26, 25, 10, 5, 21, 27]) + series([10, 22, 23, 9], from: 30)
        let peaks = SpeedAnalysis(samples: samples).efforts(above: 20 * kmh).map { rounded($0.peakSpeed) }
        #expect(peaks == [24, 26, 23])
    }

    @Test func noSprintsInSlowSession() {
        let analysis = SpeedAnalysis(samples: series([2, 5, 9, 12, 16.4, 12, 7, 3]))
        #expect(analysis.efforts(above: SprintThresholds.minimumSprint).isEmpty)
        #expect(rounded(analysis.maxSpeed) == 16.4)
    }
}

// MARK: - Sprintbasis und Schwelle

struct SprintBaseTests {
    /// Schwelle aus der Basis: Ein Einzelpunkt (31,5) hebt sie nicht – 80 % von 24,9 statt von 31,5 km/h.
    @Test func thresholdFromHeldSpeed() {
        let samples = series([10, 18, 24.9, 31.5, 24.1, 8])
        let report = SprintReport(session: session(duration: 600), samples: samples, best: 31.5 * kmh,
                                  sprintBase: SpeedAnalysis(samples: samples).sprintBase)
        #expect(rounded(report.main.threshold) == 19.9)
        #expect(report.main.count == 1)
        #expect(rounded(report.main.fastest?.peakSpeed) == 31.5)
    }

    /// Ohne Basis gilt die Untergrenze 18 km/h (neue Spieler, nichts geschätzt).
    @Test func withoutBaseFloor() {
        let report = SprintReport(session: session(duration: 600), samples: series([3, 19, 19, 3]), best: 19 * kmh, sprintBase: nil)
        #expect(report.main.threshold == SprintThresholds.minimumSprint)
        #expect(report.main.count == 1)
    }

    /// Persönlich: Wer schneller ist, hat eine höhere Schwelle – ohne Deckel.
    @Test func personalAndUncapped() {
        #expect(rounded(SprintThresholds.sprint(best: 25.4 * kmh)) == 20.3)
        #expect(rounded(SprintThresholds.sprint(best: 32 * kmh)) == 25.6)
    }

    /// Bestwert-Cache: Höchstwert und Basis je Einheit; Best = höchster bestätigter Punkt, Basis = höchste Einheitenbasis.
    @MainActor @Test func storeKeepsSpikeOutOfBest() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: "SprintBase-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let spiky = session(duration: 3000, start: t0.addingTimeInterval(-2 * 86_400))
        let clean = session(duration: 3000, start: t0.addingTimeInterval(-86_400))
        let routes = [spiky.workoutID!: series([5, 5, 5, 10.4, 28.6, 35.7]) + series([12, 10, 8, 6], from: 31),
                      clean.workoutID!: series([4, 12, 21.3, 23.3, 24.5, 25.3, 22.2, 19.7, 12])]
        let store = SprintStore(fileURL: directory.appending(path: "speeds.json"), read: { routes[$0] ?? [] })
        await store.update(sessions: [spiky, clean], now: t0)
        let best = try #require(store.best(sessions: [spiky, clean]))
        #expect(rounded(best.speed) == 25.3 && rounded(best.sprintBase) == 24.5)
        #expect(store.current(spiky.workoutID!)?.version == 5)
        #expect(rounded(store.latest?.main.threshold) == 19.6)
        #expect(store.latest?.main.count == 1)
    }
}

// MARK: - Echte Einheiten 01.10. / 06.10.

struct SprintRealDataTests {
    /// Die Fixture enthält die echte Fehlspitze: 06.10. ab Sekunde 1756 5,3 → 10,4 → 28,6 → 35,7 km/h, dann 25 s kein GPS.
    @Test func fixtureContainsKnownSpike() throws {
        let friendly = units[3].samples
        let ramp = friendly.filter { (1755...1758).contains($0.date.timeIntervalSince(t0)) }.map { rounded($0.speed) }
        #expect(ramp == [5.3, 10.4, 28.6, 35.7])
        let next = try #require(friendly.first { $0.date.timeIntervalSince(t0) > 1758 })
        #expect(next.date.timeIntervalSince(t0) >= 1780)
        #expect(rounded(friendly.map(\.speed).max()) == 35.7)
    }

    /// Höchstwerte: 35,7 (Fehlspitze) zählt nicht mehr, 31,5 ist der höchste bestätigte Punkt. Training 06.10. 16,0 statt 16,4
    /// (16,4 lief in eine 4-s-Lücke).
    @Test func maxSpeeds() {
        #expect(units.map { rounded(SpeedAnalysis(samples: $0.samples).maxSpeed) } == [27.0, 21.0, 16.0, 31.5])
    }

    /// Sprintbasis je Einheit und persönliche Schwelle: 80 % von 25,4 = 20,3 km/h (alt: 80 % von 35,7 = 28,6).
    @Test func baseAndThreshold() throws {
        let bases = units.map { SpeedAnalysis(samples: $0.samples).sprintBase }
        #expect(bases.map(rounded) == [25.4, 19.2, 11.8, 24.9])
        let base = try #require(bases.compactMap { $0 }.max())
        #expect(rounded(SprintThresholds.sprint(best: base)) == 20.3)
    }

    /// Erkannte Sprints mit der persönlichen Schwelle: die plausiblen Läufe 25,3 / 27,0 (01.10.) und 31,5 / 27,2 / 25,0
    /// (06.10.); kein Sprint aus den Rampen in GPS-Lücken (35,7 / 32,3 / 27,5 / 26,9), keiner im ruhigen Training.
    @Test func sprintsWithPersonalThreshold() throws {
        let base = try #require(units.compactMap { SpeedAnalysis(samples: $0.samples).sprintBase }.max())
        let threshold = SprintThresholds.sprint(best: base)
        let found = units.map { SpeedAnalysis(samples: $0.samples).efforts(above: threshold, maxDuration: SpeedCleaning.maxHighSpeedDuration) }
        #expect(found.map { $0.map { rounded($0.peakSpeed) } } == [[25.3, 27.0], [], [], [31.5, 27.2, 25.0]])
        #expect(found.map { $0.map { $0.start.timeIntervalSince(t0) } } == [[1788, 3223], [], [], [979, 1405, 1670]])
        let spikeSeconds: [TimeInterval] = [1758, 654, 830, 153] // 35,7 / 32,3 / 27,5 / 26,9 km/h
        #expect(!found[3].contains { effort in spikeSeconds.contains { (effort.start.timeIntervalSince(t0)...effort.end.timeIntervalSince(t0)).contains($0) } })
    }

    /// Mit der alten Schwelle (aus der Fehlspitze) wäre kein echter Lauf erreichbar – genau der gemeldete Fehler.
    @Test func oldThresholdFindsNothing() {
        let old = SprintThresholds.sprint(best: 35.7 * kmh)
        #expect(units.allSatisfy { SpeedAnalysis(samples: $0.samples).efforts(above: old).isEmpty })
    }

    /// Empfindlichkeit dokumentiert (Anzahl je feste Schwelle 20/22/24/25/26 km/h).
    @Test func sensitivity() {
        let counts = [20.0, 22, 24, 25, 26].map { limit in units.map { SpeedAnalysis(samples: $0.samples).efforts(above: limit * kmh).count } }
        #expect(counts == [[2, 0, 0, 3], [2, 0, 0, 3], [2, 0, 0, 1], [1, 0, 0, 0], [0, 0, 0, 0]])
    }

    /// Ganze Kette wie in der App: Cache → Bestwert/Basis → Bericht der neuesten Einheit (06.10. Testspiel).
    @MainActor @Test func throughSprintStore() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: "SprintReal-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let sessions = units.indices.map { session(duration: 4000, start: t0.addingTimeInterval(Double($0 - 4) * 86_400)) }
        let routes = Dictionary(uniqueKeysWithValues: zip(sessions.map { $0.workoutID! }, units.map(\.samples)))
        let store = SprintStore(fileURL: directory.appending(path: "speeds.json"), read: { routes[$0] ?? [] })
        await store.update(sessions: sessions, now: t0)
        let best = try #require(store.best(sessions: sessions))
        #expect(rounded(best.speed) == 31.5 && rounded(best.sprintBase) == 25.4)
        let latest = try #require(store.latest)
        #expect(rounded(latest.main.threshold) == 20.3)
        #expect(latest.main.sprints.map { rounded($0.peakSpeed) } == [31.5, 27.2, 25.0])
    }
}

// MARK: - Darstellung (E61) bleibt: SprintTrack aus den neu erkannten Sprints

struct SprintRobustnessTrackTests {
    /// Die Strecke enthält genau die GPS-Punkte im Zeitfenster des erkannten Sprints; die Rampe in die Lücke bekommt keine.
    @Test func trackUsesDetectedWindowOnly() throws {
        let speeds = series([4, 12, 21.3, 23.3, 24.5, 25.3, 22.2, 19.7, 12, 10.4, 28.6, 35.7])
        let pitch = Pitch(name: "Test", center: GeoPoint(latitude: 48.137, longitude: 11.575), length: 105, width: 68, bearing: 0)
        let points = speeds.enumerated().map { index, sample in
            RoutePoint(date: sample.date, position: PitchGeometry.geo(along: Double(index) * 5 - 30, across: 0, pitch: pitch), horizontalAccuracy: 5)
        }
        let report = SprintReport(session: session(duration: 600), samples: speeds, best: 25.3 * kmh, sprintBase: 25.3 * kmh)
        let tracks = SprintTrack.make(efforts: report.main.sprints, points: points, pitch: pitch, rotated: [])
        let track = try #require(tracks.first)
        #expect(tracks.count == 1)
        #expect(track.points.map(\.date) == (2...6).map { t0.addingTimeInterval(Double($0)) })
        #expect(track.positions.count == 5 && SprintTrack.fastest(tracks) == 1)
    }
}
