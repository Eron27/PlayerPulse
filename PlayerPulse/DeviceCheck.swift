import CoreLocation
import Foundation

/// Status einer PlayerPulse-Einheit für den ersten echten Watch-Test: Ist alles angekommen, was die Watch aufzeichnet?
/// Nur Anzeige – keine Auswertung, nichts wird verändert.
nonisolated enum DeviceCheck {
    enum Status: Equatable {
        case ok
        /// Fehlt (noch) – bei RPE/Timeline kann die Übertragung auch nur verzögert sein.
        case missing
        /// Wird noch geprüft bzw. berechnet.
        case pending
        /// Für diese Einheit nicht vorgesehen (z. B. Timeline bei Trainings).
        case notNeeded
    }

    struct Line: Equatable {
        let label: String
        let value: String
        let status: Status
    }

    /// Was in der gespeicherten Route steckt.
    struct RouteStats: Equatable {
        let points: Int
        /// Punkte mit GPS-Geschwindigkeit (speed ≥ 0) – Grundlage der Sprintwerte (E33).
        let withSpeed: Int
        /// m, Median der horizontalen Genauigkeit gültiger Punkte.
        let medianAccuracy: Double?

        init(samples: [SpeedSample]) {
            points = samples.count
            withSpeed = samples.filter { $0.speed.isFinite && $0.speed >= 0 }.count
            let accuracies = samples.map(\.horizontalAccuracy).filter { $0.isFinite && $0 >= 0 }.sorted()
            medianAccuracy = accuracies.isEmpty ? nil : accuracies[accuracies.count / 2]
        }

        var speedShare: Double? { points > 0 ? Double(withSpeed) / Double(points) : nil }
    }

    /// Ab diesem Anteil gilt die GPS-Geschwindigkeit als vollständig gespeichert.
    static let completeSpeedShare = 0.9

    /// `route` nil = wird noch gelesen; `routeUnreadable` = Health nicht lesbar (z. B. gesperrt).
    static func lines(session: ActivitySession, rating: TrainingFeedback?, timeline: MatchTimeline?, route: RouteStats?,
                      routeUnreadable: Bool = false, speedEntry: SprintStore.Entry?, speed: SpeedDiagnostics? = nil,
                      positionMax: Double? = nil) -> [Line] {
        var lines = [Line(label: "Workout in Apple Health",
                          value: "ja · \(session.title), \(session.minutes.map { "\(Int($0.rounded())) min" } ?? "Dauer unbekannt")",
                          status: .ok)]
        lines.append(session.heartRate?.load.map { Line(label: "HF-Belastung", value: "\(Int($0.rounded()))", status: .ok) }
                     ?? Line(label: "HF-Belastung", value: "nicht gemessen", status: .missing))
        lines += routeLines(route, unreadable: routeUnreadable)
        lines.append(rating.map {
            Line(label: "RPE synchronisiert",
                 value: "\($0.rpe)/10 · \($0.source == .watch ? "von der Watch" : "am iPhone") · \($0.ratedAt.formatted(date: .omitted, time: .shortened))",
                 status: .ok)
        } ?? Line(label: "RPE synchronisiert", value: "noch nicht angekommen (oder übersprungen)", status: .missing))
        lines.append(timelineLine(session: session, timeline: timeline))
        lines.append(speedLine(speedEntry))
        if let speed, speed.rawCount > 0 { lines += speedLines(speed, positionMax: positionMax) }
        return lines
    }

    /// Warum die Höchstgeschwindigkeit so ausfällt (Bug-Suche bei Abweichungen zu anderen Apps) – nur im Gerätetest.
    static func speedLines(_ speed: SpeedDiagnostics, positionMax: Double? = nil) -> [Line] {
        func kmh(_ value: Double?) -> String { value.map { "\(Format.kmh($0)) km/h" } ?? "–" }
        let reasons = SpeedCleaning.Reason.allCases.compactMap { reason in speed.rejected[reason].map { "\($0)× \(reason.title)" } }
        let highest = speed.highestRejected.map { " · höchster verworfener Wert \(kmh($0.speed)) (\($0.reason.title))" } ?? ""
        return [
            Line(label: "Höchster Rohwert (GPS)", value: "\(kmh(speed.rawMax)) · \(speed.rawCount) Punkte, ungefiltert", status: .notNeeded),
            Line(label: "Höchster plausibler Kandidat", value: "\(kmh(speed.highestCandidate)) · nach Genauigkeit, vor Fahrzeug-/Spitzenregel",
                 status: .notNeeded),
            Line(label: "Validierte Höchstgeschwindigkeit", value: kmh(speed.topSpeed), status: speed.topSpeed == nil ? .missing : .ok),
            Line(label: "Verworfen", value: (reasons.isEmpty ? "nichts" : reasons.joined(separator: ", ")) + highest, status: .notNeeded),
            Line(label: "Aus Positionsabständen (Vergleich)", value: kmh(positionMax) + " · ungefiltert, enthält GPS-Rauschen", status: .notNeeded),
        ] + speed.topRaw.enumerated().map { index, point in
            func neighbour(_ other: SpeedSample?, _ word: String) -> String {
                other.map { "\(word) \(kmh($0.speed)) (\(abs($0.date.timeIntervalSince(point.sample.date)).formatted(.number.precision(.fractionLength(1)))) s)" } ?? "\(word) –"
            }
            let accuracy = point.sample.speedAccuracy.map { "±\($0.formatted(.number.precision(.fractionLength(1)))) m/s, " } ?? ""
            return Line(label: "Rohpunkt \(index + 1)",
                        value: "\(kmh(point.sample.speed)) (\(accuracy)±\(Int(point.sample.horizontalAccuracy.rounded())) m) · "
                            + "\(neighbour(point.previous, "davor")) · \(neighbour(point.next, "danach")) · "
                            + (point.reason.map { "verworfen: \($0.title)" } ?? "zählt"),
                        status: .notNeeded)
        }
    }

    /// Höchste Geschwindigkeit aus Positionsabständen aufeinanderfolgender Punkte (≤ 2,5 s) – nur Vergleich mit anderen Apps,
    /// nie für Sprintwerte (E33: 1-Hz-Positionsrauschen).
    static func positionMaxSpeed(_ locations: [CLLocation]) -> Double? {
        let sorted = locations.filter { $0.horizontalAccuracy >= 0 }.sorted { $0.timestamp < $1.timestamp }
        return zip(sorted, sorted.dropFirst()).compactMap { a, b in
            let gap = b.timestamp.timeIntervalSince(a.timestamp)
            return gap > 0 && gap <= SpeedCleaning.maxGap ? b.distance(from: a) / gap : nil
        }.max()
    }

    /// Als Text zum Kopieren (z. B. für eine Fehlermeldung).
    static func report(title: String, lines: [Line]) -> String {
        ([title] + lines.map { "\(symbol($0.status)) \($0.label): \($0.value)" }).joined(separator: "\n")
    }

    static func symbol(_ status: Status) -> String {
        switch status {
        case .ok: "✓"
        case .missing: "✗"
        case .pending: "…"
        case .notNeeded: "–"
        }
    }

    private static func routeLines(_ route: RouteStats?, unreadable: Bool) -> [Line] {
        guard let route else {
            return [Line(label: "Route gespeichert", value: unreadable ? "nicht lesbar (iPhone entsperren)" : "wird geprüft …",
                         status: unreadable ? .missing : .pending)]
        }
        guard route.points > 0 else {
            return [Line(label: "Route gespeichert", value: "keine Route (GPS-Berechtigung auf der Watch?)", status: .missing)]
        }
        let accuracy = route.medianAccuracy.map { " · Genauigkeit ~\(Int($0.rounded())) m" } ?? ""
        let share = route.speedShare ?? 0
        let speed: Line = switch share {
        case completeSpeedShare...: Line(label: "GPS-Geschwindigkeit", value: "in \(Int((share * 100).rounded())) % der Punkte", status: .ok)
        case 0: Line(label: "GPS-Geschwindigkeit", value: "nicht in der Route gespeichert – keine Sprintwerte möglich", status: .missing)
        default: Line(label: "GPS-Geschwindigkeit", value: "nur in \(Int((share * 100).rounded())) % der Punkte", status: .missing)
        }
        return [Line(label: "Route gespeichert", value: "ja · \(route.points) Punkte\(accuracy)", status: .ok), speed]
    }

    private static func timelineLine(session: ActivitySession, timeline: MatchTimeline?) -> Line {
        guard session.kind.isMatch else { return Line(label: "Timeline", value: "nur bei Spielen", status: .notNeeded) }
        guard let timeline else { return Line(label: "Timeline", value: "noch nicht angekommen", status: .missing) }
        let kinds = timeline.cleanedEvents.map { title($0.kind) }.joined(separator: ", ")
        return Line(label: "Timeline", value: "angekommen · \(kinds.isEmpty ? "keine gültigen Zeitpunkte" : kinds)"
                    + (timeline.isComplete ? "" : " · unvollständig"), status: timeline.isComplete ? .ok : .missing)
    }

    private static func speedLine(_ entry: SprintStore.Entry?) -> Line {
        guard let entry else { return Line(label: "Sprint-Auswertung", value: "noch nicht berechnet", status: .pending) }
        return entry.maxSpeed.map {
            Line(label: "Sprint-Auswertung", value: "max \(($0 * 3.6).formatted(.number.precision(.fractionLength(1)))) km/h", status: .ok)
        } ?? Line(label: "Sprint-Auswertung", value: "keine GPS-Geschwindigkeit", status: .missing)
    }

    static func title(_ kind: MatchTimeline.Event.Kind) -> String {
        switch kind {
        case .warmupStart: "Aufwärmen"
        case .matchStart: "Anpfiff"
        case .firstHalfEnd: "Halbzeit"
        case .secondHalfStart: "2. Halbzeit"
        case .matchEnd: "Abpfiff"
        case .pause: "Pause"
        case .custom: "Ereignis"
        }
    }
}
