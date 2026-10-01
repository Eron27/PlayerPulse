import OSLog
import SwiftUI

/// Sensor-Prototyp (E41): Dateien der Watch-Messungen in Caches – verwerfbar, kein Store, keine Auswertung außerhalb des
/// Gerätetests. Zum Teilen (Analyse am Rechner) und zum A/B-Vergleich von Akku, CPU und Datenqualität.
nonisolated enum MotionPrototypeFiles {
    static var folder: URL { .cachesDirectory.appending(path: "MotionPrototype") }

    /// Muss synchron laufen: WatchConnectivity löscht die Datei nach der Rückkehr des Delegates.
    static func receive(_ url: URL, into folder: URL = folder) {
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let target = folder.appending(path: url.lastPathComponent)
            // Ersetzen statt erst löschen: scheitert es, bleibt die vorhandene Datei erhalten.
            if FileManager.default.fileExists(atPath: target.path) {
                _ = try FileManager.default.replaceItemAt(target, withItemAt: url)
            } else {
                try FileManager.default.moveItem(at: url, to: target)
            }
        } catch {
            Log.sync.error("Sensor-Prototyp nicht gesichert: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// Neueste zuerst; unlesbare Dateien fallen weg.
    static func all(in folder: URL = folder) -> [(url: URL, recording: MotionRecording)] {
        let urls = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        return urls.compactMap { url in
            (try? Data(contentsOf: url)).flatMap { try? JSONDecoder().decode(MotionRecording.self, from: $0) }.map { (url, $0) }
        }.sorted { $0.recording.start > $1.recording.start }
    }
}

/// Gerätetest-Abschnitt: je Messung Akku, CPU, Datenqualität und – nur zur Validierung – Zusammenhang mit GPS.
struct MotionPrototypeSection: View {
    @State private var files: [(url: URL, recording: MotionRecording)] = []

    var body: some View {
        Section {
            if files.isEmpty {
                Text("Noch keine Messung. Auf der Watch unter „Sensor-Prototyp“ A oder B wählen und eine Einheit aufzeichnen.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            ForEach(MotionPrototypeMode.allCases.filter { $0 != .off }, id: \.self) { mode in
                let values = files.compactMap { $0.recording.mode == mode ? $0.recording.batteryPerHour : nil }
                if !values.isEmpty {
                    LabeledContent("\(mode.title): Akku", value: "Ø \(Self.decimal(values.reduce(0, +) / Double(values.count))) %/h aus \(values.count)")
                }
            }
            ForEach(files, id: \.url) { file in
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(file.recording.mode.title) · \(file.recording.start.formatted(date: .abbreviated, time: .shortened))").font(.subheadline)
                    ForEach(Self.lines(file.recording), id: \.self) { Text($0).font(.caption).foregroundStyle(.secondary) }
                    ShareLink(item: file.url) { Label("Datei teilen", systemImage: "square.and.arrow.up").font(.caption) }
                }
                .swipeActions {
                    Button("Löschen", role: .destructive) {
                        try? FileManager.default.removeItem(at: file.url)
                        files = MotionPrototypeFiles.all()
                    }
                }
            }
        } header: {
            Text("Sensor-Prototyp (experimentell)")
        } footer: {
            Text("Handgelenks-Bewegung als Messfrage: keine Erkennung von Sprints, Richtungswechseln oder Schüssen, nicht im Index. Für den Akkuvergleich A und B je eine ähnliche Einheit mit ähnlichem Startakku aufzeichnen.")
        }
        .onAppear { files = MotionPrototypeFiles.all() }
    }

    private static func lines(_ recording: MotionRecording) -> [String] {
        var lines = [
            "Dauer \(recording.duration.map { "\(Int($0 / 60)) min" } ?? "–") · Akku \(recording.batteryPerHour.map { decimal($0) + " %/h" } ?? "–") · CPU \(recording.cpuSeconds.map { "\(Int($0.rounded())) s" } ?? "–")",
            "GPS-Sekunden \(Set(recording.speeds.map(\.second)).count) · HF-Werte \(recording.heartRates.count)",
        ]
        if let motion = recording.motion {
            lines.append("Motion \(motion.effectiveRate.map { decimal($0) } ?? "–") von \(Int(motion.requestedRate)) Hz · \(motion.seconds.count) s · Lücken \(motion.gaps) (längste \(decimal(motion.longestGap)) s) · verworfen \(motion.outOfOrder + motion.invalid)")
            let minute = MotionComparison.correlation(MotionComparison.minutePairs(recording))
            let speed = MotionComparison.correlation(MotionComparison.pairs(recording, speedChange: false))
            let change = MotionComparison.correlation(MotionComparison.pairs(recording, speedChange: true))
            lines.append("Ø |a| ↔ GPS-Tempo je Minute r = \(minute.map { decimal($0, digits: 2) } ?? "–") · je Sekunde r = \(speed.map { decimal($0, digits: 2) } ?? "–"), mit |Δ Tempo| r = \(change.map { decimal($0, digits: 2) } ?? "–")")
        }
        let available = recording.availability.filter(\.value).keys.sorted().joined(separator: ", ")
        if !available.isEmpty { lines.append("Verfügbar: \(available)") }
        return lines
    }

    private static func decimal(_ value: Double, digits: Int = 1) -> String {
        value.formatted(.number.precision(.fractionLength(digits)))
    }
}
