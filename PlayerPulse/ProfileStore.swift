import Foundation
import Observation

/// Eigener Speicher für das Spielerprofil (`profile.json` über JSONFile, E32): fehlt → kein Profil (alte Nutzer),
/// unlesbar → nie überschreiben, kaputt → beiseitelegen. Nur das iPhone schreibt.
@Observable
final class ProfileStore {
    static let shared = ProfileStore()

    /// nil = noch kein Profil – alles funktioniert wie ohne Profil.
    private(set) var profile: PlayerProfile?
    @ObservationIgnored private let file: JSONFile
    @ObservationIgnored private var canPersist = true
    @ObservationIgnored private var unsaved = false

    init(fileURL: URL = .applicationSupportDirectory.appending(path: "profile.json")) {
        file = JSONFile(url: fileURL)
        load()
    }

    /// Speichert die bereinigte Fassung mit neuem Zeitstempel.
    func save(_ profile: PlayerProfile) {
        if !canPersist { load() }
        var profile = profile.sanitized()
        profile.updatedAt = .now
        self.profile = profile
        persist()
    }

    /// Beim Aktivieren: gesperrte Datei nachladen, ungesicherte Änderungen schreiben.
    func flush() {
        guard unsaved || !canPersist else { return }
        load()
        if unsaved { persist() }
    }

    private func persist() {
        unsaved = !(canPersist && (profile.map(file.write) ?? true))
    }

    /// Datei und Speicher zusammenführen: die neuere Fassung (`updatedAt`) gewinnt.
    private func load() {
        switch file.read(PlayerProfile.self) {
        case .unreadable:
            canPersist = false
        case .loaded(let stored):
            canPersist = true
            // Auch Gelesenes bereinigen (neuere Version, Handarbeit) – so sehen alle Module nur plausible Werte.
            if profile.map({ stored.updatedAt > $0.updatedAt }) ?? true { profile = stored.sanitized() }
        case .missing, .corrupt:
            canPersist = true
        }
    }
}
