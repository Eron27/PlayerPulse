import HealthKit
import SwiftUI
import WatchKit

struct ContentView: View {
    @Bindable private var manager = WorkoutManager.shared

    var body: some View {
        Group {
            switch manager.phase {
            case .idle, .starting: StartView()
            case .running: LiveView()
            case .rating: RatingView()
            case .summary(let summary): SummaryView(summary: summary)
            }
        }
        .alert("Fehler", isPresented: Binding(get: { manager.errorMessage != nil }, set: { if !$0 { manager.errorMessage = nil } })) {
            Button("OK") {}
        } message: {
            Text(manager.errorMessage ?? "")
        }
    }
}

private struct StartView: View {
    private let manager = WorkoutManager.shared

    var body: some View {
        ScrollView {
            VStack(spacing: 8) {
                Text("Fußball starten").font(.headline)
                ForEach(SessionType.allCases) { type in
                    Button {
                        Task { await manager.start(type) }
                    } label: {
                        Label(type.title, systemImage: type.symbol)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .buttonStyle(.bordered)
                    .tint(type == .training ? .green : .primary)
                }
                SyncStatus()
                    .padding(.top, 4)
            }
        }
        .disabled(manager.phase.isStarting)
    }
}

/// Gerätetest: Was wartet noch auf die Übertragung ans iPhone? (Ausgang, E10/E30)
private struct SyncStatus: View {
    var body: some View {
        let ratings = Outboxes.feedback.pending.count
        let timelines = Outboxes.timeline.pending.count
        Group {
            if ratings + timelines == 0 {
                Label("Alles ans iPhone übertragen", systemImage: "checkmark.icloud")
            } else {
                Label("Wartet aufs iPhone: " + [
                    ratings > 0 ? "\(ratings) \(ratings == 1 ? "Bewertung" : "Bewertungen")" : nil,
                    timelines > 0 ? "\(timelines) \(timelines == 1 ? "Timeline" : "Timelines")" : nil,
                ].compactMap { $0 }.joined(separator: ", "), systemImage: "arrow.triangle.2.circlepath")
            }
        }
        .font(.caption2)
        .foregroundStyle(.secondary)
    }
}

/// Live wie in der Workout-App: in der Mitte die Messwerte, links (wischen) die Steuerung. Beenden nur dort und nur mit
/// Bestätigung – ein Schweißtropfen oder ein Ellbogen im Zweikampf beendet nie ein Training.
private struct LiveView: View {
    private enum Page { case controls, metrics }
    @State private var page = Page.metrics

    var body: some View {
        TabView(selection: $page) {
            ControlsPage { page = .metrics }.tag(Page.controls)
            MetricsPage().tag(Page.metrics)
        }
        .tabViewStyle(.page)
    }
}

/// Sperren, Pause/Fortsetzen, Beenden – getrennt, groß, mit Beschriftung.
private struct ControlsPage: View {
    let showMetrics: () -> Void
    private let manager = WorkoutManager.shared
    @State private var confirmEnd = false

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                control("Sperren", "drop.fill", .cyan) {
                    WKInterfaceDevice.current().enableWaterLock()
                    showMetrics()
                }
                control(manager.isPaused ? "Fortsetzen" : "Pause", manager.isPaused ? "arrow.clockwise" : "pause.fill", .yellow) {
                    manager.togglePause()
                }
            }
            control("Beenden", "xmark", .red) { confirmEnd = true }
        }
        .confirmationDialog(manager.timeline == nil ? "Training beenden?" : "Spiel beenden?", isPresented: $confirmEnd) {
            if manager.timeline?.kickoff != nil {
                Button("Abpfiff & speichern", role: .destructive) { manager.endMatch() }
                // Ausgewechselt, verletzt, abgebrochen: kein falscher Abpfiff in den Daten.
                Button("Beenden ohne Abpfiff") { manager.end() }
            } else {
                // Training – oder Spiel noch ohne Anpfiff (ausgefallen, nur aufgewärmt): nichts erfinden.
                Button("Beenden & speichern", role: .destructive) { manager.end() }
            }
        }
    }

    private func control(_ title: String, _ symbol: String, _ color: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: symbol).font(.title2)
                Text(title).font(.caption2)
            }
            .frame(maxWidth: .infinity, minHeight: 56)
        }
        .buttonStyle(.bordered)
        .tint(color)
    }
}

/// Gut lesbar im Lauf: Dauer groß, HF mit Zone, Distanz, Geschwindigkeit. Im Spiel oben Phase, Spieluhr und der nächste
/// Phasen-Button (Anpfiff/Halbzeit/2. Halbzeit).
private struct MetricsPage: View {
    private let manager = WorkoutManager.shared

    var body: some View {
        ScrollView {
            TimelineView(.periodic(from: .now, by: 1)) { context in
                metrics(at: max(context.date, .now))
            }
        }
    }

    private func metrics(at now: Date) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            if let timeline = manager.timeline {
                MatchControls(timeline: timeline, now: now)
            } else {
                Label(manager.sessionType.title, systemImage: manager.sessionType.symbol)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            Text(Duration.seconds(manager.builder?.elapsedTime(at: now) ?? 0).formatted(.time(pattern: .hourMinuteSecond)))
                .font(.system(manager.timeline == nil ? .title : .title3, design: .rounded).monospacedDigit())
                .foregroundStyle(manager.isPaused ? Color.secondary : Color.yellow)
            if manager.isPaused {
                Text("Pausiert – links fortsetzen").font(.footnote).foregroundStyle(.yellow)
            }
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Image(systemName: "heart.fill").foregroundStyle(.red)
                Text(manager.heartRate > 0 ? "\(Int(manager.heartRate))" : "--")
                Text("bpm").font(.footnote).foregroundStyle(.secondary)
                if let zone = manager.maxHRReference.flatMap({ HeartRateZone.zone(bpm: manager.heartRate, maxHR: $0.value) }) {
                    Text("Z\(zone)").font(.footnote.bold()).foregroundStyle(Self.color(zone))
                }
            }
            Text(Format.km(manager.distance))
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(manager.currentSpeed.map(Format.kmh) ?? "--")
                Text("km/h").font(.footnote).foregroundStyle(.secondary)
                if let top = manager.topSpeed {
                    Text("Top \(Format.kmh(top))").font(.footnote).foregroundStyle(.secondary)
                }
            }
        }
        .font(.system(.title3, design: .rounded).monospacedDigit())
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private static func color(_ zone: Int) -> Color {
        switch zone {
        case 1: .gray
        case 2: .blue
        case 3: .green
        case 4: .orange
        default: .red
        }
    }
}

/// Spiel: Phase, Uhr (Aufwärmen: seit Workout-Start; Spiel: Nettospielzeit; Halbzeit: deren Dauer) und je Phase nur der
/// passende Button. Vor dem Anpfiff steht „Anpfiff“ allein und groß – erst er startet die Spielzeit (E31).
private struct MatchControls: View {
    let timeline: MatchTimeline
    /// Nach einem Tipp sofort die neue Phase zeigen, nicht erst beim nächsten Sekundentakt.
    let now: Date
    private let manager = WorkoutManager.shared

    var body: some View {
        let phase = timeline.phase(at: now)
        VStack(alignment: .leading, spacing: 4) {
            Text(Self.title(phase))
                .font(.footnote)
                .foregroundStyle(.secondary)
            Text(Duration.seconds(Self.clock(timeline, phase, at: now)).formatted(.time(pattern: .minuteSecond)))
                .font(.system(.title, design: .rounded).monospacedDigit())
                .foregroundStyle(phase == .halftime ? .orange : phase == .warmup || phase == .notStarted ? .secondary : .yellow)
            Group {
                switch phase {
                case .notStarted, .warmup:
                    Button("Anpfiff") { manager.mark(.matchStart) }.tint(.green)
                case .halftime:
                    Button("2. Halbzeit") { manager.mark(.secondHalfStart) }.tint(.green)
                case .firstHalf:
                    Button("Halbzeit") { manager.mark(.firstHalfEnd) }.tint(.orange)
                case .secondHalf, .ended:
                    EmptyView()
                }
            }
            .buttonStyle(.bordered)
            .font(.headline)
        }
    }

    private static func title(_ phase: MatchTimeline.Phase) -> String {
        switch phase {
        case .notStarted, .warmup: "Aufwärmen"
        case .firstHalf: "Spiel läuft · 1. Halbzeit"
        case .halftime: "Halbzeitpause"
        case .secondHalf: "Spiel läuft · 2. Halbzeit"
        case .ended: "Abpfiff"
        }
    }

    private static func clock(_ timeline: MatchTimeline, _ phase: MatchTimeline.Phase, at date: Date) -> TimeInterval {
        if phase == .halftime, let firstHalfEnd = timeline.firstHalfEnd { return date.timeIntervalSince(firstHalfEnd) }
        if phase == .warmup, let warmupStart = timeline.warmupStart { return date.timeIntervalSince(warmupStart) }
        return timeline.playTime(at: date) ?? 0
    }
}

private struct RatingView: View {
    private let manager = WorkoutManager.shared
    private let columns = Array(repeating: GridItem(.flexible(), spacing: 6), count: 3)

    var body: some View {
        ScrollView {
            VStack(spacing: 8) {
                Text("Wie anstrengend war diese Einheit?")
                    .font(.headline)
                    .multilineTextAlignment(.center)
                Text("1 sehr leicht · 10 maximal")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                LazyVGrid(columns: columns, spacing: 6) {
                    ForEach(Array(TrainingFeedback.rpeRange), id: \.self) { value in
                        Button("\(value)") { manager.rate(value) }
                            .font(.system(.title2, design: .rounded).bold().monospacedDigit())
                            .buttonStyle(.bordered)
                            .tint(Self.color(for: value))
                    }
                }
                Button("Überspringen") { manager.rate(nil) }
                    .font(.footnote)
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                    .padding(.top, 4)
            }
        }
    }

    private static func color(for value: Int) -> Color {
        switch value {
        case ...3: .green
        case ...6: .yellow
        case ...8: .orange
        default: .red
        }
    }
}

private struct SummaryView: View {
    let summary: WorkoutManager.Summary

    var body: some View {
        List {
            Section(summary.type.title) {
                LabeledContent("Dauer", value: Format.minutes(summary.duration))
                LabeledContent("Distanz", value: Format.km(summary.distance))
                LabeledContent("Ø Tempo", value: summary.averageSpeed.formatted(.number.precision(.fractionLength(1))) + " km/h")
                LabeledContent("Max HF", value: Format.bpm(summary.maxHR))
                LabeledContent("Ø HF", value: Format.bpm(summary.averageHR))
                LabeledContent("Kalorien", value: "\(Int(summary.energy)) kcal")
                LabeledContent("Belastung", value: Format.load(summary.load))
                if let rpe = summary.rpe {
                    LabeledContent("Eigene Einschätzung", value: "\(rpe)/10")
                }
                // Gerätetest: Wurde eine Route aufgezeichnet?
                LabeledContent("GPS", value: summary.gpsAllowed ? (summary.gpsPoints > 0 ? "\(summary.gpsPoints) Punkte" : "keine Punkte")
                                                                : "keine Berechtigung")
            }
            if let timeline = summary.timeline, !timeline.displayEntries.isEmpty {
                Section("Timeline") {
                    ForEach(Array(timeline.displayEntries.enumerated()), id: \.offset) { Text($0.element) }
                }
            }
            Button("Fertig") { WorkoutManager.shared.reset() }
        }
    }
}

private extension WorkoutManager.Phase {
    var isStarting: Bool {
        if case .starting = self { true } else { false }
    }
}

#Preview {
    ContentView()
}
