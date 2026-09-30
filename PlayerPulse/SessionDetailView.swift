import HealthKit
import SwiftUI

/// Alles zu einer Einheit (Tipp in der Historie oder auf „Letzte Einheit“). Nur Anzeige: Fehlendes steht als „–“,
/// HF-Zonen und GPS werden beim Öffnen aus Apple Health gelesen – nichts wird geschätzt oder gespeichert.
struct SessionDetailView: View {
    let session: ActivitySession
    /// Persönliche Bestgeschwindigkeit (m/s); ohne sie keine Sprintwerte.
    let best: Double?
    /// Zentrale HFmax (`AthleteReferences`, E35); nil = keine Zonen.
    let maxHR: Reference<Double>?
    /// Andere Einheiten – GPS-Fußballeinheiten daraus sind für den Heatmap-Vergleich wählbar.
    var others: [ActivitySession] = []
    @State private var heartRates: [(date: Date, bpm: Double)]?
    @State private var route: [SpeedSample]?
    /// Dieselbe Route als Positionen (Heatmap, Karte) mit Pausen und tatsächlichem Beginn/Ende – einmal gelesen.
    @State private var points: [RoutePoint]?
    @State private var pauses: [DateInterval] = []
    @State private var recording: DateInterval?
    @State private var unreadable = false

    var body: some View {
        List {
            Section {
                LabeledContent("Art", value: session.kind.isFootball ? session.kind.sessionType.title : session.title)
                LabeledContent("Quelle", value: session.source.title)
                LabeledContent("Datum", value: session.start.formatted(date: .complete, time: .omitted))
                LabeledContent("Zeit", value: session.start.formatted(date: .omitted, time: .shortened)
                               + (session.end.map { " – \($0.formatted(date: .omitted, time: .shortened))" } ?? ""))
                LabeledContent("Dauer", value: session.duration.map(Format.minutes) ?? "–")
                LabeledContent("Distanz", value: session.distance.map(Format.km) ?? "–")
                LabeledContent("Kalorien", value: session.energy.map { "\(Int($0)) kcal" } ?? "–")
            }
            Section("Belastung") {
                LabeledContent("RPE", value: session.rating.map { "\($0.rpe)/10" } ?? "–")
                LabeledContent("Session-RPE", value: sessionRPE)
                LabeledContent("HF-Belastung", value: Format.load(session.heartRate?.load))
            }
            Section {
                LabeledContent("Ø HF", value: Format.bpm(session.heartRate?.average))
                LabeledContent("Max HF", value: Format.bpm(session.heartRate?.max))
                zones(maxHR)
            } header: {
                Text("Herzfrequenz")
            } footer: {
                if let maxHR {
                    Text("Zonen nach Anteil an HFmax \(Int(maxHR.value.rounded())) bpm (\(maxHR.source.title)): Z1 ab 50 %, Z2 60 %, Z3 70 %, Z4 80 %, Z5 90 %. Lücken über 60 s zählen nicht.")
                }
            }
            if session.workoutID != nil {
                Section("GPS & Sprints") { gps }
            }
            if let points, !points.isEmpty, let recording {
                RouteHeatmapSection(session: session, points: points, pauses: pauses, recording: recording,
                                    others: others.filter { $0.id != session.id && $0.kind.isFootball && $0.workoutID != nil })
                HalfComparisonSection(session: session, points: points, pauses: pauses, recording: recording)
            }
            if let timeline = session.timeline, session.timelineAvailable {
                Section("Timeline") {
                    ForEach(Array(timeline.displayEntries.enumerated()), id: \.offset) { Text($0.element).monospacedDigit() }
                }
            }
        }
        .navigationTitle(session.title)
        .navigationBarTitleDisplayMode(.inline)
        .task(id: session.id) { await load() }
    }

    private var sessionRPE: String {
        guard let entry = session.load(.sessionRPE), let rpe = session.rating?.rpe, let minutes = session.minutes else { return "–" }
        return "\(Format.load(entry.load)) (RPE \(rpe) × \(Int(minutes)) min)"
    }

    @ViewBuilder
    private func zones(_ reference: Reference<Double>?) -> some View {
        if session.heartRate == nil {
            Text("Keine HF-Messung in dieser Einheit.").foregroundStyle(.secondary)
        } else if let reference {
            if let heartRates {
                let durations = HeartRateZone.durations(samples: heartRates, maxHR: reference.value)
                if durations.allSatisfy({ $0 == 0 }) {
                    Text("Keine HF-Werte in Apple Health.").foregroundStyle(.secondary)
                } else {
                    ForEach(Array(durations.enumerated().reversed()), id: \.offset) { index, seconds in
                        LabeledContent("Zone \(index + 1)", value: "\(Int((seconds / 60).rounded())) min")
                    }
                }
            } else if unreadable {
                Text("Apple Health nicht lesbar (iPhone entsperren).").foregroundStyle(.secondary)
            } else {
                ProgressView()
            }
        } else {
            Text("Keine Zonen: HFmax fehlt – Geburtsdatum in Apple Health oder im Profil eintragen.").foregroundStyle(.secondary)
        }
    }

    @ViewBuilder
    private var gps: some View {
        if let route {
            if route.isEmpty {
                Text("Keine Route gespeichert.").foregroundStyle(.secondary)
            } else {
                let stats = DeviceCheck.RouteStats(samples: route)
                LabeledContent("Routenpunkte", value: "\(stats.points)")
                LabeledContent("Mit Geschwindigkeit", value: stats.speedShare.map { "\(Int(($0 * 100).rounded())) %" } ?? "–")
                LabeledContent("Genauigkeit (Median)", value: stats.medianAccuracy.map { "~\(Int($0.rounded())) m" } ?? "–")
                if let best, session.kind.isFootball {
                    SprintReportView(report: SprintReport(session: session, samples: route, best: best), showsSession: false)
                } else {
                    LabeledContent("Höchstgeschwindigkeit", value: SpeedAnalysis(samples: route).maxSpeed.map { "\(Format.kmh($0)) km/h" } ?? "–")
                }
            }
        } else if unreadable {
            Text("Apple Health nicht lesbar (iPhone entsperren).").foregroundStyle(.secondary)
        } else {
            ProgressView()
        }
    }

    /// HF und Route getrennt: Scheitert eines, bleibt das andere sichtbar.
    private func load() async {
        do {
            if session.heartRate != nil, let end = session.end {
                heartRates = try await HeartRateReader.samples(from: session.start, to: end)
            }
        } catch {
            unreadable = true
        }
        do {
            if let id = session.workoutID {
                let stored = try await RouteReader.route(workoutID: id)
                let locations = stored?.locations ?? []
                route = locations.map {
                    SpeedSample(date: $0.timestamp, speed: $0.speed, speedAccuracy: $0.speedAccuracy, horizontalAccuracy: $0.horizontalAccuracy)
                }
                points = stored?.points ?? []
                pauses = stored?.pauses ?? []
                recording = stored?.recording
            }
        } catch {
            unreadable = true
        }
    }
}

/// HF-Werte eines Zeitraums aus Apple Health (alle Quellen; überlappende Quellen teilen sich die Zeit, nichts zählt doppelt).
nonisolated enum HeartRateReader {
    private static let healthStore = HKHealthStore()

    @concurrent static func samples(from start: Date, to end: Date) async throws -> [(date: Date, bpm: Double)] {
        try await HKSampleQueryDescriptor(
            predicates: [.quantitySample(type: HKQuantityType(.heartRate), predicate: HKQuery.predicateForSamples(withStart: start, end: end))],
            sortDescriptors: [SortDescriptor(\.startDate)]
        ).result(for: healthStore).map { ($0.startDate, $0.quantity.doubleValue(for: .bpm)) }
    }
}
