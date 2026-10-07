import SwiftUI

/// Kurze tägliche Einschätzung – jede Angabe optional, 1 = sehr schlecht … 5 = sehr gut.
struct WellnessSheet: View {
    let day: String
    @State private var values: [WellnessItem: Int]
    @Environment(\.dismiss) private var dismiss

    init(day: String, existing: WellnessEntry?) {
        self.day = day
        _values = State(initialValue: existing?.values ?? [:])
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    ForEach(WellnessItem.allCases, id: \.self) { item in
                        VStack(alignment: .leading, spacing: 6) {
                            Text(item.title).font(.headline)
                            Picker(item.title, selection: binding(item)) {
                                Text("–").tag(Int?.none)
                                ForEach(Array(WellnessEntry.range), id: \.self) { Text("\($0)").tag(Int?.some($0)) }
                            }
                            .pickerStyle(.segmented)
                            .labelsHidden()
                            HStack {
                                Text("1 = \(item.lowAnchor)")
                                Spacer()
                                Text("5 = \(item.highAnchor)")
                            }
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 2)
                    }
                } footer: {
                    Text("Leer gelassene Angaben zählen nicht – sie werden nie als schlecht gewertet.")
                }
            }
            .navigationTitle("Wie fühlst du dich heute?")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Abbrechen") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Speichern") {
                        WellnessStore.shared.save(WellnessEntry(day: day, values: values))
                        UINotificationFeedbackGenerator().notificationOccurred(.success)
                        dismiss()
                    }
                }
            }
        }
    }

    private func binding(_ item: WellnessItem) -> Binding<Int?> {
        Binding(get: { values[item] }, set: { values[item] = $0 })
    }
}
