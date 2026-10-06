import Foundation

/// Sprintauswertung einer Einheit gegen die persönliche Sprintbasis (E62). Aufwärmen und Spiel bleiben getrennt (E31):
/// Mit Timeline und Anpfiff zählt als Spiel nur 1. + 2. Halbzeit (ohne Aufwärmen, Halbzeitpause, nach dem Abpfiff);
/// ohne Abpfiff läuft die letzte Hälfte bis zum Workout-Ende. Ohne Timeline: ganze Aufzeichnung, nicht getrennt.
nonisolated struct SprintReport: Equatable {
    let session: ActivitySession
    /// m/s, angezeigte Bestgeschwindigkeit (für den Anteil).
    let best: Double
    /// m/s, persönliche Sprintbasis – daraus die Schwelle; nil = noch keine, dann gilt die Untergrenze.
    let sprintBase: Double?
    let main: SprintSummary
    let warmup: SprintSummary?
    let isSeparated: Bool

    init(session: ActivitySession, samples: [SpeedSample], best: Double, sprintBase: Double?) {
        self.session = session
        self.best = best
        self.sprintBase = sprintBase
        let threshold = SprintThresholds.sprint(best: sprintBase ?? 0)
        guard let play = PlayIntervals(session: session) else {
            main = SprintSummary(analysis: SpeedAnalysis(samples: samples), threshold: threshold)
            warmup = nil
            isSeparated = false
            return
        }
        main = SprintSummary(analysis: SpeedAnalysis(samples: samples, intervals: play.halves), threshold: threshold)
        warmup = play.warmup.map { SprintSummary(analysis: SpeedAnalysis(samples: samples, intervals: [$0]), threshold: threshold) }
        isSeparated = true
    }

    /// Anteil der Höchstgeschwindigkeit dieser Einheit an der persönlichen Bestleistung.
    var shareOfBest: Double? {
        guard best > 0 else { return nil }
        return main.maxSpeed.map { $0 / best }
    }

}

/// Zeiträume einer Einheit aus der Timeline (E31) – eine Definition für Sprints und Heatmap: Spielzeit = 1. + 2. Halbzeit
/// (ohne Aufwärmen, Halbzeitpause und Zeit nach dem Abpfiff); ohne Abpfiff läuft die letzte Hälfte bis zum Workout-Ende.
/// nil ohne Timeline mit Anpfiff – dann gilt die ganze Aufzeichnung, Aufwärmen ist nicht trennbar. Halboffen [Beginn, Ende).
nonisolated struct PlayIntervals: Equatable, Sendable {
    let firstHalf: DateInterval?
    let secondHalf: DateInterval?
    let warmup: DateInterval?

    var halves: [DateInterval] { [firstHalf, secondHalf].compactMap { $0 } }

    init?(session: ActivitySession) {
        guard let timeline = session.timeline, let kickoff = timeline.kickoff else { return nil }
        let matchEnd = timeline.matchEnd ?? session.end ?? .distantFuture
        firstHalf = Self.interval(kickoff, timeline.firstHalfEnd ?? matchEnd)
        secondHalf = timeline.secondHalfStart.flatMap { Self.interval($0, matchEnd) }
        warmup = Self.interval(timeline.warmupStart ?? session.start, kickoff)
    }

    private static func interval(_ start: Date, _ end: Date) -> DateInterval? {
        start < end ? DateInterval(start: start, end: end) : nil
    }
}
