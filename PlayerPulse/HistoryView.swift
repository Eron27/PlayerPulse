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
                RatingMenu(training: training, current: rpe)
                    .padding(.top, 2)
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

/// Nachtragen oder Ändern der eigenen Einschätzung. Speichert als iPhone-Bewertung mit neuem Zeitstempel –
/// dadurch gewinnt sie gegen spätere Duplikate der älteren Watch-Bewertung.
private struct RatingMenu: View {
    let training: Training
    let current: Int?

    private static let anchors = [1: "sehr leicht", 3: "moderat", 5: "schwer", 7: "sehr schwer", 10: "maximal"]

    var body: some View {
        HStack(spacing: 8) {
            Text(current.map { "Eigene Einschätzung \($0)/10" } ?? "Keine Einschätzung vorhanden")
                .font(.footnote)
                .foregroundStyle(current == nil ? .secondary : .primary)
            Menu(current == nil ? "Bewerten" : "Ändern") {
                ForEach(TrainingFeedback.rpeRange.reversed(), id: \.self) { value in
                    Button {
                        rate(value)
                    } label: {
                        if value == current {
                            Label(title(value), systemImage: "checkmark")
                        } else {
                            Text(title(value))
                        }
                    }
                }
            }
            .font(.footnote.bold())
        }
    }

    private func title(_ value: Int) -> String {
        Self.anchors[value].map { "\(value) – \($0)" } ?? "\(value)"
    }

    private func rate(_ value: Int) {
        // Gleichen Wert erneut gewählt: nichts ändern – sonst würde aus der zeitnahen Watch-Bewertung eine späte iPhone-Bewertung.
        guard value != current, let feedback = TrainingFeedback(workoutID: training.id, rpe: value, date: training.date, type: training.type, source: .phone) else { return }
        FeedbackStore.shared.save(feedback)
    }
}
