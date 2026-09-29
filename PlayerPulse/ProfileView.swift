import SwiftUI

/// Spielerprofil bearbeiten (E32). Alles freiwillig; gespeichert wird erst mit „Speichern“ – bereinigt, fehlend bleibt leer.
struct ProfileView: View {
    let store: TrainingStore
    @State private var draft = ProfileStore.shared.profile ?? PlayerProfile()

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Name", text: text(\.name))
                    Toggle("Geburtsdatum", isOn: Binding(
                        get: { draft.birthDate != nil },
                        set: { draft.birthDate = $0 ? (draft.birthDate ?? Calendar.current.date(byAdding: .year, value: -20, to: .now)) : nil }
                    ))
                    if let birthDate = draft.birthDate {
                        DatePicker("Geboren am", selection: Binding(get: { birthDate }, set: { draft.birthDate = $0 }),
                                   in: ...Date.now, displayedComponents: .date)
                    }
                    number("Größe (cm)", $draft.heightCm)
                    decimal("Gewicht (kg)", $draft.weightKg)
                } header: {
                    Text("Spieler")
                } footer: {
                    Text("Alle Angaben sind freiwillig und bleiben auf diesem iPhone. Hat Apple Health ein Geburtsdatum, gilt dieses.")
                }
                Section("Fußball") {
                    Picker("Bevorzugte Position", selection: $draft.preferredPosition) {
                        Text("–").tag(String?.none)
                        ForEach(MatchRecord.positions, id: \.self) { Text(Self.title($0)).tag(String?.some($0)) }
                    }
                    Picker("Starker Fuß", selection: $draft.strongFoot) {
                        Text("–").tag(PlayerProfile.Foot?.none)
                        ForEach(PlayerProfile.Foot.allCases, id: \.self) { Text($0.title).tag(PlayerProfile.Foot?.some($0)) }
                    }
                    TextField("Mannschaft", text: text(\.team))
                    TextField("Liga", text: text(\.league))
                }
                Section("Positionen") {
                    ForEach(MatchRecord.positions, id: \.self) { code in
                        Toggle(Self.title(code), isOn: member(code, of: \.positions))
                    }
                }
                Section("Ziele & Trainingsfokus") {
                    TextField("Persönliche Ziele", text: text(\.personalGoals), axis: .vertical)
                    ForEach(PlayerProfile.TrainingFocus.allCases, id: \.self) { focus in
                        Toggle(focus.title, isOn: member(focus.rawValue, of: \.trainingFocus))
                    }
                }
                Section {
                    number("HFmax (bpm)", $draft.maxHR)
                    number("Ruhepuls-Basis (bpm)", $draft.restingHRBaseline)
                    decimal("VO₂max-Basis (ml/kg·min)", $draft.vo2maxBaseline)
                } header: {
                    Text("Referenzwerte")
                } footer: {
                    Text("Nur eintragen, wenn bekannt – z. B. aus einem Leistungstest. Der Ruhepuls aus Apple Health hat Vorrang; der HFmax fließt erst später in die Belastung ein. Profilwerte erscheinen als „Profil“.")
                }
                Section {
                    NavigationLink {
                        DiagnosticsView(store: store)
                    } label: {
                        Label("Watch-Test: letzte Einheiten prüfen", systemImage: "stethoscope")
                    }
                } header: {
                    Text("Gerätetest")
                } footer: {
                    Text("Zeigt, ob Workout, Route, GPS-Geschwindigkeit, RPE und Timeline von der Watch angekommen sind.")
                }
            }
            .navigationTitle("Profil")
            // Später geladenes Profil (Datei war gesperrt) übernehmen – aber nur, solange nichts ungespeichert bearbeitet ist.
            .onChange(of: ProfileStore.shared.profile) { old, new in
                if let new, Self.sameContent(draft, old ?? PlayerProfile()) { draft = new }
            }
            .toolbar {
                Button("Speichern") {
                    ProfileStore.shared.save(draft)
                    draft = ProfileStore.shared.profile ?? draft
                }
                .disabled(!hasChanges)
            }
        }
    }

    /// Geändert gegenüber dem gespeicherten Stand.
    private var hasChanges: Bool {
        !Self.sameContent(draft, ProfileStore.shared.profile ?? PlayerProfile())
    }

    /// Gleicher Inhalt (bereinigt, ohne Zeitstempel).
    private static func sameContent(_ a: PlayerProfile, _ b: PlayerProfile) -> Bool {
        var a = a.sanitized(), b = b.sanitized()
        a.updatedAt = b.updatedAt
        return a == b
    }

    private static func title(_ code: String) -> String {
        PlayerProfile.positionTitles[code].map { "\(code) · \($0)" } ?? code
    }

    private func text(_ keyPath: WritableKeyPath<PlayerProfile, String?>) -> Binding<String> {
        Binding(get: { draft[keyPath: keyPath] ?? "" }, set: { draft[keyPath: keyPath] = $0 })
    }

    private func member(_ value: String, of keyPath: WritableKeyPath<PlayerProfile, [String]>) -> Binding<Bool> {
        Binding(
            get: { draft[keyPath: keyPath].contains(value) },
            set: { isOn in
                draft[keyPath: keyPath].removeAll { $0 == value }
                if isOn { draft[keyPath: keyPath].append(value) }
            }
        )
    }

    /// Zahlen über Text, damit der Wert schon beim Tippen übernommen wird – die Ziffern-Tastatur hat keine Eingabetaste.
    private func number(_ title: String, _ value: Binding<Int?>) -> some View {
        field(title, Binding(get: { value.wrappedValue.map(String.init) ?? "" }, set: { value.wrappedValue = Int($0) }), .numberPad)
    }

    private func decimal(_ title: String, _ value: Binding<Double?>) -> some View {
        field(title, Binding(
            get: { value.wrappedValue.map { $0.formatted(.number.precision(.fractionLength(0...1)).grouping(.never)) } ?? "" },
            set: { value.wrappedValue = Double($0.replacingOccurrences(of: ",", with: ".")) }
        ), .decimalPad)
    }

    private func field(_ title: String, _ text: Binding<String>, _ keyboard: UIKeyboardType) -> some View {
        HStack {
            Text(title)
            Spacer()
            TextField("–", text: text)
                .keyboardType(keyboard)
                .multilineTextAlignment(.trailing)
                .frame(width: 80)
        }
    }
}
