import Foundation
import Observation
import OSLog

/// Eigener Speicher für Match-Timelines (E30), Schlüssel = ID der Einheit (Workout-UUID). Gefüllt von der Watch per
/// WatchConnectivity. `timelines.json` über JSONFile: fehlt → leer, unlesbar → nie überschreiben, kaputt → beiseitelegen.
@Observable
final class MatchTimelineStore {
    static let shared = MatchTimelineStore()

    private(set) var timelines: [UUID: MatchTimeline] = [:]
    @ObservationIgnored private let file: JSONFile
    @ObservationIgnored private var canPersist = true
    @ObservationIgnored private var unsaved = false

    init(fileURL: URL = .applicationSupportDirectory.appending(path: "timelines.json")) {
        file = JSONFile(url: fileURL)
        load()
    }

    /// Konfliktregel wie bei der RPE (E10): Die neuere Fassung (`updatedAt`) gewinnt; identische (doppelte Zustellung)
    /// und ältere werden verworfen. true = Speicher geändert.
    @discardableResult
    func save(_ timeline: MatchTimeline) -> Bool {
        if !canPersist { load() }
        let changed = merge(timeline)
        if changed || unsaved { persist() }
        return changed
    }

    /// Nur als ausdrückliche Nutzeraktion (Einheit gelöscht).
    func delete(_ activitySessionID: UUID) {
        if !canPersist { load() }
        guard timelines.removeValue(forKey: activitySessionID) != nil || unsaved else { return }
        persist()
    }

    /// Beim Aktivieren: gesperrte Datei nachladen, ungesicherte Änderungen schreiben.
    func flush() {
        guard unsaved || !canPersist else { return }
        load()
        if unsaved { persist() }
    }

    private func merge(_ timeline: MatchTimeline) -> Bool {
        if let existing = timelines[timeline.activitySessionID], existing == timeline || timeline.updatedAt < existing.updatedAt {
            Log.sync.debug("Timeline unverändert oder älter: \(timeline.activitySessionID.uuidString, privacy: .public)")
            return false
        }
        timelines[timeline.activitySessionID] = timeline
        return true
    }

    private func persist() {
        unsaved = !(canPersist && file.write(timelines.values.sorted { $0.activitySessionID.uuidString < $1.activitySessionID.uuidString }))
    }

    /// Datei unter den Speicher mischen – gleiche Konfliktregel.
    private func load() {
        switch file.read([MatchTimeline].self) {
        case .unreadable:
            canPersist = false
        case .loaded(let stored):
            canPersist = true
            stored.forEach { _ = merge($0) }
        case .missing, .corrupt:
            canPersist = true
        }
    }
}
