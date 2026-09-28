import Charts
import SwiftUI

struct DashboardView: View {
    let store: TrainingStore

    var body: some View {
        NavigationStack {
            TrainingsContainer(store: store) {
                ScrollView {
                    let week = WeekSummary(store.trainings)
                    VStack(spacing: 16) {
                        if let last = store.trainings.first {
                            LastTrainingCard(training: last)
                        }
                        WeekCard(week: week)
                        LoadCard(week: week)
                    }
                    .padding()
                }
            }
            .navigationTitle("PlayerPulse")
        }
    }
}

private struct LastTrainingCard: View {
    let training: Training

    var body: some View {
        Card(title: "Letztes Training") {
            VStack(alignment: .leading, spacing: 2) {
                Text(training.title).font(.title2.bold())
                Text(training.date.formatted(date: .complete, time: .shortened))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            Grid(alignment: .leading, verticalSpacing: 12) {
                GridRow {
                    Stat(label: "Dauer", value: Format.minutes(training.duration))
                    Stat(label: "Distanz", value: Format.km(training.distance))
                    Stat(label: "Kalorien", value: "\(Int(training.energy)) kcal")
                }
                GridRow {
                    Stat(label: "Ø HF", value: Format.bpm(training.averageHR))
                    Stat(label: "Max HF", value: Format.bpm(training.maxHR))
                    Stat(label: "Belastung", value: Format.load(training.load), highlight: true)
                }
            }
        }
    }
}

private struct WeekCard: View {
    let week: WeekSummary

    var body: some View {
        Card(title: "Diese Woche") {
            Grid(alignment: .leading) {
                GridRow {
                    Stat(label: "Einheiten", value: "\(week.sessions)")
                    Stat(label: "Zeit", value: Format.minutes(week.duration))
                    Stat(label: "Distanz", value: Format.km(week.distance))
                }
            }
            Chart(week.days, id: \.date) { day in
                BarMark(x: .value("Tag", day.date, unit: .day), y: .value("Belastung", day.load))
                    .foregroundStyle(.green.gradient)
                    .cornerRadius(4)
            }
            .chartXAxis {
                AxisMarks(values: .stride(by: .day)) { _ in
                    AxisValueLabel(format: .dateTime.weekday(.narrow), centered: true)
                }
            }
            .frame(height: 140)
        }
    }
}

private struct LoadCard: View {
    let week: WeekSummary

    var body: some View {
        Card(title: "Gesamtbelastung") {
            HStack(alignment: .firstTextBaseline) {
                Text(Format.load(week.load))
                    .font(.system(size: 44, weight: .bold, design: .rounded).monospacedDigit())
                    .foregroundStyle(.green)
                Text("diese Woche").foregroundStyle(.secondary)
            }
            Text("Vorwoche: \(Format.load(week.previousLoad))")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
    }
}

private struct Card<Content: View>: View {
    let title: String
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title.uppercased())
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding()
        .background(Color(.secondarySystemBackground), in: .rect(cornerRadius: 20))
    }
}

private struct Stat: View {
    let label: String
    let value: String
    var highlight = false

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value)
                .font(.headline.monospacedDigit())
                .foregroundStyle(highlight ? .green : .primary)
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
