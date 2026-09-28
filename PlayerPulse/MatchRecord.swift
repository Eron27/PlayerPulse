import Foundation
import Observation

/// Ein Spiel als eigener Datensatz – für Spiele ohne Apple Watch (in vielen Ligen nicht erlaubt). Bewusst KEIN HKWorkout.
/// Wurde doch eine Watch getragen, verweist `workoutID` auf das Workout: dann liefert das Workout die Belastung,
/// der Datensatz nur den Kontext (keine Doppelzählung). Alle Felder außer Anstoß sind optional.
nonisolated struct MatchRecord: Codable, Equatable, Identifiable {
    enum Role: String, Codable, CaseIterable {
        case starter, bench

        var title: String {
            switch self {
            case .starter: "Startelf"
            case .bench: "Bank"
            }
        }
    }

    enum Result {
        case win, draw, loss

        var title: String {
            switch self {
            case .win: "Sieg"
            case .draw: "Unentschieden"
            case .loss: "Niederlage"
            }
        }
    }

    /// Feste Kürzel, damit sich Positionen später auswerten lassen (gespeichert als Text).
    static let positions = ["TW", "IV", "RV", "LV", "ZDM", "ZM", "ZOM", "RM", "LM", "ST"]
    static let minutesRange = 0...150
    static let sessionMinutesRange = 1...300
    static let playerStatRange = 0...20
    static let scoreRange = 0...50

    let id: UUID
    /// Anstoß.
    var date: Date
    /// Spiel oder Testspiel (nil = Spiel).
    var type: SessionType?
    var opponent: String?
    /// Freitext, bis das Spielerprofil feste Positionen hat.
    var position: String?
    var minutesPlayed: Int?
    /// Dauer inkl. Aufwärmen – Grundlage der Session-RPE (E6). Fehlt sie, ist das eine Lücke (Einsatzminuten zählen nicht).
    var sessionMinutes: Int?
    var role: Role?
    var goals: Int?
    var assists: Int?
    /// Endstand aus Sicht der eigenen Mannschaft.
    var teamGoals: Int?
    var goalsConceded: Int?
    /// Nur ohne Watch-Workout; mit `workoutID` gilt die RPE im FeedbackStore.
    var rpe: Int?
    var notes: String?
    var workoutID: UUID?

    init(id: UUID = UUID(), date: Date, type: SessionType? = nil, opponent: String? = nil, position: String? = nil, minutesPlayed: Int? = nil,
         sessionMinutes: Int? = nil, role: Role? = nil, goals: Int? = nil, assists: Int? = nil, teamGoals: Int? = nil,
         goalsConceded: Int? = nil, rpe: Int? = nil, notes: String? = nil, workoutID: UUID? = nil) {
        self.id = id
        self.date = date
        self.type = type
        self.opponent = opponent
        self.position = position
        self.minutesPlayed = minutesPlayed
        self.sessionMinutes = sessionMinutes
        self.role = role
        self.goals = goals
        self.assists = assists
        self.teamGoals = teamGoals
        self.goalsConceded = goalsConceded
        self.rpe = rpe
        self.notes = notes
        self.workoutID = workoutID
    }

    private enum CodingKeys: String, CodingKey {
        case id, date, type, opponent, position, minutesPlayed, sessionMinutes, role, goals, assists, teamGoals, goalsConceded, rpe, notes, workoutID
    }

    /// Nur id und Anstoß sind Pflicht; ein kaputtes oder unbekanntes Einzelfeld wird nil statt die Datei unlesbar zu machen.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func optional<T: Decodable>(_ type: T.Type, _ key: CodingKeys) -> T? {
            (try? c.decodeIfPresent(type, forKey: key)) ?? nil
        }
        self.init(
            id: try c.decode(UUID.self, forKey: .id),
            date: try c.decode(Date.self, forKey: .date),
            type: optional(SessionType.self, .type),
            opponent: optional(String.self, .opponent),
            position: optional(String.self, .position),
            minutesPlayed: optional(Int.self, .minutesPlayed),
            sessionMinutes: optional(Int.self, .sessionMinutes),
            role: optional(Role.self, .role),
            goals: optional(Int.self, .goals),
            assists: optional(Int.self, .assists),
            teamGoals: optional(Int.self, .teamGoals),
            goalsConceded: optional(Int.self, .goalsConceded),
            rpe: optional(Int.self, .rpe),
            notes: optional(String.self, .notes),
            workoutID: optional(UUID.self, .workoutID)
        )
    }

    var result: Result? {
        guard let teamGoals, let goalsConceded else { return nil }
        return teamGoals > goalsConceded ? .win : teamGoals == goalsConceded ? .draw : .loss
    }

    /// Unplausible Zahlen → nil, Texte getrimmt (leer → nil). So wird gespeichert.
    var sanitized: MatchRecord {
        func within(_ value: Int?, _ range: ClosedRange<Int>) -> Int? { value.flatMap { range.contains($0) ? $0 : nil } }
        func text(_ value: String?) -> String? {
            value.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.flatMap { $0.isEmpty ? nil : $0 }
        }
        var match = self
        match.type = type == .match || type == .friendly ? type : nil
        match.opponent = text(opponent)
        match.position = text(position)
        match.notes = text(notes)
        match.minutesPlayed = within(minutesPlayed, Self.minutesRange)
        match.sessionMinutes = within(sessionMinutes, Self.sessionMinutesRange)
        match.goals = within(goals, Self.playerStatRange)
        match.assists = within(assists, Self.playerStatRange)
        match.teamGoals = within(teamGoals, Self.scoreRange)
        match.goalsConceded = within(goalsConceded, Self.scoreRange)
        match.rpe = within(rpe, TrainingFeedback.rpeRange)
        return match
    }

    /// Session-RPE nur ohne Watch-Workout (sonst zählt das Workout): RPE × Dauer inkl. Aufwärmen (E6).
    var sessionRPE: LoadEntry? {
        let match = sanitized
        guard match.workoutID == nil, let rpe = match.rpe, let minutes = match.sessionMinutes else { return nil }
        return LoadEntry(date: match.date, load: Double(rpe * minutes), type: match.type ?? .match, metric: .sessionRPE)
    }
}

/// Eigener Spiele-Speicher (nur iPhone schreibt).
@Observable
final class MatchStore {
    static let shared = MatchStore()

    private(set) var matches: [UUID: MatchRecord] = [:]
    @ObservationIgnored private let file: JSONFile
    @ObservationIgnored private var canPersist = true
    @ObservationIgnored private var unsaved = false

    init(fileURL: URL = .applicationSupportDirectory.appending(path: "matches.json")) {
        file = JSONFile(url: fileURL)
        load()
    }

    func save(_ match: MatchRecord) {
        if !canPersist { load() }
        matches[match.id] = match.sanitized
        persist()
    }

    func delete(_ id: UUID) {
        if !canPersist { load() }
        matches[id] = nil
        persist()
    }

    /// Beim Aktivieren: gesperrte Datei nachladen, ungesicherte Änderungen schreiben.
    func flush() {
        guard unsaved || !canPersist else { return }
        load()
        if unsaved { persist() }
    }

    private func persist() {
        unsaved = !(canPersist && file.write(matches.values.sorted { $0.date < $1.date }))
    }

    /// Datei unter den Speicher mischen: Einträge im Speicher sind neuer und gewinnen.
    private func load() {
        switch file.read([MatchRecord].self) {
        case .unreadable:
            canPersist = false
        case .loaded(let stored):
            canPersist = true
            let fromFile = Dictionary(stored.map { ($0.id, $0) }, uniquingKeysWith: { _, last in last })
            matches = fromFile.merging(matches) { _, current in current }
        case .missing, .corrupt:
            canPersist = true
        }
    }
}
