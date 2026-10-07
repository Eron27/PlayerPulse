import Foundation

/// Zeitpunkte eines Spiels (E30/E31): Aufwärmbeginn, Anpfiff, Halbzeit, 2. Halbzeit, Abpfiff, Pausen. Eigener PlayerPulse-Datensatz – nie
/// HealthKit-Metadaten –, verbunden mit der Einheit über ihre ID (Workout-UUID bzw. Spiel-Datensatz), wie die RPE.
/// Grundlage für spätere Analysen pro Halbzeit; die Belastung ändert sie nicht.
nonisolated struct MatchTimeline: Codable, Equatable, Identifiable {
    struct Event: Codable, Equatable, Identifiable {
        /// Rohwerte nie ändern, neue nur anhängen (später z. B. Wechsel, Tor, Karte, Verletzung, Unterbrechung).
        enum Kind: String, CaseIterable {
            case matchStart, firstHalfEnd, secondHalfStart, matchEnd, pause, custom
            /// Workout-Start eines Spiels (E31, ab Phase 5.7.1). Ältere Timelines beginnen direkt mit `matchStart`.
            case warmupStart
        }

        enum Source: String, Codable {
            case watch, phone, manual
        }

        let id: UUID
        let date: Date
        /// Gespeicherte Art – auch eine unbekannte einer neueren Version bleibt so erhalten und wird unverändert zurückgeschrieben.
        let rawKind: String
        let source: Source
        let note: String?

        var kind: Kind { Kind(rawValue: rawKind) ?? .custom }

        init(id: UUID = UUID(), date: Date, kind: Kind, source: Source, note: String? = nil) {
            self.id = id
            self.date = date
            rawKind = kind.rawValue
            self.source = source
            self.note = note
        }

        private enum CodingKeys: String, CodingKey {
            case id, date, kind, source, note
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            id = try c.decode(UUID.self, forKey: .id)
            date = try c.decode(Date.self, forKey: .date)
            rawKind = try c.decode(String.self, forKey: .kind)
            source = (try? c.decode(Source.self, forKey: .source)) ?? .manual
            note = (try? c.decodeIfPresent(String.self, forKey: .note)) ?? nil
        }

        func encode(to encoder: Encoder) throws {
            var c = encoder.container(keyedBy: CodingKeys.self)
            try c.encode(id, forKey: .id)
            try c.encode(date, forKey: .date)
            try c.encode(rawKind, forKey: .kind)
            try c.encode(source, forKey: .source)
            try c.encodeIfPresent(note, forKey: .note)
        }
    }

    private static let userInfoKey = "matchTimeline"

    let id: UUID
    /// ID der Einheit: HKWorkout-UUID (ActivitySession.id) bzw. MatchRecord-ID bei Spielen ohne Uhr.
    let activitySessionID: UUID
    /// Rohdaten so, wie sie erfasst wurden – nie gekürzt. Auswertungen nutzen `cleanedEvents`.
    var events: [Event]
    /// Bei Konflikten gewinnt die neuere Fassung (wie bei der RPE, E10).
    var updatedAt: Date

    init(id: UUID = UUID(), activitySessionID: UUID, events: [Event], updatedAt: Date = .now) {
        self.id = id
        self.activitySessionID = activitySessionID
        self.events = events
        self.updatedAt = updatedAt
    }

    private enum CodingKeys: String, CodingKey {
        case id, activitySessionID, events, updatedAt
    }

    /// Ein unlesbares Einzelereignis fällt weg – nicht die ganze Timeline.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        activitySessionID = try c.decode(UUID.self, forKey: .activitySessionID)
        events = (try? c.decode([Lossy<Event>].self, forKey: .events))?.compactMap(\.value) ?? []
        updatedAt = (try? c.decode(Date.self, forKey: .updatedAt)) ?? .distantPast
    }

    /// Transport Watch → iPhone per WatchConnectivity (nur Property-List-Typen).
    var userInfo: [String: Any] {
        [Self.userInfoKey: (try? JSONEncoder().encode(self)) ?? Data()]
    }

    init?(userInfo: [String: Any]) {
        guard let data = userInfo[Self.userInfoKey] as? Data,
              let timeline = try? JSONDecoder().decode(Self.self, from: data) else { return nil }
        self = timeline
    }
}

/// Liest ein Array-Element tolerant: unlesbar → nil statt Fehler für das ganze Array (Timeline, Profil).
nonisolated struct Lossy<Value: Decodable>: Decodable {
    let value: Value?

    init(from decoder: Decoder) throws {
        value = try? Value(from: decoder)
    }
}

nonisolated extension MatchTimeline {
    enum Phase: Equatable {
        case notStarted, warmup, firstHalf, halftime, secondHalf, ended
    }

    /// Bereinigte Sicht auf die Rohdaten: nach Zeit sortiert, jedes Ereignis einmal; (Aufwärmen →) Anpfiff → Halbzeit →
    /// 2. Halbzeit → Abpfiff nur in dieser Reihenfolge und je das erste (Doppeltipp, falsche Reihenfolge fallen heraus);
    /// Pausen und Notizen nur zwischen Anpfiff und Abpfiff. Ein Abbruch in der Halbzeit ist gültig; ohne Aufwärmbeginn
    /// (Timelines vor 5.7.1) beginnt die Timeline mit dem Anpfiff. Die Rohdaten bleiben unverändert.
    var cleanedEvents: [Event] {
        var seen = Set<UUID>()
        var phase = Phase.notStarted
        var result: [Event] = []
        // Gleicher Zeitpunkt: Spielablauf vor UUID – eine Pause genau beim Anpfiff zählt, ein Abpfiff kommt zuletzt.
        let order: [Event.Kind] = [.warmupStart, .matchStart, .firstHalfEnd, .secondHalfStart, .pause, .custom, .matchEnd]
        let sorted = events.sorted {
            ($0.date, order.firstIndex(of: $0.kind)!, $0.id.uuidString) < ($1.date, order.firstIndex(of: $1.kind)!, $1.id.uuidString)
        }
        for event in sorted where seen.insert(event.id).inserted {
            let next: Phase? = switch (event.kind, phase) {
            case (.warmupStart, .notStarted): .warmup
            case (.matchStart, .notStarted), (.matchStart, .warmup): .firstHalf
            case (.firstHalfEnd, .firstHalf): .halftime
            case (.secondHalfStart, .halftime): .secondHalf
            case (.matchEnd, .firstHalf), (.matchEnd, .halftime), (.matchEnd, .secondHalf): .ended
            case (.pause, .firstHalf), (.pause, .halftime), (.pause, .secondHalf),
                 (.custom, .firstHalf), (.custom, .halftime), (.custom, .secondHalf): phase
            default: nil
            }
            guard let next else { continue }
            result.append(event)
            phase = next
        }
        return result
    }

    var warmupStart: Date? { date(of: .warmupStart) }
    var kickoff: Date? { date(of: .matchStart) }
    var firstHalfEnd: Date? { date(of: .firstHalfEnd) }
    var secondHalfStart: Date? { date(of: .secondHalfStart) }
    var matchEnd: Date? { date(of: .matchEnd) }

    /// Anpfiff und Abpfiff erfasst – sonst abgebrochen bzw. unvollständig (nichts wird ergänzt).
    var isComplete: Bool { kickoff != nil && matchEnd != nil }

    /// Aufwärmbeginn bis Anpfiff; nil ohne beides. Zählt zur Einheit (Session-RPE, E6), nicht zur Spielzeit.
    var warmupDuration: TimeInterval? {
        guard let warmupStart, let kickoff else { return nil }
        return kickoff.timeIntervalSince(warmupStart)
    }

    func phase(at date: Date) -> Phase {
        cleanedEvents.filter { $0.date <= date }.reduce(Phase.notStarted) { phase, event in
            switch event.kind {
            case .warmupStart: .warmup
            case .matchStart: .firstHalf
            case .firstHalfEnd: .halftime
            case .secondHalfStart: .secondHalf
            case .matchEnd: .ended
            case .pause, .custom: phase
            }
        }
    }

    /// Nettospielzeit bis `date`: ohne Halbzeitpause, nach dem Abpfiff eingefroren; nil vor dem Anpfiff.
    /// Pausen sind nur Markierungen – die Spieluhr läuft im Fußball weiter.
    func playTime(at date: Date) -> TimeInterval? {
        guard let kickoff, date >= kickoff else { return nil }
        let end = min(date, matchEnd ?? date)
        guard let firstHalfEnd, end >= firstHalfEnd else { return end.timeIntervalSince(kickoff) }
        let firstHalf = firstHalfEnd.timeIntervalSince(kickoff)
        guard let secondHalfStart, end >= secondHalfStart else { return firstHalf }
        return firstHalf + end.timeIntervalSince(secondHalfStart)
    }

    /// Spielminute wie im Fußball aufgerundet (44:10 → 45'), Anpfiff = 0'.
    func minute(of event: Event) -> Int? {
        playTime(at: event.date).map { Int(($0 / 60).rounded(.up)) }
    }

    /// Anzeige ohne Analyse: „Aufwärmen 25 min“, „45' Halbzeit (Pause 15 min)“, „62' Pause“, „90' Abpfiff“;
    /// ohne Anpfiff „Anpfiff nicht erfasst“, bei Abbruch „Abpfiff nicht erfasst“.
    var displayEntries: [String] {
        let cleaned = cleanedEvents
        guard !cleaned.isEmpty else { return [] }
        guard kickoff != nil else { return [String(localized: "Anpfiff nicht erfasst")] }
        // Korrigiert (E59): dezent vermerken, damit die Timeline nachvollziehbar bleibt.
        var entries = warmupAssignedToFirstHalf ? ["\(Self.warmupAssignedNote) (korrigiert)"] : []
        entries += warmupDuration.map { Int(($0 / 60).rounded()) }.flatMap { $0 > 0 ? [String(localized: "Aufwärmen \($0) min")] : nil } ?? []
        entries += cleaned.compactMap { event in
            guard let minute = minute(of: event) else { return nil }
            return switch event.kind {
            case .warmupStart, .matchStart, .secondHalfStart: nil
            case .firstHalfEnd:
                String(localized: "\(minute)' Halbzeit") + (secondHalfStart.map { String(localized: " (Pause \(Int(($0.timeIntervalSince(event.date) / 60).rounded())) min)") } ?? "")
            case .matchEnd: String(localized: "\(minute)' Abpfiff")
            case .pause: String(localized: "\(minute)' Pause")
            case .custom: "\(minute)' \(event.note ?? String(localized: "Ereignis"))"
            }
        }
        if matchEnd == nil { entries.append(String(localized: "Abpfiff nicht erfasst")) }
        return entries
    }

    private func date(of kind: Event.Kind) -> Date? {
        cleanedEvents.first { $0.kind == kind }?.date
    }
}

// MARK: - Start und Korrektur (Hotfix nach 12.9, E59)

nonisolated extension MatchTimeline {
    /// Timeline beim Start einer Einheit auf der Watch: Spiel beginnt mit dem Aufwärmen (E31), **Testspiel ohne
    /// Aufwärmen** – der Workout-Start ist der Anpfiff, die 1. Halbzeit läuft sofort. Andere Arten: keine Timeline.
    static func started(type: SessionType, at start: Date) -> MatchTimeline? {
        let first: Event.Kind? = switch type {
        case .match: .warmupStart
        case .friendly: .matchStart
        case .training, .individual: nil
        }
        return first.map { MatchTimeline(activitySessionID: UUID(), events: [Event(date: start, kind: $0, source: .watch)]) }
    }

    /// Kennzeichen der Korrektur „Aufwärmen gehört zur 1. Halbzeit“ – steht als Notiz am ergänzten Anpfiff.
    static let warmupAssignedNote = "Aufwärmen der 1. Halbzeit zugeordnet"

    /// Ein aufgezeichnetes Aufwärmen, das noch nicht zugeordnet ist (alte Testspiele vor E59, versehentliches Aufwärmen).
    var canAssignWarmupToFirstHalf: Bool {
        guard let warmupStart, !warmupAssignedToFirstHalf else { return false }
        return kickoff.map { $0 > warmupStart } ?? true
    }

    /// Die Korrektur ist gesetzt.
    var warmupAssignedToFirstHalf: Bool {
        events.contains { $0.kind == .matchStart && $0.source == .phone && $0.note == Self.warmupAssignedNote }
    }

    /// Korrektur: Die Zeit des Aufwärmens zählt zur 1. Halbzeit. Nur ein zusätzlicher Anpfiff zum Aufwärmbeginn wird
    /// angehängt – kein Ereignis gelöscht oder verschoben, der ursprüngliche Anpfiff bleibt in den Rohdaten (die bereinigte
    /// Sicht überspringt ihn, weil die 1. Halbzeit dann schon läuft). Mehrfach angewendet: keine Änderung.
    func assigningWarmupToFirstHalf(at now: Date = .now) -> MatchTimeline {
        guard canAssignWarmupToFirstHalf, let warmupStart else { return self }
        var corrected = self
        corrected.events.append(Event(date: warmupStart, kind: .matchStart, source: .phone, note: Self.warmupAssignedNote))
        corrected.updatedAt = max(now, updatedAt)
        return corrected
    }

    /// Korrektur zurücknehmen: nur der ergänzte Anpfiff fällt weg – der Originalzustand ist wieder da.
    func undoingWarmupAssignment(at now: Date = .now) -> MatchTimeline {
        guard warmupAssignedToFirstHalf else { return self }
        var original = self
        original.events.removeAll { $0.kind == .matchStart && $0.source == .phone && $0.note == Self.warmupAssignedNote }
        original.updatedAt = max(now, updatedAt)
        return original
    }

    /// Ein Abschnitt der Einheit zur Anzeige im Editor.
    struct Segment: Equatable {
        /// Art statt Text (Phase 12.11): Erkennung unabhängig von der Sprache.
        enum Kind: Equatable, Sendable {
            case warmup, firstHalf, halftime, secondHalf

            var title: String {
                switch self {
                case .warmup: String(localized: "Aufwärmen")
                case .firstHalf: String(localized: "1. Halbzeit")
                case .halftime: String(localized: "Halbzeitpause")
                case .secondHalf: String(localized: "2. Halbzeit")
                }
            }

            var isHalf: Bool { self == .firstHalf || self == .secondHalf }
        }

        let kind: Kind
        let start: Date
        let end: Date

        var title: String { kind.title }
    }

    /// Abschnitte aus der bereinigten Sicht: Aufwärmen, 1. Halbzeit, Halbzeitpause, 2. Halbzeit – je nur, wenn vorhanden.
    /// `end` = Ende der Einheit (gilt ohne Abpfiff).
    func segments(end: Date) -> [Segment] {
        let finish = matchEnd ?? end
        var result: [Segment] = []
        if let warmupStart, warmupStart < (kickoff ?? finish) {
            result.append(Segment(kind: .warmup, start: warmupStart, end: kickoff ?? finish))
        }
        if let kickoff {
            result.append(Segment(kind: .firstHalf, start: kickoff, end: firstHalfEnd ?? finish))
            if let firstHalfEnd {
                result.append(Segment(kind: .halftime, start: firstHalfEnd, end: secondHalfStart ?? finish))
                if let secondHalfStart { result.append(Segment(kind: .secondHalf, start: secondHalfStart, end: finish)) }
            }
        }
        return result.filter { $0.end > $0.start }
    }
}
