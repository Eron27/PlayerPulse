import SwiftUI

/// Spielerprofil bearbeiten (E32). Alles freiwillig; gespeichert wird erst mit „Speichern“ – bereinigt, fehlend bleibt leer.
struct ProfileView: View {
    let store: TrainingStore
    let health: HealthHistoryStore
    @State private var draft = ProfileStore.shared.profile ?? PlayerProfile()
    /// Eingetippter Text der Kommafelder – sonst würde „72,“ beim Tippen sofort zu „72“ und „72,5“ unmöglich.
    @State private var decimalText: [String: String] = [:]
    @State private var saved = false
    @FocusState private var focus: String?

    var body: some View {
        // Grau im leeren Feld: der Wert, der gerade gilt (Apple Health bzw. gemessene HFmax) – E35.
        let references = AthleteReferences(profile: draft, health: health.history, hidden: HiddenWorkouts.shared.hidden)
        NavigationStack {
            Form {
                Section {
                    TextField("Name", text: text(\.name)).focused($focus, equals: "Name")
                    Toggle("Geburtsdatum", isOn: Binding(
                        get: { draft.birthDate != nil },
                        set: { draft.birthDate = $0 ? (draft.birthDate ?? Calendar.current.date(byAdding: .year, value: -20, to: .now)) : nil }
                    ))
                    if let birthDate = draft.birthDate {
                        DatePicker("Geboren am", selection: Binding(get: { birthDate }, set: { draft.birthDate = $0 }),
                                   in: ...Date.now, displayedComponents: .date)
                    }
                    number("Größe (cm)", $draft.heightCm, current: references.heightCm)
                    decimal("Gewicht (kg)", $draft.weightKg, current: references.weightKg)
                } header: {
                    Text("Spieler")
                } footer: {
                    Text("Alle Angaben sind freiwillig und bleiben auf diesem iPhone. Geburtsdatum, Größe und Gewicht aus Apple Health haben Vorrang – grau steht, was gerade gilt.")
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
                    TextField("Mannschaft", text: text(\.team)).focused($focus, equals: "Mannschaft")
                    TextField("Liga", text: text(\.league)).focused($focus, equals: "Liga")
                }
                Section("Positionen") {
                    ForEach(MatchRecord.positions, id: \.self) { code in
                        Toggle(Self.title(code), isOn: member(code, of: \.positions))
                    }
                }
                Section("Ziele & Trainingsfokus") {
                    TextField("Persönliche Ziele", text: text(\.personalGoals), axis: .vertical).focused($focus, equals: "Ziele")
                    ForEach(PlayerProfile.TrainingFocus.allCases, id: \.self) { focus in
                        Toggle(focus.title, isOn: member(focus.rawValue, of: \.trainingFocus))
                    }
                }
                Section {
                    number("HFmax (bpm)", $draft.maxHR, current: references.maxHR)
                    number("Ruhepuls-Basis (bpm)", $draft.restingHRBaseline, current: references.restingHR)
                    decimal("VO₂max-Basis (ml/kg·min)", $draft.vo2maxBaseline, current: references.vo2max)
                } header: {
                    Text("Referenzwerte")
                } footer: {
                    Text("HFmax: ein Testwert hier gilt immer – sonst der gemessene Höchstwert deiner Fußball- und Laufeinheiten, sonst 220 − Alter\(references.maxHR.map { " (aktuell \(Int($0.value.rounded())) bpm, \($0.source.title))" } ?? ""). Er gilt für HF-Zonen und die HF-Belastung neuer Einheiten, auch auf der Watch. Ruhepuls und VO₂max aus Apple Health haben Vorrang; eigene Werte sind Rückfall.")
                }
                Section {
                    NavigationLink {
                        WorkoutDisplayView()
                    } label: {
                        Label("Workout-Anzeige auf der Watch", systemImage: "applewatch")
                    }
                } header: {
                    Text("Apple Watch")
                } footer: {
                    Text("Welche Werte während des Trainings auf welcher Seite stehen.")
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
            // Ziffernblock hat keine Eingabetaste und verdeckt die Tab-Leiste: Wischen oder „Fertig“ schließt die Tastatur.
            .scrollDismissesKeyboard(.interactively)
            // Später geladenes Profil (Datei war gesperrt) übernehmen – aber nur, solange nichts ungespeichert bearbeitet ist.
            .onChange(of: ProfileStore.shared.profile) { old, new in
                if let new, Self.sameContent(draft, old ?? PlayerProfile()) {
                    draft = new
                    decimalText = [:]
                }
            }
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button(saved && !hasChanges ? "Gespeichert" : "Speichern") {
                        focus = nil
                        ProfileStore.shared.save(draft)
                        draft = ProfileStore.shared.profile ?? draft
                        decimalText = [:] // bereinigten Wert zeigen (Unplausibles wird leer)
                        saved = true
                    }
                    .disabled(!hasChanges)
                }
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("Fertig") { focus = nil }
                }
            }
            .sensoryFeedback(.success, trigger: ProfileStore.shared.profile?.updatedAt)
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
    private func number(_ title: String, _ value: Binding<Int?>, current: Reference<Double>? = nil) -> some View {
        field(title, Binding(get: { value.wrappedValue.map(String.init) ?? "" }, set: { value.wrappedValue = Int($0) }), .numberPad,
              placeholder: current.map { "\(Int($0.value.rounded()))" })
    }

    private func decimal(_ title: String, _ value: Binding<Double?>, current: Reference<Double>? = nil) -> some View {
        field(title, Binding(
            get: { decimalText[title] ?? value.wrappedValue.map { $0.formatted(.number.precision(.fractionLength(0...1)).grouping(.never)) } ?? "" },
            set: {
                decimalText[title] = $0
                value.wrappedValue = PlayerProfile.parseDecimal($0)
            }
        ), .decimalPad, placeholder: current.map { $0.value.formatted(.number.precision(.fractionLength(0...1)).grouping(.never)) })
    }

    private func field(_ title: String, _ text: Binding<String>, _ keyboard: UIKeyboardType, placeholder: String? = nil) -> some View {
        HStack {
            Text(title)
            Spacer()
            TextField(placeholder ?? "–", text: text)
                .keyboardType(keyboard)
                .multilineTextAlignment(.trailing)
                .frame(width: 80)
                .focused($focus, equals: title)
        }
    }
}
