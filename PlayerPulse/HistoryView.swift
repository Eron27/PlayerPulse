import SwiftUI

struct HistoryView: View {
    let store: TrainingStore

    var body: some View {
        NavigationStack {
            TrainingsContainer(store: store) {
                List(store.trainings) { training in
                    TrainingRow(training: training, rpe: FeedbackStore.shared.feedback[training.id]?.rpe)
                }
            }
            .navigationTitle("Historie")
        }
    }
}

private struct TrainingRow: View {
    let training: Training
    /// Eigene Einschätzung; fehlt bei älteren oder nicht bewerteten Einheiten.
    let rpe: Int?

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 4) {
                Label(training.type.title, systemImage: training.type.symbol).font(.headline)
                Text(training.date.formatted(.dateTime.weekday(.wide).day().month().year().hour().minute()))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Text([
                    Format.minutes(training.duration),
                    Format.km(training.distance),
                    "\(Int(training.energy)) kcal",
                    "Ø \(Format.bpm(training.averageHR))",
                ].joined(separator: " · "))
                .font(.footnote.monospacedDigit())
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            }
            Spacer()
            VStack(alignment: .trailing) {
                Text(Format.load(training.load))
                    .font(.title3.bold().monospacedDigit())
                    .foregroundStyle(.green)
                Text("Belastung")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                if let rpe {
                    Text("\(rpe)/10")
                        .font(.headline.monospacedDigit())
                        .padding(.top, 4)
                    Text("Einschätzung")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(.vertical, 4)
    }
}
