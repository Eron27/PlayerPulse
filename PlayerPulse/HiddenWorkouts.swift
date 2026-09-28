import Foundation
import Observation

/// In PlayerPulse ausgeblendete Workouts (z. B. fremde Workouts, die nicht zum Training gehören). Apple Health bleibt
/// unverändert; ausgeblendet heißt: in Liste, Belastung, Basislinie und Bereitschaft ignoriert, jederzeit wieder einblendbar.
@Observable
final class HiddenWorkouts {
    static let shared = HiddenWorkouts()

    private(set) var hidden: Set<UUID> = []
    @ObservationIgnored private let file: JSONFile
    @ObservationIgnored private var canPersist = true
    @ObservationIgnored private var unsaved = false

    init(fileURL: URL = .applicationSupportDirectory.appending(path: "hidden.json")) {
        file = JSONFile(url: fileURL)
        load()
    }

    func hide(_ id: UUID) {
        if !canPersist { load() }
        hidden.insert(id)
        persist()
    }

    func show(_ id: UUID) {
        if !canPersist { load() }
        hidden.remove(id)
        persist()
    }

    /// Beim Aktivieren: gesperrte Datei nachladen, ungesicherte Änderungen schreiben.
    func flush() {
        guard unsaved || !canPersist else { return }
        load()
        if unsaved { persist() }
    }

    private func persist() {
        unsaved = !(canPersist && file.write(hidden.sorted { $0.uuidString < $1.uuidString }))
    }

    /// Datei unter den Speicher mischen. ponytail: Einblenden während einer gesperrten Datei kann beim Nachladen
    /// zurückkommen (Vereinigung) – harmlos, erneut einblenden.
    private func load() {
        switch file.read([UUID].self) {
        case .unreadable:
            canPersist = false
        case .loaded(let stored):
            canPersist = true
            hidden.formUnion(stored)
        case .missing, .corrupt:
            canPersist = true
        }
    }
}
