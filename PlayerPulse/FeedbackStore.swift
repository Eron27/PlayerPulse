import Foundation
import Observation

/// Eigener PlayerPulse-Speicher für RPE-Bewertungen: JSON-Datei im Application-Support-Ordner, Schlüssel = HKWorkout-UUID.
/// Gefüllt von der Watch per WatchConnectivity (siehe AppDelegate).
///
/// Regeln:
/// - Neue Felder in TrainingFeedback nur optional bzw. mit Standardwert – sonst gilt die ganze Datei als kaputt.
/// - Bewertungen ohne passendes Workout nie automatisch löschen: Beim Start ist „noch nicht synchronisiert“
///   nicht von „in Health gelöscht“ zu unterscheiden. Die Anzeige blendet sie über den Join aus.
@Observable
final class FeedbackStore {
    static let shared = FeedbackStore()

    private(set) var feedback: [UUID: TrainingFeedback] = [:]
    @ObservationIgnored private let fileURL: URL
    /// false, wenn eine vorhandene Datei nicht lesbar war (z. B. vor dem ersten Entsperren) – dann nie überschreiben.
    @ObservationIgnored private var canPersist = true

    init(fileURL: URL = .applicationSupportDirectory.appending(path: "feedback.json")) {
        self.fileURL = fileURL
        load()
    }

    /// Neubewertung derselben Einheit überschreibt die alte.
    func save(_ entry: TrainingFeedback) {
        feedback[entry.workoutID] = entry
        persist()
    }

    private func load() {
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return }
        guard let data = try? Data(contentsOf: fileURL) else {
            canPersist = false
            return
        }
        do {
            let entries = try JSONDecoder().decode([TrainingFeedback].self, from: data)
            feedback = Dictionary(entries.map { ($0.workoutID, $0) }, uniquingKeysWith: { _, last in last })
        } catch {
            // Inhalt kaputt: nicht überschreiben, sondern beiseitelegen – ältere Sicherungen bleiben erhalten.
            let folder = fileURL.deletingLastPathComponent()
            var backup = folder.appending(path: "feedback.corrupt.json")
            if FileManager.default.fileExists(atPath: backup.path) {
                backup = folder.appending(path: "feedback.corrupt-\(UUID().uuidString).json")
            }
            try? FileManager.default.moveItem(at: fileURL, to: backup)
        }
    }

    private func persist() {
        guard canPersist else { return }
        do {
            try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(feedback.values.sorted { $0.date < $1.date }).write(to: fileURL, options: .atomic)
        } catch {
            // ponytail: Schreibfehler nur geloggt – der Wert bleibt im Speicher und wird beim nächsten save mitgeschrieben.
            print("FeedbackStore: \(error)")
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
