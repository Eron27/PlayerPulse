import Foundation
import Testing
@testable import PlayerPulse

// Phase 12.12 (E63): Einheit/Sprint abspielen – nur Darstellung bereits vorhandener Zeitreihen. Geprüft wird die Zuordnung
// am Zeitstempel (GPS, Tempo, HF, Zone, Abschnitt, Sprint), Lücken und Leerzustände; die Sprint-Erkennung bleibt unberührt.

private let t0 = Date(timeIntervalSinceReferenceDate: 815_000_000)
private let munich = GeoPoint(latitude: 48.137, longitude: 11.575)
private let field = Pitch(name: "Test", center: munich, length: 105, width: 68, bearing: 0)

private func at(_ seconds: Double) -> Date { t0.addingTimeInterval(seconds) }

private func point(_ seconds: Double, along: Double = 0) -> RoutePoint {
    RoutePoint(date: at(seconds), position: PitchGeometry.geo(along: along, across: 0, pitch: field), horizontalAccuracy: 5)
}

private func speed(_ seconds: Double, _ kmh: Double) -> SpeedSample {
    SpeedSample(date: at(seconds), speed: kmh / 3.6, speedAccuracy: nil, horizontalAccuracy: 5)
}

/// 1 Hz: Sekunde s bei along = s m mit Tempo `kmh[s]`.
private func route(_ kmh: [Double], from start: Int = 0) -> (points: [RoutePoint], speeds: [SpeedSample]) {
    let seconds = kmh.indices.map { Double(start + $0) }
    return (seconds.map { point($0, along: $0 - 50) }, zip(seconds, kmh).map { speed($0, $1) })
}

private func replay(points: [RoutePoint], speeds: [SpeedSample], heartRates: [HeartRatePoint] = [], maxHR: Double? = 190,
                    segments: [MatchTimeline.Segment] = [], pauses: [DateInterval] = [], efforts: [SprintEffort] = [],
                    length: Double = 120) -> SessionReplay {
    SessionReplay(points: points, speeds: speeds, heartRates: heartRates, maxHR: maxHR, segments: segments, pauses: pauses,
                  sprints: SprintTrack.make(efforts: efforts, points: points, pitch: field, rotated: []),
                  range: DateInterval(start: t0, duration: length))
}

private func rounded(_ speed: Double?) -> Double? { speed.map { ($0 * 3.6 * 10).rounded() / 10 } }

struct SessionReplaySyncTests {
    /// GPS, Tempo und HF am selben Zeitpunkt – jeweils der letzte Wert davor, nie ein späterer.
    @Test func valuesAtSameTimestamp() {
        let data = route([5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 14, 12])
        let heartRates = [HeartRatePoint(date: at(0), bpm: 120), HeartRatePoint(date: at(5), bpm: 150), HeartRatePoint(date: at(10), bpm: 164)]
        let state = replay(points: data.points, speeds: data.speeds, heartRates: heartRates).state(at: at(10.6))
        #expect(state.position?.date == at(10))
        #expect(rounded(state.speed) == 15)
        #expect(state.heartRate == 164)
        #expect(state.zone == 4) // 164 / 190 = 86 % → Zone 4
        #expect(replay(points: data.points, speeds: data.speeds, heartRates: heartRates).state(at: at(9.9)).heartRate == 150)
    }

    /// GPS-Lücke: Position und Tempo gelten höchstens 2,5 s – danach Lücke statt eingefrorenem Wert; HF bis 60 s.
    @Test func gapsAreShownNotFilled() {
        let first = route([5, 6, 7]), second = route([7, 6, 5], from: 20)
        let heartRates = [HeartRatePoint(date: at(0), bpm: 140), HeartRatePoint(date: at(90), bpm: 150)]
        let replay = replay(points: first.points + second.points, speeds: first.speeds + second.speeds, heartRates: heartRates)
        #expect(replay.state(at: at(4.5)).position?.date == at(2)) // genau 2,5 s: gilt noch
        #expect(replay.state(at: at(4.6)).position == nil)
        #expect(replay.state(at: at(10)).speed == nil)
        #expect(replay.state(at: at(21)).position?.date == at(21))
        #expect(replay.state(at: at(59)).heartRate == 140)
        #expect(replay.state(at: at(61)).heartRate == nil && replay.state(at: at(61)).zone == nil)
        #expect(replay.state(at: at(-1)).position == nil) // vor dem ersten Punkt nichts
    }

    /// Ohne HF (oder ohne HFmax): Tempo und Position laufen, HF/Zone fehlen ehrlich.
    @Test func withoutHeartRate() {
        let data = route([5, 6, 7, 6])
        let state = replay(points: data.points, speeds: data.speeds).state(at: at(2))
        #expect(state.heartRate == nil && state.zone == nil && state.position != nil)
        let noMax = replay(points: data.points, speeds: data.speeds, heartRates: [HeartRatePoint(date: at(0), bpm: 160)], maxHR: nil)
        #expect(noMax.state(at: at(2)).heartRate == 160 && noMax.state(at: at(2)).zone == nil)
    }

    /// Pause des Workouts: keine Position, als Pause gekennzeichnet.
    @Test func pauseIsMarked() {
        let data = route(Array(repeating: 6, count: 30))
        let state = replay(points: data.points, speeds: data.speeds, pauses: [DateInterval(start: at(10), end: at(20))]).state(at: at(15))
        #expect(state.isPaused && state.position == nil && state.speed == nil)
    }

    /// Tempo = bereinigte Werte wie Höchstwert und Sprints: eine Einzelspitze erscheint nicht – es gilt der Wert davor.
    @Test func speedIsCleaned() {
        let data = route([14, 14, 38, 14, 14])
        #expect(rounded(replay(points: data.points, speeds: data.speeds).state(at: at(2.2)).speed) == 14)
    }

    /// Keine GPS-Route: Leerzustand, kein Wert erfunden.
    @Test func emptyWithoutRoute() {
        let replay = replay(points: [], speeds: [], heartRates: [HeartRatePoint(date: at(0), bpm: 140)])
        #expect(replay.isEmpty)
        let state = replay.state(at: at(1))
        #expect(state.position == nil && state.speed == nil && state.sprint == nil)
    }

    /// Binäre Suche: Grenzen exakt.
    @Test func lookupBoundaries() {
        let dates = [0.0, 1, 2, 5].map(at)
        #expect(SessionReplay.last(dates, at: at(2), within: 0, { $0 }) == at(2))
        #expect(SessionReplay.last(dates, at: at(4), within: 2, { $0 }) == at(2))
        #expect(SessionReplay.last(dates, at: at(4.1), within: 2, { $0 }) == nil)
        #expect(SessionReplay.last(dates, at: at(-0.1), within: 10, { $0 }) == nil)
        #expect(SessionReplay.last([Date](), at: at(1), within: 10, { $0 }) == nil)
    }

    @Test func clock() {
        #expect(SessionReplay.clock(0) == "0:00")
        #expect(SessionReplay.clock(2262.9) == "37:42")
        #expect(SessionReplay.clock(5653) == "94:13")
        #expect(SessionReplay.clock(-3) == "0:00")
    }
}

struct SessionReplaySprintTests {
    /// Start = erster, Ende = letzter Punkt des erkannten Zeitfensters; schnellster Punkt = Zeitpunkt der Spitze.
    @Test func startPeakAndEnd() throws {
        let data = route([5, 12, 21, 24, 27, 25, 22, 15, 8])
        let effort = try #require(SpeedAnalysis(samples: data.speeds).efforts(above: 20 / 3.6).first)
        #expect(effort.start == at(2) && effort.end == at(6) && effort.peakDate == at(4))
        let track = try #require(SprintTrack.make(efforts: [effort], points: data.points, pitch: field, rotated: []).first)
        #expect(track.points.first?.date == at(2) && track.points.last?.date == at(6))
        let peak = try #require(track.peakIndex)
        #expect(track.points[peak].date == at(4))
        #expect(track.positions[peak] == PitchGeometry.position(track.points[peak].position, pitch: field))
    }

    /// Gleichstand an der Spitze: der erste Zeitpunkt. Fehlt dort die Position, keine Markierung (nichts verschoben).
    @Test func peakTieAndMissingPosition() throws {
        let data = route([5, 21, 26, 26, 22, 10])
        let effort = try #require(SpeedAnalysis(samples: data.speeds).efforts(above: 20 / 3.6).first)
        #expect(effort.peakDate == at(2))
        let withoutPeak = data.points.filter { $0.date != at(2) }
        let track = try #require(SprintTrack.make(efforts: [effort], points: withoutPeak, pitch: field, rotated: []).first)
        #expect(track.peakIndex == nil && track.isDrawable)
    }

    /// Die Erkennung selbst bleibt gleich: gleiche Sprints, gleiche Werte – nur der Zeitpunkt der Spitze kommt hinzu.
    @Test func detectionUnchanged() throws {
        let data = route([5, 12, 21, 24, 27, 25, 22, 15, 8])
        let effort = try #require(SpeedAnalysis(samples: data.speeds).efforts(above: 20 / 3.6).first)
        let plain = SprintEffort(start: effort.start, end: effort.end, distance: effort.distance, peakSpeed: effort.peakSpeed)
        #expect(plain.duration == effort.duration && plain.averageSpeed == effort.averageSpeed)
        #expect(rounded(effort.peakSpeed) == 27 && effort.duration == 4)
    }

    /// Phase aus dem Zeitstempel des gezeigten Tempo-Werts: Start → Beschleunigung → Höchstgeschwindigkeit → Abbremsen → Ende.
    @Test func phases() throws {
        let data = route([5, 12, 21, 24, 27, 25, 22, 15, 8])
        let effort = try #require(SpeedAnalysis(samples: data.speeds).efforts(above: 20 / 3.6).first)
        let replay = replay(points: data.points, speeds: data.speeds, efforts: [effort])
        #expect([1.5, 2.2, 3.4, 4.1, 5.3, 6.0, 7.2].map { replay.state(at: at($0)).phase }
                == [nil, .start, .acceleration, .peak, .deceleration, .end, nil])
        #expect(replay.state(at: at(3)).sprint == 1 && replay.state(at: at(7)).sprint == nil)
    }

    /// Abspielbereich: Zeitfenster ± 3 s, begrenzt auf die Aufzeichnung; „Nur Sprints“ springt zum nächsten.
    @Test func windowsAndNext() throws {
        let data = route([22, 25, 15] + Array(repeating: 6, count: 20) + [21, 26, 24, 10])
        let efforts = SpeedAnalysis(samples: data.speeds).efforts(above: 20 / 3.6)
        let replay = replay(points: data.points, speeds: data.speeds, efforts: efforts, length: 28)
        #expect(replay.sprints.count == 2)
        let first = try #require(replay.sprints.first), second = try #require(replay.sprints.last)
        #expect(replay.window(first) == DateInterval(start: at(0), end: at(4)))    // vorn begrenzt
        #expect(replay.window(second) == DateInterval(start: at(20), end: at(28))) // hinten begrenzt
        #expect(replay.sprint(after: first.number) == second && replay.sprint(after: second.number) == nil)
    }

    /// Mehrere Sprints: chronologisch nummeriert, nächster nach Nummer, beim letzten Ende.
    @Test func multipleSprintsInOrder() {
        let data = route([5, 22, 24, 15, 6, 6, 6, 6, 21, 27, 22, 9, 6, 6, 6])
        let efforts = SpeedAnalysis(samples: data.speeds).efforts(above: 20 / 3.6)
        let replay = replay(points: data.points, speeds: data.speeds, efforts: efforts)
        #expect(replay.sprints.map(\.number) == [1, 2])
        #expect(replay.sprint(after: 1)?.effort.start == at(8))
        #expect(replay.sprint(after: 2) == nil)
        let window = replay.window(replay.sprints[1])
        #expect(window.start == at(5) && window.end == at(13))
    }

    /// Keine Sprints: Wiedergabe der ganzen Einheit, kein Sprintstatus.
    @Test func noSprints() {
        let data = route([5, 8, 12, 10, 6])
        let replay = replay(points: data.points, speeds: data.speeds)
        #expect(replay.sprints.isEmpty && replay.state(at: at(2)).sprint == nil && !replay.isEmpty)
    }

    /// Echte Einheit 06.10. (Testspiel): Sprint 1 startet bei Sekunde 979, Spitze 31,5 km/h bei 980, Ende 981.
    @Test func realSprintStartPeakEnd() throws {
        let samples = RealSpeedData.friendly0610.split(separator: ",", omittingEmptySubsequences: false).enumerated().compactMap { second, value in
            Double(value).map { SpeedSample(date: at(Double(second)), speed: $0, speedAccuracy: nil, horizontalAccuracy: 5) }
        }
        let effort = try #require(SpeedAnalysis(samples: samples).efforts(above: 20.3 / 3.6).first)
        #expect(effort.start == at(979) && effort.peakDate == at(980) && effort.end == at(981))
        #expect(rounded(effort.peakSpeed) == 31.5)
        #expect(SessionReplay.phase(of: effort, sample: at(980)) == .peak)
    }
}

struct SessionReplayTimelineTests {
    private func segment(_ state: SessionReplay, _ minutes: Double) -> String? {
        state.state(at: at(minutes * 60)).segment?.title
    }

    /// Spiel mit Aufwärmen und Halbzeit: Abschnitt je Zeitpunkt aus der Timeline.
    @Test func matchWithHalftime() {
        let timeline = MatchTimeline(activitySessionID: UUID(), events: [
            .init(date: at(0), kind: .warmupStart, source: .watch), .init(date: at(15 * 60), kind: .matchStart, source: .watch),
            .init(date: at(60 * 60), kind: .firstHalfEnd, source: .watch), .init(date: at(75 * 60), kind: .secondHalfStart, source: .watch),
            .init(date: at(120 * 60), kind: .matchEnd, source: .watch)])
        let data = route([6, 6, 5])
        let replay = replay(points: data.points, speeds: data.speeds, segments: timeline.segments(end: at(125 * 60)), length: 125 * 60)
        #expect([5.0, 20, 65, 80, 122].map { segment(replay, $0) } == ["Aufwärmen", "1. Halbzeit", "Halbzeitpause", "2. Halbzeit", nil])
    }

    /// Testspiel (E59): ohne Aufwärmabschnitt – von Beginn an 1. Halbzeit.
    @Test func friendlyWithoutWarmup() throws {
        let timeline = try #require(MatchTimeline.started(type: .friendly, at: t0))
        let data = route([6, 6, 5])
        let replay = replay(points: data.points, speeds: data.speeds, segments: timeline.segments(end: at(40 * 60)), length: 40 * 60)
        #expect(segment(replay, 0) == "1. Halbzeit" && segment(replay, 30) == "1. Halbzeit")
    }

    /// Altes Testspiel, nachträglich korrigiert: das frühere Aufwärmen zählt als 1. Halbzeit.
    @Test func correctedLegacyFriendly() {
        let legacy = MatchTimeline(activitySessionID: UUID(), events: [
            .init(date: at(0), kind: .warmupStart, source: .watch), .init(date: at(20 * 60), kind: .matchStart, source: .watch),
            .init(date: at(40 * 60), kind: .matchEnd, source: .watch)])
        let data = route([6, 6, 5])
        let before = replay(points: data.points, speeds: data.speeds, segments: legacy.segments(end: at(40 * 60)), length: 40 * 60)
        let corrected = legacy.assigningWarmupToFirstHalf(at: at(50 * 60))
        let after = replay(points: data.points, speeds: data.speeds, segments: corrected.segments(end: at(40 * 60)), length: 40 * 60)
        #expect(segment(before, 5) == "Aufwärmen")
        #expect(segment(after, 5) == "1. Halbzeit" && segment(after, 30) == "1. Halbzeit")
    }

    /// Ohne Timeline (Training): kein Abschnitt.
    @Test func trainingWithoutTimeline() {
        let data = route([6, 6, 5])
        #expect(replay(points: data.points, speeds: data.speeds).state(at: at(1)).segment == nil)
    }
}

struct SprintEmphasisTests {
    /// Linienstärke stetig nach Spitzentempo – ohne erfundene Grenze; ein Sprint allein volle Stärke.
    @Test func emphasisIsRelative() throws {
        let data = route([5, 21, 22, 10, 5, 23, 26, 10, 5, 22, 24, 10])
        let tracks = SprintTrack.make(efforts: SpeedAnalysis(samples: data.speeds).efforts(above: 20 / 3.6), points: data.points,
                                      pitch: field, rotated: [])
        #expect(tracks.count == 3)
        let emphasis = tracks.map { SprintTrack.emphasis($0, among: tracks) }
        #expect(emphasis[0] == 0 && emphasis[1] == 1 && abs(emphasis[2] - 0.5) < 1e-9)
        #expect(SprintTrack.emphasis(tracks[0], among: [tracks[0]]) == 1)
    }
}
