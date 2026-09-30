import Foundation
import Testing
@testable import PlayerPulse

// Phase 7.10 (Bug C, E34): Wie stark ein Spiel/Testspiel die Bereitschaft senkt, richtet sich nach der tatsächlichen Belastung
// (`MatchStrain`): Session-RPE ≥ 600 AU hoch, ≥ 300 mittel, sonst gering. Ohne RPE: Pflichtspiel hoch (vorsichtig wie bisher),
// Testspiel nach Spielzeit (Timeline-Nettospielzeit, sonst Dauer) ab 60 min mittel. Trainings nie, Bank (0 min) nie.
// Abzüge: hoch −25 (< 24 h, auffällig/Deckel) / −15 / −5 bis 72 h; mittel −10 (< 24 h, nicht auffällig) / −5 bis 48 h; gering keiner.

private let berlin: Calendar = {
    var calendar = Calendar(identifier: .iso8601)
    calendar.timeZone = TimeZone(identifier: "Europe/Berlin")!
    return calendar
}()

private let now = berlin.date(from: DateComponents(year: 2026, month: 10, day: 28, hour: 12))!

private func day(_ daysAgo: Int, _ hour: Int) -> Date {
    berlin.date(bySettingHour: hour, minute: 0, second: 0, of: berlin.date(byAdding: .day, value: -daysAgo, to: now)!)!
}

/// Aufgezeichnete Einheit (Watch), deren Ende `hours` vor `now` liegt.
private func recorded(_ kind: ActivitySession.Kind, endedHoursAgo hours: Double, minutes: Double = 90, rpe: Int? = nil,
                      hrLoad: Double? = nil, timeline: ((Date) -> [MatchTimeline.Event])? = nil) -> ActivitySession {
    let start = now.addingTimeInterval(-hours * 3600 - minutes * 60)
    let id = UUID()
    return ActivitySession(id: id, source: .playerPulse, kind: kind, start: start, duration: minutes * 60, title: "Einheit", isIndoor: false,
                           distance: nil, energy: nil, heartRate: hrLoad.map { .init(average: nil, max: nil, load: $0) }, hasRoute: nil,
                           rating: rpe.map { .init(rpe: $0, source: .watch) }, football: nil, workoutID: id, matchID: nil,
                           timeline: timeline.map { MatchTimeline(activitySessionID: id, events: $0(start)) })
}

/// Spiel ohne Watch (Anstoß vor `hours` h) – Referenz für die Regel ist Anstoß + 105 min.
private func manual(_ type: SessionType = .match, kickoffHoursAgo hours: Double, sessionMinutes: Int? = nil, minutesPlayed: Int? = 90,
                    rpe: Int? = nil) -> ActivitySession {
    ActivitySession(match: MatchRecord(date: now.addingTimeInterval(-hours * 3600), type: type, minutesPlayed: minutesPlayed,
                                       sessionMinutes: sessionMinutes, rpe: rpe))
}

/// Timeline ab Workout-Start: Aufwärmen, Anpfiff, Halbzeit, 2. Halbzeit, Abpfiff (Minuten nach Start; nil = fehlt).
private func timeline(kickoff: Double, halftime: Double, secondHalf: Double, end: Double?) -> (Date) -> [MatchTimeline.Event] {
    { start in
        [MatchTimeline.Event(date: start, kind: .warmupStart, source: .watch),
         .init(date: start.addingTimeInterval(kickoff * 60), kind: .matchStart, source: .watch),
         .init(date: start.addingTimeInterval(halftime * 60), kind: .firstHalfEnd, source: .watch),
         .init(date: start.addingTimeInterval(secondHalf * 60), kind: .secondHalfStart, source: .watch)]
            + (end.map { [.init(date: start.addingTimeInterval($0 * 60), kind: .matchEnd, source: .watch)] } ?? [])
    }
}

/// Gleichmäßige HF-Woche (jeden Tag 90 min, HF-Belastung 100, 5 Uhr) → Belastungsfaktor 100, Messgröße HF. Spiele ohne
/// HF-Belastung ändern den Quotienten nicht – die Differenz ist genau der Spielabzug.
private let steady = (0...34).map { daysAgo -> ActivitySession in
    let id = UUID()
    return ActivitySession(id: id, source: .playerPulse, kind: .teamTraining, start: day(daysAgo, 5), duration: 5400, title: "Training",
                           isIndoor: false, distance: nil, energy: nil, heartRate: .init(average: nil, max: nil, load: 100), hasRoute: nil,
                           rating: nil, football: nil, workoutID: id, matchID: nil)
}

/// Schlaf, Ruhepuls und HRV wie gewohnt (je 100) – damit ein Deckel sichtbar wird.
private let usualHealth: RecoveryData = {
    func series(_ days: ClosedRange<Int>, _ value: Double) -> [DayValue] { days.map { DayValue(date: day($0, 0), value: value) } }
    return RecoveryData(sleepHours: series(0...28, 8), restingHR: series(0...28, 50), hrv: series(0...30, 60))
}()

private func readiness(_ sessions: [ActivitySession], health: RecoveryData = RecoveryData()) -> Readiness {
    Readiness(sessions: sessions, health: health, now: now, calendar: berlin)
}

private func loadFactor(_ sessions: [ActivitySession]) throws -> RecoveryFactor {
    try #require(readiness(sessions).factors.first { $0.kind == .load })
}

/// Abzug durch `match` gegenüber derselben Woche ohne das Spiel.
private func penalty(_ match: ActivitySession) throws -> Double {
    try loadFactor(steady).score - loadFactor(steady + [match]).score
}

// MARK: - Einstufung

struct MatchStrainLevelTests {
    /// Session-RPE entscheidet – für Testspiele und Pflichtspiele gleich.
    @Test(arguments: [ActivitySession.Kind.friendly, .match])
    func sessionRPEDecides(kind: ActivitySession.Kind) {
        #expect(MatchStrain(session: recorded(kind, endedHoursAgo: 12, minutes: 90, rpe: 8)) == .high) // 720 AU
        #expect(MatchStrain(session: recorded(kind, endedHoursAgo: 12, minutes: 90, rpe: 5)) == .moderate) // 450 AU
        #expect(MatchStrain(session: recorded(kind, endedHoursAgo: 12, minutes: 60, rpe: 3)) == .low) // 180 AU
    }

    /// Grenzen: genau 600 AU hoch, knapp darunter mittel; genau 300 AU mittel, knapp darunter gering.
    @Test func sessionRPEBoundaries() {
        #expect(MatchStrain(session: recorded(.friendly, endedHoursAgo: 12, minutes: 100, rpe: 6)) == .high) // 600
        #expect(MatchStrain(session: recorded(.friendly, endedHoursAgo: 12, minutes: 5999.0 / 60, rpe: 6)) == .moderate) // 599,9
        #expect(MatchStrain(session: recorded(.friendly, endedHoursAgo: 12, minutes: 60, rpe: 5)) == .moderate) // 300
        #expect(MatchStrain(session: recorded(.friendly, endedHoursAgo: 12, minutes: 3599.0 / 60, rpe: 5)) == .low) // 299,9
        #expect(MatchStrain.highLoad == 600 && MatchStrain.moderateLoad == 300)
    }

    /// Ohne RPE: Pflichtspiel vorsichtig hoch – auch kurz; Testspiel nach Dauer, Grenze 60 min.
    @Test func withoutRPE() {
        #expect(MatchStrain(session: recorded(.match, endedHoursAgo: 12, minutes: 90)) == .high)
        #expect(MatchStrain(session: recorded(.match, endedHoursAgo: 12, minutes: 30)) == .high)
        #expect(MatchStrain(session: recorded(.friendly, endedHoursAgo: 12, minutes: 90)) == .moderate)
        #expect(MatchStrain(session: recorded(.friendly, endedHoursAgo: 12, minutes: 60)) == .moderate)
        #expect(MatchStrain(session: recorded(.friendly, endedHoursAgo: 12, minutes: 59)) == .low)
    }

    /// Testspiel mit Timeline: Nettospielzeit (ohne Aufwärmen und Halbzeitpause) statt Dauer; ohne Abpfiff bis Workout-Ende.
    @Test func friendlyUsesNetPlayingTime() {
        // 100 min aufgezeichnet, aber nur 2 × 25 min gespielt → gering (nach Dauer wäre es mittel).
        let short = recorded(.friendly, endedHoursAgo: 12, minutes: 100, timeline: timeline(kickoff: 20, halftime: 45, secondHalf: 55, end: 80))
        #expect(MatchStrain(session: short) == .low)
        // Genau 2 × 30 min = 60 min → mittel; 59 min → gering.
        let sixty = recorded(.friendly, endedHoursAgo: 12, minutes: 100, timeline: timeline(kickoff: 10, halftime: 40, secondHalf: 50, end: 80))
        #expect(MatchStrain(session: sixty) == .moderate)
        let fiftyNine = recorded(.friendly, endedHoursAgo: 12, minutes: 100, timeline: timeline(kickoff: 10, halftime: 40, secondHalf: 50, end: 79))
        #expect(MatchStrain(session: fiftyNine) == .low)
        // Ohne Abpfiff: 2. Halbzeit bis zum Workout-Ende (25 + 55 = 80 min) → mittel.
        let noWhistle = recorded(.friendly, endedHoursAgo: 12, minutes: 100, timeline: timeline(kickoff: 10, halftime: 35, secondHalf: 45, end: nil))
        #expect(MatchStrain(session: noWhistle) == .moderate)
        // Mit RPE zählt die RPE, nicht die Spielzeit.
        let rated = recorded(.friendly, endedHoursAgo: 12, minutes: 100, rpe: 8, timeline: timeline(kickoff: 20, halftime: 45, secondHalf: 55, end: 80))
        #expect(MatchStrain(session: rated) == .high)
    }

    /// Spiel ohne Watch: Session-RPE nur mit Dauer; sonst Pflichtspiel hoch, Testspiel nach eingetragener Zeit.
    @Test func manualMatches() {
        #expect(MatchStrain(session: manual(.match, kickoffHoursAgo: 12, sessionMinutes: 100, rpe: 7)) == .high) // 700
        #expect(MatchStrain(session: manual(.match, kickoffHoursAgo: 12, sessionMinutes: 60, rpe: 4)) == .low) // 240
        #expect(MatchStrain(session: manual(.match, kickoffHoursAgo: 12, rpe: 4)) == .high) // ohne Dauer: Session-RPE unbekannt
        #expect(MatchStrain(session: manual(.match, kickoffHoursAgo: 12, sessionMinutes: 100)) == .high)
        #expect(MatchStrain(session: manual(.friendly, kickoffHoursAgo: 12, sessionMinutes: 100, rpe: 8)) == .high) // 800
        #expect(MatchStrain(session: manual(.friendly, kickoffHoursAgo: 12, sessionMinutes: 90)) == .moderate)
        #expect(MatchStrain(session: manual(.friendly, kickoffHoursAgo: 12, sessionMinutes: 45, minutesPlayed: nil)) == .low)
        // Einsatzminuten vor Dauer (eingewechselt: 30 von 100 min → gering).
        #expect(MatchStrain(session: manual(.friendly, kickoffHoursAgo: 12, sessionMinutes: 100, minutesPlayed: 30)) == .low)
        // Weder Dauer noch Einsatzminuten: nichts geschätzt → gering.
        #expect(MatchStrain(session: manual(.friendly, kickoffHoursAgo: 12, minutesPlayed: nil)) == .low)
    }

    /// Abzug je Stufe und Zeitfenster (Stunden seit Spielende).
    @Test func penaltyTable() {
        let hours: [Double] = [0, 23.9, 24, 47.9, 48, 71.9, 72, 200]
        #expect(hours.map(MatchStrain.high.penalty) == [25, 25, 15, 15, 5, 5, 0, 0])
        #expect(hours.map(MatchStrain.moderate.penalty) == [10, 10, 5, 5, 0, 0, 0, 0])
        #expect(hours.map(MatchStrain.low.penalty) == [0, 0, 0, 0, 0, 0, 0, 0])
    }
}

// MARK: - Wirkung auf die Bereitschaft

struct MatchStrainReadinessTests {
    /// Training – auch sehr hart bewertet – löst nie die Spielregel aus.
    @Test func trainingNeverTriggersMatchRule() throws {
        let hard = recorded(.teamTraining, endedHoursAgo: 6, minutes: 120, rpe: 10)
        #expect(try penalty(hard) == 0)
        let factor = try loadFactor(steady + [hard])
        #expect(factor.rating != .attention)
        #expect(!factor.detail.contains("Spiel"))
        #expect(try penalty(recorded(.individual, endedHoursAgo: 6, minutes: 120, rpe: 10)) == 0)
    }

    /// Hohe Belastung < 24 h: −25, auffällig, gedeckelt, eigener Hinweis – beim Testspiel mit Wort „Testspiel“, ohne Zusatz.
    @Test func highStrainWithin24hIsAttentionAndCapped() throws {
        let friendly = recorded(.friendly, endedHoursAgo: 12, rpe: 8) // 720 AU
        #expect(try penalty(friendly) == 25)
        let r = readiness(steady + [friendly], health: usualHealth)
        let factor = try #require(r.factors.first { $0.kind == .load })
        #expect(factor.rating == .attention)
        #expect(factor.hint == "Spiel vor weniger als 24 h – Erholungsphase")
        #expect(factor.detail.contains("Testspiel vor 12 h"))
        #expect(!factor.detail.contains("hohe Belastung") && !factor.detail.contains("mittlere Belastung"))
        #expect(try #require(r.score) <= Readiness.attentionCap)
        #expect(try loadFactor(steady + [recorded(.match, endedHoursAgo: 12)]).detail.contains("Spiel vor 12 h"))
    }

    /// Mittlere Belastung < 24 h: nur −10, NICHT auffällig – kein Deckel, „Gute Bereitschaft“ bleibt möglich.
    @Test func moderateStrainWithin24hIsNotCapped() throws {
        let friendly = recorded(.friendly, endedHoursAgo: 12) // ohne RPE, 90 min
        #expect(try penalty(friendly) == 10)
        let r = readiness(steady + [friendly], health: usualHealth)
        let factor = try #require(r.factors.first { $0.kind == .load })
        #expect(factor.rating != .attention)
        #expect(factor.detail.contains("Testspiel vor 12 h (mittlere Belastung)"))
        #expect(try #require(r.score) > Readiness.attentionCap)
        #expect(r.status == .good)
        // Pflichtspiel mit mittlerer RPE: ebenso −10, nicht auffällig.
        let match = recorded(.match, endedHoursAgo: 12, rpe: 5) // 450 AU
        #expect(try penalty(match) == 10)
        #expect(try loadFactor(steady + [match]).rating != .attention)
        #expect(try loadFactor(steady + [match]).detail.contains("Spiel vor 12 h (mittlere Belastung)"))
    }

    /// Zeitfenster je Stufe über die Readiness (Ende der Aufzeichnung als Bezug).
    @Test func windowsPerLevel() throws {
        func friendly(_ hours: Double, rpe: Int?) -> ActivitySession { recorded(.friendly, endedHoursAgo: hours, rpe: rpe) }
        #expect(try [23.9, 24.1, 47.9, 48.1, 71.9, 72.1].map { try penalty(friendly($0, rpe: 8)) } == [25, 15, 15, 5, 5, 0])
        #expect(try [23.9, 24.1, 47.9, 48.1].map { try penalty(friendly($0, rpe: nil)) } == [10, 5, 5, 0])
        #expect(try [1, 30, 60].map { try penalty(friendly($0, rpe: 3)) } == [0, 0, 0]) // 270 AU: gering
        // Mittel zwischen 24 und 48 h: nicht auffällig.
        #expect(try loadFactor(steady + [friendly(30, rpe: nil)]).rating != .attention)
    }

    /// Geringe Belastung: kein Abzug, nie auffällig – auch beim Pflichtspiel mit niedriger RPE.
    @Test func lowStrainHasNoEffect() throws {
        let easyFriendly = recorded(.friendly, endedHoursAgo: 6, minutes: 45)
        let easyMatch = recorded(.match, endedHoursAgo: 6, minutes: 60, rpe: 3) // 180 AU
        for session in [easyFriendly, easyMatch] {
            #expect(try penalty(session) == 0)
            #expect(try loadFactor(steady + [session]).rating != .attention)
        }
        #expect(readiness(steady + [easyMatch], health: usualHealth).status == .good)
    }

    /// Pflichtspiel ohne RPE bleibt vorsichtig hoch (wie bisher).
    @Test func officialMatchWithoutRPEStaysHigh() throws {
        #expect(try penalty(recorded(.match, endedHoursAgo: 12)) == 25)
        #expect(try penalty(recorded(.match, endedHoursAgo: 36)) == 15)
        #expect(try penalty(recorded(.match, endedHoursAgo: 60)) == 5)
        #expect(try loadFactor(steady + [recorded(.match, endedHoursAgo: 12)]).rating == .attention)
    }

    /// Spiel ohne Watch: Bezug Anstoß + 105 min; mit/ohne RPE und Dauer.
    @Test func manualMatchesInReadiness() throws {
        let end = Readiness.manualMatchDuration / 3600
        #expect(try penalty(manual(.match, kickoffHoursAgo: 12 + end)) == 25) // ohne RPE: hoch
        #expect(try penalty(manual(.match, kickoffHoursAgo: 12 + end, sessionMinutes: 60, rpe: 4)) == 0) // 240 AU
        #expect(try penalty(manual(.match, kickoffHoursAgo: 12 + end, rpe: 4)) == 25) // RPE ohne Dauer: unbekannt → hoch
        #expect(try penalty(manual(.friendly, kickoffHoursAgo: 12 + end, sessionMinutes: 90)) == 10)
        #expect(try penalty(manual(.friendly, kickoffHoursAgo: 30 + end, sessionMinutes: 90)) == 5)
        #expect(try penalty(manual(.friendly, kickoffHoursAgo: 12 + end, sessionMinutes: 100, rpe: 8)) == 25)
        #expect(try loadFactor(steady + [manual(.friendly, kickoffHoursAgo: 12 + end, sessionMinutes: 90)]).rating != .attention)
    }

    /// Nur Bank (0 min) zählt nie – auch nicht mit hoher RPE.
    @Test func benchNeverCounts() throws {
        let bench = manual(.match, kickoffHoursAgo: 12, sessionMinutes: 100, minutesPlayed: 0, rpe: 9)
        #expect(try loadFactor(steady + [bench]) == loadFactor(steady))
        let recordedBench = recorded(.match, endedHoursAgo: 6)
        var withBench = recordedBench
        withBench.football = ActivitySession.FootballDetails(MatchRecord(date: recordedBench.start, minutesPlayed: 0))
        #expect(try penalty(withBench) == 0)
        #expect(try penalty(recordedBench) == 25)
    }

    /// Ohne Belastungshistorie: nur ein frisches, belastendes Spiel erzeugt den (auffälligen) Faktor.
    @Test func withoutLoadHistory() {
        #expect(readiness([recorded(.friendly, endedHoursAgo: 12)]).factors.first { $0.kind == .load } == nil) // mittel
        let high = readiness([recorded(.friendly, endedHoursAgo: 12, rpe: 8)]).factors.first { $0.kind == .load }
        #expect(high?.rating == .attention)
        #expect(high?.detail.contains("Testspiel vor 12 h") == true)
    }

    /// Mehrere Spiele in 72 h: der größte Abzug zählt (nicht die Summe, nicht zwingend das jüngste Spiel).
    @Test func largestPenaltyCounts() throws {
        let moderateRecent = recorded(.friendly, endedHoursAgo: 5) // −10
        let highOlder = recorded(.match, endedHoursAgo: 30) // −15
        #expect(try loadFactor(steady).score - loadFactor(steady + [moderateRecent, highOlder]).score == 15)
        let factor = try loadFactor(steady + [moderateRecent, highOlder])
        #expect(factor.detail.contains("Spiel vor 30 h"))
        #expect(factor.rating != .attention)
    }
}
