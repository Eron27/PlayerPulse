import Charts
import HealthKit
import SwiftUI

/// Alles zu einer Einheit (Tipp in der Historie oder auf „Letzte Einheit“). Nur Anzeige: Fehlendes steht als „–“,
/// HF-Zonen und GPS werden beim Öffnen aus Apple Health gelesen – nichts wird geschätzt oder gespeichert.
struct SessionDetailView: View {
    let session: ActivitySession
    /// Persönliche Bestgeschwindigkeit und Sprintbasis (E62); ohne sie keine Sprintwerte.
    let best: SprintStore.Best?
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
    @State private var comparing = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        // Reihenfolge (Phase 11.2/12.4, E53): Übersicht · Angaben & Timeline · Herzfrequenz · Belastung · Geschwindigkeit ·
        // Raum. Nur Darstellung – HF-, GPS- und Heatmap-Logik unverändert. Bewusst kein Abschnittswähler: sechs kurze
        // Abschnitte mit klaren Köpfen; die Heatmap lädt erst, wenn sichtbar – ein Sprung dorthin würde sie unfertig zeigen.
        List {
            summarySection
            ownSection
            if let timeline = session.timeline, session.timelineAvailable {
                timelineSection(timeline)
            }
            heartRateSection
            loadSection
            if session.workoutID != nil {
                Section {
                    gps
                } header: {
                    HStack {
                        Label("Geschwindigkeit & Sprints", systemImage: "bolt.fill")
                        Spacer()
                        InfoButton(explanation: Explanations.sprint)
                    }
                }
            }
            if let points, !points.isEmpty, let recording {
                RouteHeatmapSection(session: session, points: points, pauses: pauses, recording: recording,
                                    others: others.filter { $0.id != session.id && $0.kind.isFootball && $0.workoutID != nil },
                                    sprints: sprintReport,
                                    replay: route.map { ReplaySource(speeds: $0, heartRates: (heartRates ?? []).map { HeartRatePoint(date: $0.date, bpm: $0.bpm) },
                                                                     maxHR: maxHR?.value) })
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
        .sheet(isPresented: $comparing) {
            ComparisonPicker(session: session, others: others.filter { $0.id != session.id && $0.kind.isFootball })
        }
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
            if let pitch { LabeledContent("Platz", value: pitch.name.isEmpty ? String(localized: "Spielfeld") : pitch.name) }
            if let text = note?.note { Text(text).font(.subheadline) }
            if session.football == nil && note == nil && pitch == nil {
                Text(session.kind.isFootball ? String(localized: "Noch keine eigenen Angaben – über „Ergänzen“ RPE, Schwerpunkt, Position, Platz und Notiz eintragen.")
                                             : String(localized: "Noch keine eigenen Angaben – über „Ergänzen“ Schwerpunkt und Notiz eintragen."))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        } header: {
            Text("Deine Angaben")
        }
    }

    /// Übersicht: Art, Datum, Dauer als Hauptwert und nur die vorhandenen Kennzahlen – dazu Bewerten/Vergleichen.
    private var summarySection: some View {
        Section {
            VStack(alignment: .leading, spacing: Spacing.s) {
                // Ohne Dauer (Spiel ohne Uhr) kein „– min“: dann nur „–“.
                MetricHeader(value: session.duration.map { "\(Int($0 / 60))" } ?? "–", unit: session.duration == nil ? nil : "min",
                             title: session.kind.isFootball ? session.kind.sessionType.title : session.title,
                             subtitle: timeRange)
                let stats = [session.distance.map { (String(localized: "Distanz"), Format.km($0)) },
                             session.heartRate?.average.map { (String(localized: "Ø HF"), Format.bpm($0)) },
                             loadSummary.value == "–" ? nil : (loadSummary.label, loadSummary.value)].compactMap { $0 }
                if !stats.isEmpty {
                    StatRow {
                        ForEach(stats, id: \.0) { Stat(label: $0.0, value: $0.1) }
                    }
                }
            }
            .padding(.vertical, Spacing.xxs)
            LabeledContent("Quelle", value: session.source.title)
            if let energy = session.energy {
                HStack {
                    LabeledContent("Kalorien", value: String(localized: "\(Int(energy)) kcal"))
                    if let explanation = MetricTopic.energy.explanation {
                        InfoButton(explanation: explanation, context: MetricContext(value: String(localized: "\(Int(energy)) kcal")))
                    }
                }
            }
            if session.kind.isFootball {
                Button("Mit anderer Einheit vergleichen", systemImage: "rectangle.split.2x1") { comparing = true }
            }
        } header: {
            Text("Übersicht")
        }
    }

    /// Timeline kompakt (Phase 12.4): Kennzahlen aus der vorhandenen Timeline, darunter die Ereignisse wie bisher.
    private func timelineSection(_ timeline: MatchTimeline) -> some View {
        Section {
            let end = session.end ?? .now
            let halftime = timeline.firstHalfEnd.flatMap { first in timeline.secondHalfStart.map { $0.timeIntervalSince(first) } }
            let stats = [timeline.kickoff.map { (String(localized: "Anpfiff"), $0.formatted(date: .omitted, time: .shortened)) },
                         timeline.matchEnd.map { (String(localized: "Abpfiff"), $0.formatted(date: .omitted, time: .shortened)) },
                         timeline.playTime(at: end).map { (String(localized: "Nettospielzeit"), String(localized: "\(Int(($0 / 60).rounded())) min")) },
                         timeline.warmupDuration.flatMap { $0 > 0 ? (String(localized: "Aufwärmen"), String(localized: "\(Int(($0 / 60).rounded())) min")) : nil },
                         halftime.map { (String(localized: "Halbzeitpause"), String(localized: "\(Int(($0 / 60).rounded())) min")) },
                         pauses.isEmpty ? nil : (String(localized: "Pausen (Watch)"), String(localized: "\(pauses.count) · \(Int((pauses.reduce(0) { $0 + $1.duration } / 60).rounded())) min"))]
                .compactMap { $0 }
            if !stats.isEmpty {
                StatRow { ForEach(stats.prefix(3), id: \.0) { Stat(label: $0.0, value: $0.1) } }
                if stats.count > 3 {
                    StatRow { ForEach(stats.dropFirst(3), id: \.0) { Stat(label: $0.0, value: $0.1) } }
                }
            }
            ForEach(Array(timeline.displayEntries.enumerated()), id: \.offset) {
                Text($0.element).font(.ppSecondary.monospacedDigit())
            }
        } header: {
            // Vor Sprints und Heatmap: Sie erklärt die Trennung von Aufwärmen und Spielzeit.
            Label("Timeline", systemImage: "flag.checkered")
        }
    }

    /// Herzfrequenz: Ø/Max, Verlauf und Zonen als gestapelter Balken (Zeiten wie bisher berechnet).
    private var heartRateSection: some View {
        Section {
            if session.heartRate == nil {
                EmptyHint(.noData, title: String(localized: "Keine HF-Messung"), message: String(localized: "Diese Einheit hat keine Herzfrequenz – z. B. ohne Uhr aufgezeichnet."))
            } else {
                StatRow {
                    Stat(label: String(localized: "Ø HF"), value: Format.bpm(session.heartRate?.average))
                    Stat(label: String(localized: "Max HF"), value: Format.bpm(session.heartRate?.max))
                }
                heartRateChart
                zones(maxHR)
            }
        } header: {
            HStack {
                Label("Herzfrequenz", systemImage: "heart.fill").foregroundStyle(MetricKind.heartRate.color)
                Spacer()
                // Phase 12.6: ⓘ Herzfrequenz im Kopf (Ø, Max, HFmax), ⓘ Zonen direkt an der Zonenleiste.
                if let heartRate = MetricTopic.heartRate.explanation {
                    InfoButton(explanation: heartRate, context: session.heartRate.map { hr in
                        MetricContext(value: String(localized: "Ø \(Format.bpm(hr.average)) · Max \(Format.bpm(hr.max))"),
                                      usual: maxHR.map { String(localized: "HFmax \(Int($0.value.rounded())) bpm (\($0.source.title))") })
                    })
                }
            }
        } footer: {
            if let maxHR, session.heartRate != nil {
                // Schwellen und Lückenregel stehen im ⓘ der Zonen (Phase 12.11).
                Text("Zonen nach deiner HFmax \(Int(maxHR.value.rounded())) bpm")
            }
        }
    }

    /// Belastung: drei Messgrößen getrennt – Alternativen, nie verrechnet (E28). Ohne Bewertung direkt bewerten.
    private var loadSection: some View {
        Section {
            if session.load(.sessionRPE) == nil && session.heartRate?.load == nil && session.minutes == nil {
                EmptyHint(.noData, title: String(localized: "Keine Belastung erfasst"),
                          message: session.rating == nil ? String(localized: "Weder Bewertung noch HF oder Dauer.") : String(localized: "RPE \(session.rating?.rpe ?? 0)/10 – ohne Dauer keine Session-RPE."))
            } else {
                StatRow {
                    Stat(label: "Session-RPE", value: sessionRPE)
                    Stat(label: "HF-Belastung", value: Format.load(session.heartRate?.load))
                    Stat(label: String(localized: "Minuten"), value: session.minutes.map { "\(Int($0))" } ?? "–")
                }
            }
            if session.kind.isFootball && session.rating == nil {
                Button("Einheit bewerten (RPE)", systemImage: "hand.raised") { editing = true }
            }
        } header: {
            HStack {
                Label("Belastung", systemImage: "chart.bar.fill").foregroundStyle(MetricKind.load.color)
                Spacer()
                InfoButton(explanation: Explanations.rpe, context: MetricContext(
                    value: sessionRPE == "–" ? nil : "Session-RPE \(sessionRPE)",
                    caution: session.kind.isFootball && session.rating == nil ? String(localized: "Noch nicht bewertet") : nil))
            }
        } footer: {
            Text("Drei verschiedene Messgrößen – nie miteinander verrechnet. Die Wochenbelastung nutzt immer nur eine davon.")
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
                LineMark(x: .value(String(localized: "Zeit"), point.date), y: .value("HF", point.bpm))
                    .foregroundStyle(MetricKind.heartRate.color)
                    .interpolationMethod(.monotone)
            }
            .chartYScale(domain: .automatic(includesZero: false))
            .chartContainer(.regular, label: String(localized: "Herzfrequenzverlauf, \(Int(heartRates.map(\.bpm).min() ?? 0)) bis \(Int(heartRates.map(\.bpm).max() ?? 0)) bpm"))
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
        return (String(localized: "Belastung"), "–")
    }

    private var sessionRPE: String {
        guard let entry = session.load(.sessionRPE), let rpe = session.rating?.rpe, let minutes = session.minutes else { return "–" }
        return String(localized: "\(Format.load(entry.load)) (RPE \(rpe) × \(Int(minutes)) min)")
    }

    @ViewBuilder
    private func zones(_ reference: Reference<Double>?) -> some View {
        if let reference {
            if let heartRates {
                let durations = HeartRateZone.durations(samples: heartRates, maxHR: reference.value)
                if durations.allSatisfy({ $0 == 0 }) {
                    EmptyHint(.noData, title: String(localized: "Keine Zonen"), message: String(localized: "Keine HF-Werte in Apple Health für diese Einheit."))
                } else {
                    VStack(alignment: .leading, spacing: Spacing.xs) {
                        HStack {
                            Text("Zeit je Zone").font(.ppSecondary)
                            Spacer()
                            if let zones = MetricTopic.heartRateZones.explanation {
                                InfoButton(explanation: zones, context: MetricContext(value: String(localized: "HFmax \(Int(reference.value.rounded())) bpm · \(reference.source.title)")))
                            }
                        }
                        ZoneShareBar(durations: durations)
                    }
                }
            } else if unreadable {
                EmptyHint(.sourceUnavailable, title: String(localized: "Apple Health gerade nicht lesbar"), message: UserMessage.healthLocked)
            } else {
                LoadingState(text: String(localized: "Lade Herzfrequenz …"))
            }
        } else {
            EmptyHint(.notEnoughPersonalData, title: String(localized: "Keine Zonen"),
                      message: String(localized: "HFmax fehlt – Geburtsdatum in Apple Health oder im Profil eintragen."))
        }
    }

    /// Sprintauswertung wie bisher (E36) – dieselbe für „Geschwindigkeit & Sprints“ und die Sprints in der Heatmap (E61).
    private var sprintReport: SprintReport? {
        guard let route, !route.isEmpty, session.kind.isFootball, let best else { return nil }
        return SprintReport(session: session, samples: route, best: best.speed, sprintBase: best.sprintBase)
    }

    @ViewBuilder
    private var gps: some View {
        if let route {
            if route.isEmpty {
                EmptyHint(.noData, title: String(localized: "Keine GPS-Route"), message: UserMessage.noGPS)
            } else {
                let stats = DeviceCheck.RouteStats(samples: route)
                let report = sprintReport
                // Mit Sprintbericht dessen Wert (im Spiel nur Spielzeit) – nie stillschweigend der Wert der ganzen Route.
                let top = report.map(\.main.maxSpeed) ?? SpeedAnalysis(samples: route).maxSpeed
                let good = stats.medianAccuracy.map { $0 <= RouteQuality.limitedAccuracy } ?? false
                VStack(alignment: .leading, spacing: Spacing.xs) {
                    MetricHeader(value: top.map(Format.kmh) ?? "–", unit: "km/h", title: String(localized: "Höchstgeschwindigkeit"),
                                 subtitle: report.flatMap { $0.shareOfBest.map { String(localized: "\(Int(($0 * 100).rounded())) % deiner Bestleistung") } }
                                    ?? (report?.isSeparated == true ? String(localized: "nur Spielzeit") : nil))
                    StatusChip(status: good ? .good : .moderate,
                               title: "GPS " + (stats.medianAccuracy.map { String(localized: "~\(Int($0.rounded())) m") } ?? String(localized: "ohne Genauigkeit")) + (good ? String(localized: " · gut") : String(localized: " · eingeschränkt")),
                               symbol: "location.fill")
                }
                .padding(.vertical, Spacing.xxs)
                if let report {
                    SprintReportView(report: report, showsSession: false, showsHeadline: false)
                } else if session.kind.isFootball {
                    Text("Sprintwerte entstehen, sobald es eine persönliche Bestgeschwindigkeit gibt.").font(.ppFootnote).foregroundStyle(Palette.textSecondary)
                }
                // Technik eingeklappt.
                DisclosureGroup {
                    LabeledContent("Routenpunkte", value: "\(stats.points)")
                    LabeledContent("Mit Geschwindigkeit", value: stats.speedShare.map { String(localized: "\(Int(($0 * 100).rounded())) %") } ?? "–")
                    HStack {
                        Text("Was bedeutet das?")
                        Spacer()
                        InfoButton(explanation: Explanations.gpsQuality, context: stats.medianAccuracy.map {
                            MetricContext(value: String(localized: "Median ~\(Int($0.rounded())) m"), status: good ? "gut" : String(localized: "eingeschränkt"))
                        })
                    }
                } label: {
                    Text("GPS-Details").font(.ppSecondary)
                }
            }
        } else if unreadable {
            EmptyHint(.sourceUnavailable, title: String(localized: "Apple Health gerade nicht lesbar"), message: UserMessage.healthLocked)
        } else {
            LoadingState(text: String(localized: "Lade GPS-Route …"))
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

/// HF-Zonen als gestapelter Balken (Phase 12.4) – Z1–Z5 in der festen Zonenskala, darunter Zeit und Anteil je Zone.
/// Die Zeiten kommen fertig aus `HeartRateZone.durations`; der Anteil ist nur ihre Aufteilung (Summe = 100 %).
struct ZoneShareBar: View {
    /// Sekunden je Zone, Index 0 = Z1.
    let durations: [TimeInterval]

    var body: some View {
        let total = durations.reduce(0, +)
        VStack(alignment: .leading, spacing: Spacing.xs) {
            GeometryReader { proxy in
                HStack(spacing: 2) {
                    ForEach(durations.indices, id: \.self) { index in
                        if durations[index] > 0 {
                            Rectangle()
                                .fill(HeartRateZonePalette.color(index + 1))
                                .frame(width: max(2, (proxy.size.width - 8) * durations[index] / max(total, 1)))
                        }
                    }
                }
                .clipShape(.rect(cornerRadius: Radius.chip))
            }
            .frame(height: 16)
            .accessibilityHidden(true)
            ForEach(durations.indices.reversed(), id: \.self) { index in
                HStack {
                    Circle().fill(HeartRateZonePalette.color(index + 1)).frame(width: 10, height: 10).accessibilityHidden(true)
                    Text("Zone \(index + 1)").font(.ppSecondary)
                    Spacer()
                    Text("\(Int((durations[index] / 60).rounded())) min · \(total > 0 ? Int((durations[index] / total * 100).rounded()) : 0) %")
                        .font(.ppSecondary.monospacedDigit())
                        .foregroundStyle(Palette.textSecondary)
                }
                .accessibilityElement(children: .combine)
            }
        }
        .padding(.vertical, Spacing.xxs)
    }
}
