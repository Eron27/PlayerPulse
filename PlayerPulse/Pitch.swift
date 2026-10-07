import Foundation
import Observation

/// Geografischer Punkt (Grad, WGS 84) – speicherbar, ohne CoreLocation.
nonisolated struct GeoPoint: Codable, Hashable, Sendable {
    var latitude: Double
    var longitude: Double

    var isValid: Bool {
        latitude.isFinite && longitude.isFinite && (-90...90).contains(latitude) && (-180...180).contains(longitude)
    }
}

/// Wohin die eigene Mannschaft angreift – bezogen auf die Tore des Platzes (A = Anfang, B = Ende der Längsachse).
nonisolated enum AttackDirection: String, Codable, Hashable, Sendable {
    case towardB, towardA
}

/// Ein Spielfeld (E37): Rechteck aus Mittelpunkt, Länge, Breite und Ausrichtung – robuster als vier freie Ecken (bleibt
/// immer ein Rechteck), die Ecken ergeben sich (`PitchGeometry.corners`). Keine automatische Platzerkennung.
nonisolated struct Pitch: Codable, Hashable, Identifiable, Sendable {
    static let lengthRange = 20.0...130
    static let widthRange = 10.0...100

    var id = UUID()
    var name: String
    /// Verein/Ort, frei.
    var place: String?
    var center: GeoPoint
    /// m, Torlinie bis Torlinie (Längsachse von Tor A nach Tor B).
    var length: Double
    /// m, Seitenlinie bis Seitenlinie.
    var width: Double
    /// Grad im Uhrzeigersinn ab Nord: Richtung der Längsachse von Tor A nach Tor B.
    var bearing: Double
    /// Bevorzugte Angriffsrichtung in der 1. Halbzeit – nur ein Vorschlag, der pro Spiel bestätigt wird (nie still übernommen,
    /// die Seitenwahl ist jedes Spiel neu); nil = offen.
    var attack: AttackDirection?
    var updatedAt: Date = .now

    /// So wird gespeichert: Maße in den Grenzen, Ausrichtung 0…<360°, Name nie leer. nil = unbrauchbare Geometrie.
    func sanitized() -> Pitch? {
        guard center.isValid, length.isFinite, width.isFinite, bearing.isFinite else { return nil }
        var pitch = self
        pitch.length = min(max(length, Self.lengthRange.lowerBound), Self.lengthRange.upperBound)
        pitch.width = min(max(width, Self.widthRange.lowerBound), Self.widthRange.upperBound)
        pitch.bearing = bearing.truncatingRemainder(dividingBy: 360) + (bearing < 0 ? 360 : 0)
        if pitch.bearing >= 360 { pitch.bearing = 0 }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        pitch.name = trimmed.isEmpty ? String(localized: "Spielfeld") : trimmed
        pitch.place = place?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
        return pitch
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, place, center, length, width, bearing, attack, updatedAt
    }

    init(id: UUID = UUID(), name: String, place: String? = nil, center: GeoPoint, length: Double, width: Double,
         bearing: Double, attack: AttackDirection? = nil, updatedAt: Date = .now) {
        self.id = id
        self.name = name
        self.place = place
        self.center = center
        self.length = length
        self.width = width
        self.bearing = bearing
        self.attack = attack
        self.updatedAt = updatedAt
    }

    /// Tolerant: Geometrie ist Pflicht (sonst fällt nur dieser Platz weg), alles andere wird bei Fehlern leer.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func optional<T: Decodable>(_ type: T.Type, _ key: CodingKeys) -> T? {
            (try? c.decodeIfPresent(type, forKey: key)) ?? nil
        }
        self.init(id: try c.decode(UUID.self, forKey: .id),
                  name: optional(String.self, .name) ?? "",
                  place: optional(String.self, .place),
                  center: try c.decode(GeoPoint.self, forKey: .center),
                  length: try c.decode(Double.self, forKey: .length),
                  width: try c.decode(Double.self, forKey: .width),
                  bearing: try c.decode(Double.self, forKey: .bearing),
                  attack: optional(String.self, .attack).flatMap(AttackDirection.init(rawValue:)),
                  updatedAt: optional(Date.self, .updatedAt) ?? .distantPast)
    }
}

/// Welcher Platz zu welcher Einheit gehört (Schlüssel = ID der Einheit) und wohin die eigene Mannschaft in dieser
/// Einheit in der 1. Halbzeit angreift (für die normalisierte Ansicht); nil = unbekannt, dann wird nichts gespiegelt.
nonisolated struct PitchAssignment: Codable, Equatable, Sendable {
    let sessionID: UUID
    var pitchID: UUID
    var attack: AttackDirection?

    private enum CodingKeys: String, CodingKey { case sessionID, pitchID, attack }

    init(sessionID: UUID, pitchID: UUID, attack: AttackDirection?) {
        self.sessionID = sessionID
        self.pitchID = pitchID
        self.attack = attack
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        sessionID = try c.decode(UUID.self, forKey: .sessionID)
        pitchID = try c.decode(UUID.self, forKey: .pitchID)
        attack = ((try? c.decodeIfPresent(String.self, forKey: .attack)) ?? nil).flatMap(AttackDirection.init(rawValue:))
    }
}

/// Spielfeld-Koordinaten (E37). Lokale Ebene um den Platzmittelpunkt (auf ~100 m genauer als GPS), dann in die
/// Platzachsen gedreht – unabhängig davon, wie der Platz nach Norden liegt.
nonisolated enum PitchGeometry {
    static let earthRadius = 6_371_008.8
    /// m: so weit außerhalb der Linien zählt ein Punkt noch zum Platz (GPS-Fehler, Einwurf, Ecke) und wird am Rand
    /// gezeigt; weiter draußen zählt er nicht zur Heatmap, nur zur Qualität.
    static let tolerance = 5.0

    enum Placement: Equatable {
        case inside, nearby, outside
    }

    /// Meter ab Mittelpunkt: `along` Richtung Tor B (+), `across` nach rechts mit Blick auf Tor B (+).
    /// ponytail: kein Datumsgrenzen-Sonderfall (±180°) – Plätze liegen praktisch nie genau dort.
    static func local(_ point: GeoPoint, pitch: Pitch) -> (along: Double, across: Double) {
        let north = (point.latitude - pitch.center.latitude) * .pi / 180 * earthRadius
        let east = (point.longitude - pitch.center.longitude) * .pi / 180 * earthRadius * cos(pitch.center.latitude * .pi / 180)
        let theta = pitch.bearing * .pi / 180
        return (east * sin(theta) + north * cos(theta), east * cos(theta) - north * sin(theta))
    }

    /// Umkehrung von `local` – für Ecken, Tore und Linien auf der Karte.
    static func geo(along: Double, across: Double, pitch: Pitch) -> GeoPoint {
        let theta = pitch.bearing * .pi / 180
        let east = along * sin(theta) + across * cos(theta)
        let north = along * cos(theta) - across * sin(theta)
        return GeoPoint(latitude: pitch.center.latitude + north / earthRadius * 180 / .pi,
                        longitude: pitch.center.longitude + east / (earthRadius * cos(pitch.center.latitude * .pi / 180)) * 180 / .pi)
    }

    /// x über die Breite (0 = linke Seitenlinie mit Blick auf Tor B, 1 = rechte), y über die Länge (0 = Tor A, 1 = Tor B).
    /// Nicht begrenzt: außerhalb < 0 bzw. > 1.
    static func position(_ point: GeoPoint, pitch: Pitch) -> PitchPosition {
        let local = local(point, pitch: pitch)
        return PitchPosition(x: local.across / pitch.width + 0.5, y: local.along / pitch.length + 0.5)
    }

    /// Meter außerhalb des Rechtecks (0 = auf dem Platz).
    static func distanceOutside(_ position: PitchPosition, pitch: Pitch) -> Double {
        let dx = max(0, -position.x, position.x - 1) * pitch.width
        let dy = max(0, -position.y, position.y - 1) * pitch.length
        return (dx * dx + dy * dy).squareRoot()
    }

    static func placement(_ position: PitchPosition, pitch: Pitch) -> Placement {
        let outside = distanceOutside(position, pitch: pitch)
        return outside == 0 ? .inside : outside <= tolerance ? .nearby : .outside
    }

    /// Ecken in Reihenfolge Tor A links, Tor A rechts, Tor B rechts, Tor B links (Blick auf Tor B).
    static func corners(_ pitch: Pitch) -> [GeoPoint] {
        let l = pitch.length / 2, w = pitch.width / 2
        return [(-l, -w), (-l, w), (l, w), (l, -w)].map { geo(along: $0.0, across: $0.1, pitch: pitch) }
    }
}

/// Position auf dem Platz, 0…1 je Achse (siehe `PitchGeometry.position`).
nonisolated struct PitchPosition: Equatable, Sendable {
    var x: Double
    var y: Double

    /// Seitenwechsel: um 180° gedreht – der rechte Flügel bleibt rechts, bezogen auf die Angriffsrichtung.
    var rotated: PitchPosition { PitchPosition(x: 1 - x, y: 1 - y) }
    var clamped: PitchPosition { PitchPosition(x: min(max(x, 0), 1), y: min(max(y, 0), 1)) }
}

/// Spielfelder und Zuordnungen (`pitches.json` über JSONFile, E37): fehlt → leer, unlesbar → nie überschreiben,
/// kaputt → beiseitelegen; ein einzelner kaputter Eintrag fällt weg, nie die ganze Datei.
@Observable
final class PitchStore {
    static let shared = PitchStore()

    private(set) var pitches: [Pitch] = []
    /// Schlüssel = ID der Einheit.
    private(set) var assignments: [UUID: PitchAssignment] = [:]
    @ObservationIgnored private let file: JSONFile
    @ObservationIgnored private var canPersist = true
    @ObservationIgnored private var unsaved = false

    init(fileURL: URL = .applicationSupportDirectory.appending(path: "pitches.json")) {
        file = JSONFile(url: fileURL)
        load()
    }

    func pitch(for sessionID: UUID) -> Pitch? {
        assignments[sessionID].flatMap { assignment in pitches.first { $0.id == assignment.pitchID } }
    }

    /// Neu oder geändert (gleiche ID); unbrauchbare Geometrie wird nicht gespeichert.
    func save(_ pitch: Pitch) {
        guard var pitch = pitch.sanitized() else { return }
        if !canPersist { load() }
        pitch.updatedAt = .now
        pitches.removeAll { $0.id == pitch.id }
        pitches.append(pitch)
        pitches.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        persist()
    }

    /// Nur als ausdrückliche Nutzeraktion; Zuordnungen zu diesem Platz fallen mit weg.
    func delete(_ pitchID: UUID) {
        if !canPersist { load() }
        pitches.removeAll { $0.id == pitchID }
        assignments = assignments.filter { $0.value.pitchID != pitchID }
        persist()
    }

    /// Platz für eine Einheit festlegen (`attack` = Angriff 1. Halbzeit in dieser Einheit) oder mit nil lösen.
    func assign(_ sessionID: UUID, to pitchID: UUID?, attack: AttackDirection? = nil) {
        if !canPersist { load() }
        assignments[sessionID] = pitchID.map { PitchAssignment(sessionID: sessionID, pitchID: $0, attack: attack) }
        persist()
    }

    /// Beim Aktivieren: gesperrte Datei nachladen, ungesicherte Änderungen schreiben.
    func flush() {
        guard unsaved || !canPersist else { return }
        load()
        if unsaved { persist() }
    }

    private struct Stored: Codable {
        var pitches: [Pitch]
        var assignments: [PitchAssignment]

        init(pitches: [Pitch], assignments: [PitchAssignment]) {
            self.pitches = pitches
            self.assignments = assignments
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            pitches = ((try? c.decodeIfPresent([Lossy<Pitch>].self, forKey: .pitches)) ?? nil)?.compactMap(\.value) ?? []
            assignments = ((try? c.decodeIfPresent([Lossy<PitchAssignment>].self, forKey: .assignments)) ?? nil)?.compactMap(\.value) ?? []
        }
    }

    private func persist() {
        let stored = Stored(pitches: pitches, assignments: assignments.values.sorted { $0.sessionID.uuidString < $1.sessionID.uuidString })
        unsaved = !(canPersist && file.write(stored))
    }

    /// Datei unter den Speicher mischen: Ungesicherte Änderungen (Datei war gesperrt) gewinnen bei gleicher ID bzw. Einheit,
    /// alles andere aus der Datei bleibt – wie bei den anderen Listen-Speichern, nie ein Überschreiben der ganzen Datei.
    private func load() {
        switch file.read(Stored.self) {
        case .unreadable:
            canPersist = false
        case .loaded(let stored):
            canPersist = true
            let filed = stored.pitches.compactMap { $0.sanitized() }
            let filedAssignments = Dictionary(stored.assignments.map { ($0.sessionID, $0) }, uniquingKeysWith: { _, last in last })
            if unsaved {
                let current = Set(pitches.map(\.id))
                pitches += filed.filter { !current.contains($0.id) }
                assignments = filedAssignments.merging(assignments) { _, current in current }
            } else {
                pitches = filed
                assignments = filedAssignments
            }
            pitches.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
            let known = Set(pitches.map(\.id))
            assignments = assignments.filter { known.contains($0.value.pitchID) }
        case .missing, .corrupt:
            canPersist = true
        }
    }
}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
