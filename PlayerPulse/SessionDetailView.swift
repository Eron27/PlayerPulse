import Charts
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
    @State private var editing = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        // Reihenfolge (Phase 11.2): A Zusammenfassung · eigene Angaben/Timeline · B Herzfrequenz · C Belastung ·
        // D Geschwindigkeit · E Raum. Nur Darstellung – HF-, GPS- und Heatmap-Logik unverändert.
        List {
            Section {
                VStack(alignment: .leading, spacing: 12) {
                    // Wichtigste Kennzahl einer Einheit: ihre Dauer; Art und Zeitraum direkt darunter.
                    MetricHeader(value: session.duration.map { "\(Int($0 / 60))" } ?? "–", unit: "min",
                                 title: session.kind.isFootball ? session.kind.sessionType.title : session.title,
                                 subtitle: timeRange)
                    StatRow {
                        Stat(label: "Distanz", value: session.distance.map(Format.km) ?? "–")
                        Stat(label: "Ø HF", value: Format.bpm(session.heartRate?.average))
                        Stat(label: loadSummary.label, value: loadSummary.value)
                    }
                }
                .padding(.vertical, 4)
                LabeledContent("Quelle", value: session.source.title)
                LabeledContent("Kalorien", value: session.energy.map { "\(Int($0)) kcal" } ?? "–")
            } header: {
                Text("Zusammenfassung")
            }
            ownSection
            if let timeline = session.timeline, session.timelineAvailable {
                // Vor Sprints und Heatmap: Sie erklärt die Trennung von Aufwärmen und Spielzeit.
                Section("Timeline") {
                    ForEach(Array(timeline.displayEntries.enumerated()), id: \.offset) { Text($0.element).monospacedDigit() }
                }
            }
            Section {
                LabeledContent("Ø HF", value: Format.bpm(session.heartRate?.average))
                LabeledContent("Max HF", value: Format.bpm(session.heartRate?.max))
                heartRateChart
                zones(maxHR)
            } header: {
                Text("Herzfrequenz")
            } footer: {
                if let maxHR {
                    Text("Zonen nach Anteil an HFmax \(Int(maxHR.value.rounded())) bpm (\(maxHR.source.title)): Z1 ab 50 %, Z2 60 %, Z3 70 %, Z4 80 %, Z5 90 %. Lücken über 60 s zählen nicht.")
                }
            }
            Section {
                LabeledContent("RPE", value: session.rating.map { "\($0.rpe)/10" } ?? "–")
                LabeledContent("Session-RPE", value: sessionRPE)
                LabeledContent("HF-Belastung", value: Format.load(session.heartRate?.load))
            } header: {
                HStack {
                    Text("Belastung")
                    Spacer()
                    InfoButton(explanation: Explanations.rpe)
                }
            } footer: {
                Text("Session-RPE und HF-Belastung sind verschiedene Messgrößen und werden nie verrechnet.")
            }
            if session.workoutID != nil {
                Section {
                    gps
                } header: {
                    HStack {
                        Text("Geschwindigkeit & Sprints")
                        Spacer()
                        InfoButton(explanation: Explanations.sprint)
                    }
                }
            }
            if let points, !points.isEmpty, let recording {
                RouteHeatmapSection(session: session, points: points, pauses: pauses, recording: recording,
                                    others: others.filter { $0.id != session.id && $0.kind.isFootball && $0.workoutID != nil })
                HalfComparisonSection(session: session, points: points, pauses: pauses, recording: recording)
            }
        }
        .navigationTitle(session.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button("Ergänzen", systemImage: "square.and.pencil") { editing = true }
            }
            ToolbarItem(placement: .secondaryAction) {
                Button("Ausblenden", systemImage: "eye.slash") {
                    HiddenWorkouts.shared.hide(session.id)
                    dismiss()
                }
            }
        }
        .sheet(isPresented: $editing) { SessionEditForm(session: session) }
        .task(id: session.id) { await load() }
    }

    /// Eigene Angaben (E43) und – bei Spielen – die Spieldaten; Health-Werte bleiben unberührt.
    @ViewBuilder
    private var ownSection: some View {
        let note = SessionNoteStore.shared.notes[session.id]
        let pitch = PitchStore.shared.pitch(for: session.id)
        Section {
            if let football = session.football {
                if let opponent = football.opponent { LabeledContent("Gegner", value: opponent) }
                if let goals = football.teamGoals, let conceded = football.goalsConceded {
                    LabeledContent("Ergebnis", value: "\(goals):\(conceded)" + (football.result.map { " · \($0.title)" } ?? ""))
                }
                if let minutes = football.minutesPlayed { LabeledContent("Einsatz", value: "\(minutes) min" + (football.role.map { " · \($0.title)" } ?? "")) }
                if let position = football.position { LabeledContent("Position", value: Self.position(position)) }
                if football.goals != nil || football.assists != nil {
                    LabeledContent("Tore / Vorlagen", value: "\(football.goals ?? 0) / \(football.assists ?? 0)")
                }
                if let notes = football.notes, !notes.isEmpty { Text(notes).font(.subheadline) }
            }
            if let position = note?.position { LabeledContent("Position", value: Self.position(position)) }
            if let tags = note?.tags, !tags.isEmpty { LabeledContent("Schwerpunkt", value: tags.map(\.title).joined(separator: ", ")) }
            if let pitch { LabeledContent("Platz", value: pitch.name.isEmpty ? "Spielfeld" : pitch.name) }
            if let text = note?.note { Text(text).font(.subheadline) }
            if session.football == nil && note == nil && pitch == nil {
                Text(session.kind.isFootball ? "Noch keine eigenen Angaben – über „Ergänzen“ RPE, Schwerpunkt, Position, Platz und Notiz eintragen."
                                             : "Noch keine eigenen Angaben – über „Ergänzen“ Schwerpunkt und Notiz eintragen.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        } header: {
            Text("Deine Angaben")
        }
    }

    private static func position(_ code: String) -> String {
        PlayerProfile.positionTitles[code].map { "\(code) · \($0)" } ?? code
    }

    /// HF-Verlauf aus den ohnehin geladenen Werten; höchstens ~300 Punkte, damit die Ansicht flüssig bleibt.
    @ViewBuilder
    private var heartRateChart: some View {
        if let heartRates, heartRates.count > 1 {
            let step = max(1, heartRates.count / 300)
            let points = stride(from: 0, to: heartRates.count, by: step).map { heartRates[$0] }
            Chart(points, id: \.date) { point in
                LineMark(x: .value("Zeit", point.date), y: .value("HF", point.bpm))
                    .foregroundStyle(MetricKind.heartRate.color)
                    .interpolationMethod(.monotone)
            }
            .chartYScale(domain: .automatic(includesZero: false))
            .chartContainer(.regular, label: "Herzfrequenzverlauf, \(Int(heartRates.map(\.bpm).min() ?? 0)) bis \(Int(heartRates.map(\.bpm).max() ?? 0)) bpm")
        }
    }

    /// „Montag, 5. Oktober 2026 um 18:42 – 19:45“ – Wochentag bleibt sichtbar wie bisher.
    private var timeRange: String {
        session.start.formatted(date: .complete, time: .shortened)
            + (session.end.map { " – \($0.formatted(date: .omitted, time: .shortened))" } ?? "")
    }

    /// Belastung in der Zusammenfassung: Session-RPE, sonst HF-Belastung – jeweils mit ihrem Namen, nie gemischt (E28).
    private var loadSummary: (label: String, value: String) {
        if let entry = session.load(.sessionRPE) { return ("Session-RPE", Format.load(entry.load)) }
        if let load = session.heartRate?.load { return ("HF-Belastung", Format.load(load)) }
        return ("Belastung", "–")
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
                Text(UserMessage.healthLocked).foregroundStyle(.secondary)
            } else {
                LoadingState(text: "Lade Apple-Health-Daten …")
            }
        } else {
            Text("Keine Zonen: HFmax fehlt – Geburtsdatum in Apple Health oder im Profil eintragen.").foregroundStyle(.secondary)
        }
    }

    @ViewBuilder
    private var gps: some View {
        if let route {
            if route.isEmpty {
                Text(UserMessage.noGPS).foregroundStyle(.secondary)
            } else {
                let stats = DeviceCheck.RouteStats(samples: route)
                if let best, session.kind.isFootball {
                    SprintReportView(report: SprintReport(session: session, samples: route, best: best), showsSession: false)
                } else {
                    LabeledContent("Höchstgeschwindigkeit", value: SpeedAnalysis(samples: route).maxSpeed.map { "\(Format.kmh($0)) km/h" } ?? "–")
                }
                // Technik eingeklappt – eine Zeile GPS-Qualität bleibt sichtbar.
                DisclosureGroup {
                    LabeledContent("Routenpunkte", value: "\(stats.points)")
                    LabeledContent("Mit Geschwindigkeit", value: stats.speedShare.map { "\(Int(($0 * 100).rounded())) %" } ?? "–")
                    HStack {
                        Text("Was bedeutet das?")
                        Spacer()
                        InfoButton(explanation: Explanations.gpsQuality)
                    }
                } label: {
                    LabeledContent("GPS-Qualität", value: stats.medianAccuracy.map { "Genauigkeit ~\(Int($0.rounded())) m" } ?? "–")
                }
            }
        } else if unreadable {
            Text(UserMessage.healthLocked).foregroundStyle(.secondary)
        } else {
            LoadingState(text: "Lade GPS-Route …")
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
