import SwiftUI

struct HistoryView: View {
    let store: TrainingStore

    var body: some View {
        NavigationStack {
            TrainingsContainer(store: store) {
                List(store.trainings) { training in
                    TrainingRow(training: training)
                }
            }
            .navigationTitle("Historie")
        }
    }
}

private struct TrainingRow: View {
    let training: Training

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 4) {
                Text(training.title).font(.headline)
                Text(training.date.formatted(.dateTime.weekday(.abbreviated).day().month().year().hour().minute()))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                Text([
                    Format.minutes(training.duration),
                    Format.km(training.distance),
                    "\(Int(training.energy)) kcal",
                    "Ø \(Format.bpm(training.averageHR))",
                ].joined(separator: " · "))
                .font(.footnote.monospacedDigit())
            }
            Spacer()
            VStack(alignment: .trailing) {
                Text(Format.load(training.load))
                    .font(.title3.bold().monospacedDigit())
                    .foregroundStyle(.green)
                Text("Belastung")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 4)
    }
}
