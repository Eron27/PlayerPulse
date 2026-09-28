import Foundation
import OSLog

/// Robuste Dateilogik für eigene PlayerPulse-Daten (JSON in Application Support):
/// fehlt → leer; unlesbar (z. B. gesperrt) → nie überschreiben; kaputt → beiseitelegen statt überschreiben.
/// ponytail: FeedbackStore hat dieselbe Logik noch eingebaut (mit Konfliktregel) – bei der nächsten Änderung dort umstellen.
nonisolated struct JSONFile {
    enum Read<T> {
        case missing, unreadable, corrupt
        case loaded(T)
    }

    let url: URL

    func read<T: Decodable>(_ type: T.Type) -> Read<T> {
        guard FileManager.default.fileExists(atPath: url.path) else { return .missing }
        guard let data = try? Data(contentsOf: url) else {
            Log.storage.error("\(url.lastPathComponent, privacy: .public) nicht lesbar, bleibt unangetastet")
            return .unreadable
        }
        do {
            return .loaded(try JSONDecoder().decode(T.self, from: data))
        } catch {
            let backup = url.deletingPathExtension().appendingPathExtension("corrupt-\(UUID().uuidString).json")
            do {
                try FileManager.default.moveItem(at: url, to: backup)
            } catch {
                // Sichern gescheitert → wie unlesbar behandeln, damit die Datei nicht überschrieben wird.
                Log.storage.error("\(url.lastPathComponent, privacy: .public) beschädigt und nicht sicherbar")
                return .unreadable
            }
            Log.storage.error("\(url.lastPathComponent, privacy: .public) beschädigt, gesichert als \(backup.lastPathComponent, privacy: .public)")
            return .corrupt
        }
    }

    /// true = auf der Platte.
    func write<T: Encodable>(_ value: T) -> Bool {
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(value).write(to: url, options: .atomic)
            return true
        } catch {
            Log.storage.error("\(url.lastPathComponent, privacy: .public) nicht gespeichert: \(error.localizedDescription, privacy: .public)")
            return false
        }
    }
}
