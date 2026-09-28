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
            }
        }
        .disabled(manager.phase.isStarting)
    }
}

private struct LiveView: View {
    private let manager = WorkoutManager.shared
    @State private var confirmEnd = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 4) {
                Label(manager.sessionType.title, systemImage: manager.sessionType.symbol)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                TimelineView(.periodic(from: .now, by: 1)) { _ in
                    Text(Duration.seconds(manager.builder?.elapsedTime ?? 0).formatted(.time(pattern: .hourMinuteSecond)))
                        .font(.system(.title, design: .rounded).monospacedDigit())
                        .foregroundStyle(.yellow)
                }
                Label("\(Int(manager.heartRate)) bpm", systemImage: "heart.fill")
                    .foregroundStyle(.red)
                Text(Format.km(manager.distance))
                Text("\(Int(manager.energy)) kcal")
                Text("Belastung \(Int(manager.load))")
                    .foregroundStyle(.green)
                Button("Beenden", role: .destructive) { confirmEnd = true }
                    .padding(.top, 8)
            }
            .font(.system(.title3, design: .rounded).monospacedDigit())
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .confirmationDialog("Training beenden?", isPresented: $confirmEnd) {
            Button("Beenden & speichern", role: .destructive) { manager.end() }
        }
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
