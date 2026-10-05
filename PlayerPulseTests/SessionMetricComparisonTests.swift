import Foundation
import Testing
@testable import PlayerPulse

// Phase 12.4: Kennzahlen-Vergleich zweier Einheiten – nur Zeilen, die beide haben; Belastung nie gemischt.

private let day = Date(timeIntervalSinceReferenceDate: 812_600_000)

private func session(minutes: Double?, km: Double? = nil, hr: ActivitySession.HeartRate? = nil, rpe: Int? = nil) -> ActivitySession {
    ActivitySession(id: UUID(), source: .playerPulse, kind: .teamTraining, start: day, duration: minutes.map { $0 * 60 }, title: "Training",
                    isIndoor: false, distance: km.map { $0 * 1000 }, energy: nil, heartRate: hr, hasRoute: nil,
                    rating: rpe.map { ActivitySession.Rating(rpe: $0, source: .watch) }, football: nil, workoutID: UUID(), matchID: nil,
                    timeline: nil)
}

struct SessionMetricComparisonTests {
    @Test func onlyRowsBothSessionsHave() {
        let a = session(minutes: 60, km: 5, hr: .init(average: 150, max: 180, load: 200))
        let b = session(minutes: 75, km: nil, hr: .init(average: 145, max: 178, load: 260))
        let rows = SessionMetricComparison(a, b).rows
        #expect(rows.map(\.title) == ["Dauer", "Ø HF", "HF-Belastung"]) // keine Distanz, keine Geschwindigkeit
        #expect(rows[0].difference == "+15 min")
        #expect(rows[1].difference == "−5 bpm")
        #expect(rows[2].difference == "+60")
    }

    /// Session-RPE nur, wenn beide bewertet sind – sonst HF-Belastung; nie eine RPE gegen eine HF-Zahl.
    @Test func loadUsesOneMetricOnly() {
        let rated = session(minutes: 60, hr: .init(average: 150, max: 180, load: 200), rpe: 6)
        let ratedToo = session(minutes: 60, hr: .init(average: 150, max: 180, load: 220), rpe: 7)
        let unrated = session(minutes: 60, hr: .init(average: 150, max: 180, load: 210))
        #expect(SessionMetricComparison(rated, ratedToo).rows.map(\.title).contains("Session-RPE"))
        #expect(!SessionMetricComparison(rated, ratedToo).rows.map(\.title).contains("HF-Belastung"))
        let mixed = SessionMetricComparison(rated, unrated).rows.map(\.title)
        #expect(mixed.contains("HF-Belastung") && !mixed.contains("Session-RPE"))
    }

    @Test func speedOnlyWithBothValues() {
        let a = session(minutes: 60), b = session(minutes: 60)
        #expect(SessionMetricComparison(a, b, speeds: { $0.id == a.id ? 7.5 : nil }).rows.map(\.title) == ["Dauer"])
        let rows = SessionMetricComparison(a, b, speeds: { $0.id == a.id ? 7.5 : 8.0 }).rows
        #expect(rows.last?.title == "Höchstgeschwindigkeit")
        #expect(rows.last?.difference == "+1,8 km/h")
        #expect(rows.first?.difference == "±0 min")
    }

    @Test func nothingInCommonNoRows() {
        #expect(SessionMetricComparison(session(minutes: nil), session(minutes: nil)).rows.isEmpty)
    }
}
