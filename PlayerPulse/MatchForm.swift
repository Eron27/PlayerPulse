import SwiftUI

/// Spiel ohne Uhr eintragen oder bearbeiten. Nur der Anstoß ist Pflicht.
struct MatchForm: View {
    @State private var match: MatchRecord
    @Environment(\.dismiss) private var dismiss

    init(match: MatchRecord? = nil) {
        // Neu: Dauer inkl. Aufwärmen vom letzten Spiel vorbelegen – ohne sie zählt das Spiel nicht zur Belastung.
        let lastDuration = MatchStore.shared.matches.values.max { $0.date < $1.date }?.sessionMinutes
        // Eingetragen wird meist nach dem Spiel – Anstoß „vor 2 h“ vorschlagen statt „jetzt“.
        // Position aus dem Profil als Standard (E17: gespeichert wird die tatsächliche pro Spiel, änderbar).
        _match = State(initialValue: match ?? MatchRecord(date: .now.addingTimeInterval(-2 * 3600),
                                                          position: ProfileStore.shared.profile?.preferredPosition,
                                                          sessionMinutes: lastDuration))
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Spiel") {
                    DatePicker("Anstoß", selection: $match.date)
                    Picker("Art", selection: $match.type) {
                        Text(SessionType.match.title).tag(SessionType?.none)
                        Text(SessionType.friendly.title).tag(SessionType?.some(.friendly))
                    }
                    TextField("Gegner", text: text(\.opponent))
                    HStack {
                        Text("Endstand")
                        Spacer()
                        number(\.teamGoals, prompt: String(localized: "Wir")).frame(minWidth: 50, maxWidth: 90)
                        Text(":")
                        number(\.goalsConceded, prompt: String(localized: "Gegner")).frame(minWidth: 60, maxWidth: 110)
                    }
                }
                Section("Dein Einsatz") {
                    Picker("Aufstellung", selection: $match.role) {
                        Text("–").tag(MatchRecord.Role?.none)
                        ForEach(MatchRecord.Role.allCases, id: \.self) { Text($0.title).tag(MatchRecord.Role?.some($0)) }
                    }
                    Picker("Position", selection: $match.position) {
                        Text("–").tag(String?.none)
                        ForEach(MatchRecord.positions, id: \.self) { Text($0).tag(String?.some($0)) }
                    }
                    labeled(String(localized: "Minuten gespielt"), \.minutesPlayed)
                    labeled(String(localized: "Tore"), \.goals)
                    labeled(String(localized: "Vorlagen"), \.assists)
                }
                Section {
                    Picker("RPE nach dem Spiel", selection: $match.rpe) {
                        Text("–").tag(Int?.none)
                        ForEach(TrainingFeedback.rpeRange.reversed(), id: \.self) { Text("\($0)").tag(Int?.some($0)) }
                    }
                    labeled(String(localized: "Dauer inkl. Aufwärmen (min)"), \.sessionMinutes)
                } header: {
                    Text("Belastung")
                } footer: {
                    Text("Belastung = RPE × Dauer inkl. Aufwärmen. Ohne RPE oder Dauer zählt das Spiel nicht zur Belastung. Wurde die Uhr getragen, zählt nur die Aufzeichnung.")
                }
                Section("Notizen") {
                    TextField("Notizen", text: text(\.notes), axis: .vertical)
                }
            }
            .navigationTitle("Spiel ohne Uhr")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Abbrechen") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Speichern") {
                        MatchStore.shared.save(match)
                        dismiss()
                    }
                }
            }
        }
    }

    private func text(_ keyPath: WritableKeyPath<MatchRecord, String?>) -> Binding<String> {
        Binding(get: { match[keyPath: keyPath] ?? "" }, set: { match[keyPath: keyPath] = $0 })
    }

    private func number(_ keyPath: WritableKeyPath<MatchRecord, Int?>, prompt: String) -> some View {
        TextField(prompt, value: $match[dynamicMember: keyPath], format: .number)
            .keyboardType(.numberPad)
            .multilineTextAlignment(.trailing)
    }

    private func labeled(_ title: String, _ keyPath: WritableKeyPath<MatchRecord, Int?>) -> some View {
        HStack {
            Text(title)
            Spacer()
            number(keyPath, prompt: "–").frame(minWidth: 70, maxWidth: 110)
        }
    }
}
