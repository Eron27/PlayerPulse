import Foundation
import Observation
import OSLog

/// Eigener PlayerPulse-Speicher für RPE-Bewertungen: JSON-Datei im Application-Support-Ordner, Schlüssel = HKWorkout-UUID.
/// Gefüllt von der Watch per WatchConnectivity (siehe AppDelegate).
///
/// Regeln:
/// - Neue Felder in TrainingFeedback nur optional bzw. mit Standardwert – sonst gilt die ganze Datei als kaputt.
/// - Bewertungen ohne passendes Workout nie automatisch löschen: Beim Start ist „noch nicht synchronisiert“
///   nicht von „in Health gelöscht“ zu unterscheiden. Die Anzeige blendet sie über den Join aus.
/// - TrainingFeedback bleibt schlank (Transport von der Watch). Spieldaten (Einsatzminuten, Tore, Gegner, Position,
///   Platz, Notizen) kommen in einen eigenen, nur vom iPhone geschriebenen Datensatz – siehe ARCHITECTURE.md.
@Observable
final class FeedbackStore {
    static let shared = FeedbackStore()

    private(set) var feedback: [UUID: TrainingFeedback] = [:]
    @ObservationIgnored private let fileURL: URL
    /// false, solange eine vorhandene Datei nicht lesbar ist (z. B. vor dem ersten Entsperren) – dann nie überschreiben.
    @ObservationIgnored private var canPersist = true
    /// Änderungen, die (noch) nicht auf der Platte liegen – flush() holt das nach.
    @ObservationIgnored private var unsaved = false

    init(fileURL: URL = .applicationSupportDirectory.appending(path: "feedback.json")) {
        self.fileURL = fileURL
        load()
    }

    /// Konfliktregel: Die neuere Bewertung (`ratedAt`) gewinnt. Identische (doppelte Zustellung) und ältere
    /// (z. B. verspätete Watch-Bewertung nach einer Änderung am iPhone) werden verworfen. true = Speicher geändert.
    @discardableResult
    func save(_ entry: TrainingFeedback) -> Bool {
        if !canPersist { load() } // Datei war unlesbar: erst zusammenführen, dann schreiben
        let changed = merge(entry)
        // Auch ein Duplikat nimmt ungesicherte Änderungen mit auf die Platte (z. B. nach entsperrter Datei).
        if changed || unsaved { unsaved = !persist() }
        return changed
    }

    /// Nur als ausdrückliche Nutzeraktion (Einheit gelöscht) – verwaiste Bewertungen werden sonst nie gelöscht.
    func delete(_ workoutID: UUID) {
        if !canPersist { load() }
        guard feedback.removeValue(forKey: workoutID) != nil || unsaved else { return }
        unsaved = !persist()
    }

    /// Beim Aktivieren der App: ungesicherte Änderungen nachträglich schreiben (z. B. nach gesperrter Datei).
    func flush() {
        guard unsaved || !canPersist else { return }
        load()
        unsaved = !persist()
    }

    private func merge(_ entry: TrainingFeedback) -> Bool {
        if let existing = feedback[entry.workoutID] {
            if existing == entry {
                Log.sync.debug("Doppelte Bewertung ignoriert: \(entry.workoutID.uuidString, privacy: .public)")
                return false
            }
            if entry.ratedAt < existing.ratedAt {
                Log.sync.notice("Veraltete Bewertung (\(entry.source.rawValue, privacy: .public)) verworfen: \(entry.workoutID.uuidString, privacy: .public)")
                return false
            }
        }
        feedback[entry.workoutID] = entry
        return true
    }

    /// Führt die Datei mit dem Speicher zusammen (gleiche Konfliktregel) – beim Start ist der Speicher noch leer.
    private func load() {
        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            canPersist = true
            return
        }
        let data: Data
        do {
            data = try Data(contentsOf: fileURL)
        } catch {
            canPersist = false
            Log.storage.error("Bewertungen nicht lesbar, Datei bleibt unangetastet: \(error.localizedDescription, privacy: .public)")
            return
        }
        canPersist = true
        do {
            for entry in try JSONDecoder().decode([TrainingFeedback].self, from: data) {
                _ = merge(entry)
            }
        } catch {
            // Inhalt kaputt: nicht überschreiben, sondern beiseitelegen – ältere Sicherungen bleiben erhalten.
            let folder = fileURL.deletingLastPathComponent()
            var backup = folder.appending(path: "feedback.corrupt.json")
            if FileManager.default.fileExists(atPath: backup.path) {
                backup = folder.appending(path: "feedback.corrupt-\(UUID().uuidString).json")
            }
            try? FileManager.default.moveItem(at: fileURL, to: backup)
            Log.storage.error("Bewertungsdatei beschädigt, gesichert als \(backup.lastPathComponent, privacy: .public)")
        }
    }

    /// true = auf der Platte.
    private func persist() -> Bool {
        guard canPersist else { return false }
        do {
            try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(feedback.values.sorted { $0.date < $1.date }).write(to: fileURL, options: .atomic)
            return true
        } catch {
            Log.storage.error("Bewertungen nicht gespeichert, erneuter Versuch beim nächsten Öffnen: \(error.localizedDescription, privacy: .public)")
            return false
        }
    }
}

/// Ø RPE und Verlauf der letzten 28 Tage – Grundlage, um später objektive und subjektive Belastung zu kombinieren.
nonisolated struct FeedbackSummary {
    static let days = 28

    /// Ältester zuerst.
    let recent: [TrainingFeedback]
    let average: Double?

    init(_ feedback: [TrainingFeedback], now: Date = .now, calendar: Calendar = Calendar(identifier: .iso8601)) {
        let noon = { calendar.date(bySettingHour: 12, minute: 0, second: 0, of: $0)! }
        let today = noon(now)
        recent = feedback
            .filter { entry in
                guard let daysAgo = calendar.dateComponents([.day], from: noon(entry.date), to: today).day else { return false }
                return (0..<Self.days).contains(daysAgo)
            }
            .sorted { $0.date < $1.date }
        average = recent.isEmpty ? nil : Double(recent.map(\.rpe).reduce(0, +)) / Double(recent.count)
    }
}
