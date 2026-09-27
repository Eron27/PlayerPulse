import HealthKit
import SwiftUI

struct ContentView: View {
    @Bindable private var manager = WorkoutManager.shared

    var body: some View {
        Group {
            switch manager.phase {
            case .idle, .starting: StartView()
            case .running: LiveView()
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
        VStack(spacing: 12) {
            Text("PlayerPulse").font(.headline)
            Button {
                Task { await manager.start() }
            } label: {
                Label("Fußball starten", systemImage: "soccerball")
            }
            .buttonStyle(.borderedProminent)
            .tint(.green)
            .disabled(manager.phase.isStarting)
        }
    }
}

private struct LiveView: View {
    private let manager = WorkoutManager.shared
    @State private var confirmEnd = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 4) {
                TimelineView(.periodic(from: .now, by: 1)) { _ in
                    Text(Duration.seconds(manager.builder?.elapsedTime ?? 0).formatted(.time(pattern: .hourMinuteSecond)))
                        .font(.system(.title, design: .rounded).monospacedDigit())
                        .foregroundStyle(.yellow)
                }
                Label("\(Int(manager.heartRate)) bpm", systemImage: "heart.fill")
                    .foregroundStyle(.red)
                Text(kilometers(manager.distance))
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

private struct SummaryView: View {
    let summary: WorkoutManager.Summary

    var body: some View {
        List {
            Section(summary.title) {
                LabeledContent("Dauer", value: "\(Int(summary.duration / 60)) min")
                LabeledContent("Distanz", value: kilometers(summary.distance))
                LabeledContent("Ø Tempo", value: summary.averageSpeed.formatted(.number.precision(.fractionLength(1))) + " km/h")
                LabeledContent("Max HF", value: bpm(summary.maxHR))
                LabeledContent("Ø HF", value: bpm(summary.averageHR))
                LabeledContent("Kalorien", value: "\(Int(summary.energy)) kcal")
                LabeledContent("Belastung", value: "\(Int(summary.load))")
            }
            Button("Fertig") { WorkoutManager.shared.reset() }
        }
    }

    private func bpm(_ value: Double?) -> String {
        value.map { "\(Int($0)) bpm" } ?? "–"
    }
}

private func kilometers(_ meters: Double) -> String {
    (meters / 1000).formatted(.number.precision(.fractionLength(2))) + " km"
}

private extension WorkoutManager.Phase {
    var isStarting: Bool {
        if case .starting = self { true } else { false }
    }
}

#Preview {
    ContentView()
}
