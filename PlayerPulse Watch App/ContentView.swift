import HealthKit
import SwiftUI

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

private struct LiveView: View {
    private let manager = WorkoutManager.shared
    @State private var confirmEnd = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 4) {
                if let timeline = manager.timeline {
                    MatchControls(timeline: timeline, confirmEnd: $confirmEnd)
                } else {
                    Label(manager.sessionType.title, systemImage: manager.sessionType.symbol)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    TimelineView(.periodic(from: .now, by: 1)) { _ in
                        Text(Duration.seconds(manager.builder?.elapsedTime ?? 0).formatted(.time(pattern: .hourMinuteSecond)))
                            .font(.system(.title, design: .rounded).monospacedDigit())
                            .foregroundStyle(.yellow)
                    }
                }
                Label("\(Int(manager.heartRate)) bpm", systemImage: "heart.fill")
                    .foregroundStyle(.red)
                Text(Format.km(manager.distance))
                Text("\(Int(manager.energy)) kcal")
                Text("Belastung \(Int(manager.load))")
                    .foregroundStyle(.green)
                if manager.timeline == nil {
                    Button("Beenden", role: .destructive) { confirmEnd = true }
                        .padding(.top, 8)
                }
            }
            .font(.system(.title3, design: .rounded).monospacedDigit())
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .confirmationDialog(manager.timeline == nil ? "Training beenden?" : "Spiel beenden?", isPresented: $confirmEnd) {
            if manager.timeline == nil {
                Button("Beenden & speichern", role: .destructive) { manager.end() }
            } else if manager.timeline?.kickoff == nil {
                // Noch kein Anpfiff (Spiel ausgefallen, nur aufgewärmt): nichts erfinden.
                Button("Beenden & speichern", role: .destructive) { manager.end() }
            } else {
                Button("Abpfiff & speichern", role: .destructive) { manager.endMatch() }
                // Ausgewechselt, verletzt, abgebrochen: kein falscher Abpfiff in den Daten.
                Button("Beenden ohne Abpfiff") { manager.end() }
            }
        }
    }
}

/// Spiel: Phase, Uhr (Aufwärmen: seit Workout-Start; Spiel: Nettospielzeit; Halbzeit: deren Dauer) und je Phase nur die
/// passenden Buttons. Vor dem Anpfiff steht „Anpfiff“ allein und groß – erst er startet die Spielzeit (E31).
private struct MatchControls: View {
    let timeline: MatchTimeline
    @Binding var confirmEnd: Bool
    private let manager = WorkoutManager.shared

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            // Nach einem Tipp sofort die neue Phase zeigen, nicht erst beim nächsten Sekundentakt.
            let now = max(context.date, .now)
            let phase = timeline.phase(at: now)
            VStack(alignment: .leading, spacing: 6) {
                Text(Self.title(phase))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                Text(Duration.seconds(Self.clock(timeline, phase, at: now)).formatted(.time(pattern: .minuteSecond)))
                    .font(.system(.title, design: .rounded).monospacedDigit())
                    .foregroundStyle(phase == .halftime ? .orange : phase == .warmup || phase == .notStarted ? .secondary : .yellow)
                HStack(spacing: 6) {
                    switch phase {
                    case .notStarted, .warmup:
                        Button("Anpfiff") { manager.mark(.matchStart) }
                            .tint(.green)
                            .font(.headline)
                    case .halftime:
                        Button("2. Halbzeit") { manager.mark(.secondHalfStart) }.tint(.green)
                    case .firstHalf:
                        Button("Halbzeit") { manager.mark(.firstHalfEnd) }.tint(.orange)
                        Button("Pause") { manager.mark(.pause) }
                    case .secondHalf:
                        Button("Pause") { manager.mark(.pause) }
                    case .ended:
                        EmptyView()
                    }
                }
                .buttonStyle(.bordered)
                .font(.footnote.bold())
                Button("Ende", role: .destructive) { confirmEnd = true }
                    .buttonStyle(.bordered)
                    .font(.footnote.bold())
            }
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
