import Foundation

/// Sprintauswertung einer Einheit gegen die persönliche Bestgeschwindigkeit. Aufwärmen und Spiel bleiben getrennt (E31):
/// Mit Timeline und Anpfiff zählt als Spiel nur 1. + 2. Halbzeit (ohne Aufwärmen, Halbzeitpause, nach dem Abpfiff);
/// ohne Abpfiff läuft die letzte Hälfte bis zum Workout-Ende. Ohne Timeline: ganze Aufzeichnung, nicht getrennt.
nonisolated struct SprintReport: Equatable {
    let session: ActivitySession
    let best: Double
    let main: SprintSummary
    let warmup: SprintSummary?
    let isSeparated: Bool

    init(session: ActivitySession, samples: [SpeedSample], best: Double) {
        self.session = session
        self.best = best
        let threshold = SprintThresholds.sprint(best: best)
        let end = session.end ?? .distantFuture
        guard let timeline = session.timeline, let kickoff = timeline.kickoff else {
            main = SprintSummary(analysis: SpeedAnalysis(samples: samples), threshold: threshold)
            warmup = nil
            isSeparated = false
            return
        }
        let matchEnd = timeline.matchEnd ?? end
        var halves = [Self.interval(kickoff, timeline.firstHalfEnd ?? matchEnd)]
        if let secondHalfStart = timeline.secondHalfStart { halves.append(Self.interval(secondHalfStart, matchEnd)) }
        main = SprintSummary(analysis: SpeedAnalysis(samples: samples, intervals: halves.compactMap { $0 }), threshold: threshold)
        let warmupInterval = Self.interval(timeline.warmupStart ?? session.start, kickoff)
        warmup = warmupInterval.map { SprintSummary(analysis: SpeedAnalysis(samples: samples, intervals: [$0]), threshold: threshold) }
        isSeparated = true
    }

    /// Anteil der Höchstgeschwindigkeit dieser Einheit an der persönlichen Bestleistung.
    var shareOfBest: Double? {
        guard best > 0 else { return nil }
        return main.maxSpeed.map { $0 / best }
    }

    private static func interval(_ start: Date, _ end: Date) -> DateInterval? {
        start < end ? DateInterval(start: start, end: end) : nil
    }
}
