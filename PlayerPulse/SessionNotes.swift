import Observation
import SwiftUI

/// Schwerpunkt einer Einheit (Phase 9.9, E43). Rohwerte gespeichert – nie umbenennen, nur anhängen.
nonisolated enum SessionTag: String, Codable, CaseIterable, Sendable {
    case technique, tactics, endurance, recovery, individual, team

    var title: String {
        switch self {
        case .technique: String(localized: "Technik")
        case .tactics: String(localized: "Taktik")
        case .endurance: String(localized: "Ausdauer")
        case .recovery: String(localized: "Regeneration")
        case .individual: String(localized: "Individuell")
        case .team: String(localized: "Mannschaftstraining")
        }
    }
}

/// Eigene Angaben zu einer Einheit – ergänzen, nie überschreiben: Health-Werte (Dauer, HF, Route) bleiben unberührt.
/// Schlüssel = `ActivitySession.id`. RPE steht weiter im FeedbackStore, Spieldaten im MatchRecord, der Platz im PitchStore.
nonisolated struct SessionNote: Codable, Equatable, Sendable {
    /// Korrektur der Art – nur zwischen Mannschaftstraining und Individuell: Das ändert nur die Aufteilung der Belastung,
    /// nicht Spiel-Logik, Sprints oder Tagesform (E43). Spiele korrigiert man über die Spieldaten.
    enum Kind: String, Codable, CaseIterable, Sendable {
        case teamTraining, individual

        var activityKind: ActivitySession.Kind {
            switch self {
            case .teamTraining: .teamTraining
            case .individual: .individual
            }
        }
    }

    static let maxNoteLength = 2000

    let sessionID: UUID
    var note: String?
    /// Kürzel aus `MatchRecord.positions` – für Trainings (Spiele: Position im Spiel-Datensatz).
    var position: String?
    var tags: [SessionTag] = []
    var kind: Kind?
    var updatedAt = Date.now

    var isEmpty: Bool { (note ?? "").isEmpty && position == nil && tags.isEmpty && kind == nil }

    /// Leere Texte → nil, Notiz begrenzt, unbekannte Position verworfen, Tags je einmal in fester Reihenfolge.
    func sanitized() -> SessionNote {
        var note = self
        let text = (self.note ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        note.note = text.isEmpty ? nil : String(text.prefix(Self.maxNoteLength))
        note.position = position.flatMap { MatchRecord.positions.contains($0) ? $0 : nil }
        note.tags = SessionTag.allCases.filter(tags.contains)
        return note
    }
}

nonisolated extension SessionNote {
    init(sessionID: UUID) {
        self.sessionID = sessionID
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func optional<T: Decodable>(_ type: T.Type, _ key: CodingKeys) -> T? { (try? c.decodeIfPresent(type, forKey: key)) ?? nil }
        self.init(sessionID: try c.decode(UUID.self, forKey: .sessionID), note: optional(String.self, .note),
                  position: optional(String.self, .position),
                  tags: optional([Lossy<SessionTag>].self, .tags)?.compactMap(\.value) ?? [],
                  kind: optional(Kind.self, .kind), updatedAt: optional(Date.self, .updatedAt) ?? .distantPast)
    }
}

nonisolated extension ActivitySession {
    /// Eigene Angaben anwenden: nur die erlaubte Art-Korrektur (Mannschaftstraining ↔ Individuell), Titel passend.
    func applying(_ note: SessionNote?) -> ActivitySession {
        guard let target = note?.kind?.activityKind, kind == .teamTraining || kind == .individual, kind != target else { return self }
        var session = self
        if source == .playerPulse { session.title = target.sessionType.title }
        session.kind = target
        return session
    }
}

/// `sessionNotes.json` über JSONFile: fehlt → leer, unlesbar → nie überschreiben, kaputt → beiseitelegen.
@Observable
final class SessionNoteStore {
    static let shared = SessionNoteStore()

    private(set) var notes: [UUID: SessionNote] = [:]
    @ObservationIgnored private var deleted: Set<UUID> = []
    @ObservationIgnored private let file: JSONFile
    @ObservationIgnored private var canPersist = true
    @ObservationIgnored private var unsaved = false

    init(fileURL: URL = .applicationSupportDirectory.appending(path: "sessionNotes.json")) {
        file = JSONFile(url: fileURL)
        load()
    }

    /// Leere Angaben löschen den Eintrag.
    func save(_ note: SessionNote) {
        if !canPersist { load() }
        var cleaned = note.sanitized()
        cleaned.updatedAt = .now
        if cleaned.isEmpty {
            notes[note.sessionID] = nil
            deleted.insert(note.sessionID)
        } else {
            notes[note.sessionID] = cleaned
            deleted.remove(note.sessionID)
        }
        persist()
    }

    func flush() {
        guard unsaved || !canPersist else { return }
        load()
        if unsaved { persist() }
    }

    private func persist() {
        unsaved = !(canPersist && file.write(notes.values.sorted { $0.sessionID.uuidString < $1.sessionID.uuidString }))
    }

    /// Datei unter den Speicher mischen: Speicher gewinnt, in dieser Sitzung gelöschte bleiben weg.
    private func load() {
        switch file.read([Lossy<SessionNote>].self) {
        case .unreadable:
            canPersist = false
        case .loaded(let stored):
            canPersist = true
            let fromFile = Dictionary(stored.compactMap(\.value).map { $0.sanitized() }.filter { !deleted.contains($0.sessionID) }.map { ($0.sessionID, $0) },
                                      uniquingKeysWith: { _, last in last })
            notes = fromFile.merging(notes) { _, current in current }
        case .missing, .corrupt:
            canPersist = true
        }
    }
}

/// Einheit ergänzen: RPE, Art, Schwerpunkt, Position, Platz, Notiz – gespeichert erst mit „Speichern“.
struct SessionEditForm: View {
    let session: ActivitySession
    @State private var note: SessionNote
    @State private var rpe: Int?
    @State private var pitchID: UUID?
    @State private var editingMatch: MatchRecord?
    /// Abschnitts-Korrektur (E59) – erst mit „Speichern“ übernommen.
    @State private var timeline: MatchTimeline?
    @Environment(\.dismiss) private var dismiss

    init(session: ActivitySession) {
        self.session = session
        _note = State(initialValue: SessionNoteStore.shared.notes[session.id] ?? SessionNote(sessionID: session.id))
        _rpe = State(initialValue: session.rating?.rpe)
        _pitchID = State(initialValue: PitchStore.shared.assignments[session.id]?.pitchID)
        _timeline = State(initialValue: session.timeline)
    }

    var body: some View {
        NavigationStack {
            Form {
                if session.kind.isFootball {
                    Section {
                        Picker("RPE", selection: $rpe) {
                            // Bewertungen lassen sich ändern, nicht löschen (RPE-Datensatz bleibt schlank, E10).
                            if session.rating == nil { Text("–").tag(Int?.none) }
                            ForEach(TrainingFeedback.rpeRange.reversed(), id: \.self) { Text(Self.rpeTitle($0)).tag(Int?.some($0)) }
                        }
                    } header: {
                        Text("Eigene Einschätzung")
                    } footer: {
                        Text("Wie anstrengend war die ganze Einheit? 1 sehr leicht … 10 maximal. Session-RPE = RPE × Minuten.")
                    }
                }
                if let timeline {
                    segmentsSection(timeline)
                }
                if session.kind.isMatch {
                    Section {
                        Button("Spieldaten bearbeiten", systemImage: "soccerball") { editingMatch = matchRecord }
                    } footer: {
                        Text("Gegner, Ergebnis, Einsatzminuten und Position stehen im Spiel-Datensatz.")
                    }
                } else if session.kind == .teamTraining || session.kind == .individual || note.kind != nil {
                    Section {
                        Picker("Art", selection: $note.kind) {
                            Text("wie aufgezeichnet").tag(SessionNote.Kind?.none)
                            Text(SessionType.training.title).tag(SessionNote.Kind?.some(.teamTraining))
                            Text(SessionType.individual.title).tag(SessionNote.Kind?.some(.individual))
                        }
                        Picker("Position", selection: $note.position) {
                            Text("–").tag(String?.none)
                            ForEach(MatchRecord.positions, id: \.self) { code in
                                Text(PlayerProfile.positionTitles[code].map { "\(code) · \($0)" } ?? code).tag(String?.some(code))
                            }
                        }
                    } header: {
                        Text("Einheit")
                    } footer: {
                        Text("Die Art ändert nur die Aufteilung der Belastung (Mannschaftstraining/Individuell). Messwerte aus Apple Health bleiben unverändert.")
                    }
                }
                Section("Schwerpunkt") {
                    ForEach(SessionTag.allCases, id: \.self) { tag in
                        Toggle(tag.title, isOn: Binding(
                            get: { note.tags.contains(tag) },
                            set: { isOn in
                                note.tags.removeAll { $0 == tag }
                                if isOn { note.tags.append(tag) }
                            }
                        ))
                    }
                }
                if session.kind.isFootball, !PitchStore.shared.pitches.isEmpty {
                    Section {
                        Picker("Platz", selection: $pitchID) {
                            Text("–").tag(UUID?.none)
                            ForEach(PitchStore.shared.pitches) { Text($0.name.isEmpty ? String(localized: "Spielfeld") : $0.name).tag(UUID?.some($0.id)) }
                        }
                    } footer: {
                        Text("Neue Spielfelder legst du in der Heatmap der Einheit an.")
                    }
                }
                Section("Notiz") {
                    TextField("z. B. Übungen, Wetter, Untergrund", text: Binding(get: { note.note ?? "" }, set: { note.note = $0 }), axis: .vertical)
                        .lineLimit(3...8)
                }
            }
            .navigationTitle("Einheit ergänzen")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Abbrechen") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Speichern") { save() } }
            }
            .sheet(item: $editingMatch) { MatchForm(match: $0) }
        }
    }

    /// Spiel-Datensatz dieser Einheit; ohne einen neuer, mit der Aufzeichnung verknüpft.
    private var matchRecord: MatchRecord {
        session.matchID.flatMap { MatchStore.shared.matches[$0] }
            ?? MatchRecord(date: session.start, type: session.kind == .friendly ? .friendly : nil,
                           position: ProfileStore.shared.profile?.preferredPosition, workoutID: session.workoutID)
    }

    private func save() {
        // Kurze Bestätigung beim Speichern (Phase 12.11) – der Moment, in dem etwas festgehalten wird.
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        SessionNoteStore.shared.save(note)
        if session.kind.isFootball, rpe != session.rating?.rpe {
            if let rpe {
                Self.rate(session, rpe)
            }
        }
        if pitchID != PitchStore.shared.assignments[session.id]?.pitchID {
            PitchStore.shared.assign(session.id, to: pitchID)
        }
        // Nur die Zuordnung der Abschnitte – Workout, GPS, HF und Zeitstempel bleiben unberührt (E59).
        if let timeline, timeline != session.timeline {
            MatchTimelineStore.shared.save(timeline)
        }
        dismiss()
    }

    /// Abschnitte der Einheit (E59): vollständig sichtbar; ein versehentlich aufgezeichnetes Aufwärmen (z. B. alte
    /// Testspiele) lässt sich der 1. Halbzeit zuordnen – und wieder zurücknehmen.
    private func segmentsSection(_ current: MatchTimeline) -> some View {
        Section {
            ForEach(current.segments(end: session.end ?? .now), id: \.title) { segment in
                LabeledContent(segment.title, value: segment.start.formatted(date: .omitted, time: .shortened)
                                + "–" + segment.end.formatted(date: .omitted, time: .shortened))
            }
            if current.canAssignWarmupToFirstHalf {
                Button("Aufwärmen der 1. Halbzeit zuordnen", systemImage: "arrow.merge") {
                    timeline = current.assigningWarmupToFirstHalf()
                }
            } else if current.warmupAssignedToFirstHalf {
                Label("Aufwärmen der 1. Halbzeit zugeordnet", systemImage: "checkmark.circle")
                    .foregroundStyle(Palette.textSecondary)
                Button("Zuordnung zurücknehmen", systemImage: "arrow.uturn.backward") {
                    timeline = current.undoingWarmupAssignment()
                }
            }
        } header: {
            Text("Abschnitte")
        } footer: {
            Text("Ändert nur, welcher Spielphase eine Zeit zugeordnet ist. Aufzeichnung, GPS, Herzfrequenz und Zeitstempel bleiben unverändert. Übernommen mit „Speichern“.")
        }
    }

    /// Wie in der Historie: iPhone-Bewertung, beim Spiel ohne Uhr direkt im Spiel-Datensatz.
    static func rate(_ session: ActivitySession, _ rpe: Int) {
        if session.workoutID == nil, let id = session.matchID, var match = MatchStore.shared.matches[id] {
            match.rpe = rpe
            MatchStore.shared.save(match)
        } else if let feedback = TrainingFeedback(workoutID: session.id, rpe: rpe, date: session.start,
                                                  type: session.kind.sessionType, source: .phone) {
            FeedbackStore.shared.save(feedback)
        }
    }

    private static let anchors = [1: String(localized: "sehr leicht"), 3: String(localized: "moderat"), 5: String(localized: "schwer"), 7: String(localized: "sehr schwer"), 10: String(localized: "maximal")]

    static func rpeTitle(_ value: Int) -> String {
        anchors[value].map { "\(value) – \($0)" } ?? "\(value)"
    }
}
