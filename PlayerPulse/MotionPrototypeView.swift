import Charts
import OSLog
import SwiftUI

/// Sensor-Prototyp (E41): Dateien der Watch-Messungen in Application Support (Phase 11: nicht mehr Caches – den Ordner darf
/// iOS leeren, die Validierung braucht Einheit A über Wochen). Kein Store, keine Auswertung außerhalb des Gerätetests.
nonisolated enum MotionPrototypeFiles {
    static var folder: URL { .applicationSupportDirectory.appending(path: "MotionPrototype") }
    /// Bis Phase 10 hier – wird beim Lesen übernommen.
    static var legacyFolder: URL { .cachesDirectory.appending(path: "MotionPrototype") }

    /// Alte Dateien aus Caches übernehmen; gleichnamige im neuen Ordner haben Vorrang (identische Messung).
    static func migrate(from legacy: URL = legacyFolder, to folder: URL = folder) {
        let manager = FileManager.default
        guard let urls = try? manager.contentsOfDirectory(at: legacy, includingPropertiesForKeys: nil), !urls.isEmpty else { return }
        try? manager.createDirectory(at: folder, withIntermediateDirectories: true)
        for url in urls {
            let target = folder.appending(path: url.lastPathComponent)
            if manager.fileExists(atPath: target.path) { try? manager.removeItem(at: url) } else { try? manager.moveItem(at: url, to: target) }
        }
    }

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
    static func all(in folder: URL = folder, legacy: URL = legacyFolder) -> [(url: URL, recording: MotionRecording)] {
        migrate(from: legacy, to: folder)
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
            NavigationLink {
                SensorValidationView()
            } label: {
                Label("Sensor-Validierung: zwei Einheiten vergleichen", systemImage: "rectangle.split.2x1")
            }
            ForEach(MotionPrototypeMode.allCases.filter { $0 != .off }, id: \.self) { mode in
                let values = files.compactMap { $0.recording.mode == mode ? $0.recording.batteryPerHour : nil }
                if !values.isEmpty {
                    LabeledContent("\(mode.title): Akku", value: String(localized: "Ø \(Self.decimal(values.reduce(0, +) / Double(values.count))) %/h aus \(values.count)"))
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
            String(localized: "Dauer \(recording.duration.map { String(localized: "\(Int($0 / 60)) min") } ?? "–") · Akku \(recording.batteryPerHour.map { decimal($0) + " %/h" } ?? "–") · CPU \(recording.cpuSeconds.map { String(localized: "\(Int($0.rounded())) s") } ?? "–")"),
            String(localized: "GPS-Sekunden \(Set(recording.speeds.map(\.second)).count) · HF-Werte \(recording.heartRates.count)"),
        ]
        if let motion = recording.motion {
            lines.append(String(localized: "Motion \(motion.effectiveRate.map { decimal($0) } ?? "–") von \(Int(motion.requestedRate)) Hz · \(motion.seconds.count) s · Lücken \(motion.gaps) (längste \(decimal(motion.longestGap)) s) · verworfen \(motion.outOfOrder + motion.invalid)"))
            let minute = MotionComparison.correlation(MotionComparison.minutePairs(recording))
            let speed = MotionComparison.correlation(MotionComparison.pairs(recording, speedChange: false))
            let change = MotionComparison.correlation(MotionComparison.pairs(recording, speedChange: true))
            lines.append(String(localized: "Ø |a| ↔ GPS-Tempo je Minute r = \(minute.map { decimal($0, digits: 2) } ?? "–") · je Sekunde r = \(speed.map { decimal($0, digits: 2) } ?? "–"), mit |Δ Tempo| r = \(change.map { decimal($0, digits: 2) } ?? "–")"))
        }
        let available = recording.availability.filter(\.value).keys.sorted().joined(separator: ", ")
        if !available.isEmpty { lines.append(String(localized: "Verfügbar: \(available)")) }
        return lines
    }

    private static func decimal(_ value: Double, digits: Int = 1) -> String {
        value.formatted(.number.precision(.fractionLength(digits)))
    }
}

/// Sensor-Validierung (E41): Einheit A und B mit denselben Kennzahlen nebeneinander – Unterschiede ohne Wertung, keine
/// PlayerPulse-Metrik. Jede Messung bleibt eine eigene Datei; nichts wird überschrieben.
struct SensorValidationView: View {
    @State private var files: [(url: URL, recording: MotionRecording)] = []
    @State private var unitA: UUID?
    @State private var unitB: UUID?

    /// Nur Modus-B-Messungen mit Bewegungsdaten, mindestens 10 min (Funktionstests fallen weg).
    private static func candidates(_ files: [(url: URL, recording: MotionRecording)]) -> [MotionRecording] {
        files.map(\.recording).filter { $0.mode == .motion && $0.motion != nil && ($0.duration ?? 0) >= 600 }
            .sorted { $0.start < $1.start }
    }

    var body: some View {
        let candidates = Self.candidates(files)
        let a = candidates.first { $0.id == unitA }
        let b = candidates.first { $0.id == unitB }
        let metricsA = a.flatMap(SensorValidation.metrics)
        let metricsB = b.flatMap(SensorValidation.metrics)
        List {
            Section {
                Picker("Einheit A", selection: $unitA) {
                    ForEach(candidates) { Text(Self.title($0)).tag(UUID?.some($0.id)) }
                }
                Picker("Einheit B", selection: $unitB) {
                    Text("–").tag(UUID?.none)
                    ForEach(candidates.filter { $0.id != unitA }) { Text(Self.title($0)).tag(UUID?.some($0.id)) }
                }
            } footer: {
                Text("Modus-B-Messungen ab 10 min. Standard: A = erste Messung, B = neueste. Nur Unterschiede – keine Bewertung „gut/schlecht“.")
            }
            if let metricsA {
                Section("Kennzahlen") {
                    ForEach(SensorValidation.rows(metricsA, metricsB), id: \.label) { row in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(row.label).font(.subheadline)
                            HStack {
                                Text("A \(row.a)").monospacedDigit()
                                if metricsB != nil {
                                    Text("B \(row.b)").monospacedDigit()
                                    Spacer()
                                    Text("Δ \(row.difference)").monospacedDigit().foregroundStyle(.secondary)
                                }
                            }
                            .font(.caption)
                        }
                    }
                }
                Section {
                    Chart {
                        ForEach(metricsA.minutes, id: \.minute) { minute in
                            LineMark(x: .value(String(localized: "Minute"), minute.minute), y: .value("g", minute.intensity), series: .value(String(localized: "Einheit"), "A"))
                                .foregroundStyle(by: .value(String(localized: "Einheit"), "A"))
                        }
                        if let metricsB {
                            ForEach(metricsB.minutes, id: \.minute) { minute in
                                LineMark(x: .value(String(localized: "Minute"), minute.minute), y: .value("g", minute.intensity), series: .value(String(localized: "Einheit"), "B"))
                                    .foregroundStyle(by: .value(String(localized: "Einheit"), "B"))
                            }
                        }
                    }
                    .chartContainer(.large, label: String(localized: "Bewegungsintensität pro Minute, Einheit A und B"))
                } header: {
                    Text("Kandidat: Bewegungsintensität pro Minute")
                } footer: {
                    Text("Ø Beschleunigung ohne Schwerkraft je Minute (Handgelenk). Pausen fallen weg, wenn die Messung sie kennt.")
                }
                Section {
                    ShareLink(item: SensorValidation.report((a.map(Self.title) ?? "A", metricsA), metricsB.map { (b.map(Self.title) ?? "B", $0) })) {
                        Label("Bericht teilen", systemImage: "square.and.arrow.up")
                    }
                } footer: {
                    Text("Validierungsparameter (vorläufig, aus der Auswertung vom 01.10.): Niedrigbewegung < \(SensorValidation.Parameter.lowMotion.formatted()) g, keine GPS-Bewegung < \(SensorValidation.Parameter.stillSpeed.formatted()) m/s, Spitze ≥ P99 der eigenen Einheit. Sprint, Antritt, Abbremsen, Richtungswechsel, Schuss, Zweikampf und Sprung werden nicht erkannt.")
                }
            } else {
                Section {
                    Text("Noch keine Modus-B-Messung ab 10 min.").foregroundStyle(.secondary)
                }
            }
        }
        .navigationTitle("Sensor-Validierung")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            files = MotionPrototypeFiles.all()
            let candidates = Self.candidates(files)
            if unitA == nil { unitA = candidates.first?.id }
            if unitB == nil { unitB = candidates.last.flatMap { $0.id == unitA ? nil : $0.id } }
        }
    }

    private static func title(_ recording: MotionRecording) -> String {
        String(localized: "\(recording.start.formatted(date: .abbreviated, time: .shortened)) · \(Int(((recording.duration ?? 0) / 60).rounded())) min")
    }
}
