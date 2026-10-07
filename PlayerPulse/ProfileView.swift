import SwiftUI

/// Profil-Tab (Phase 9.9, E43): persönliche Daten und App-Einstellungen getrennt – Profil · Gesundheit & Daten ·
/// Apple Watch · App. Jede Einstellung genau an einer Stelle.
struct ProfileView: View {
    let store: TrainingStore
    let health: HealthHistoryStore
    @AppStorage(Appearance.key) private var appearance = Appearance.dark

    var body: some View {
        let profile = ProfileStore.shared.profile
        // Phase 12.5 (E54): Mein Profil · App · Daten & Gesundheit · Labor (experimentell, klar getrennt) · Über.
        NavigationStack {
            List {
                Section("Mein Profil") {
                    NavigationLink {
                        PlayerProfileForm(health: health)
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "person.crop.circle.fill").font(.largeTitle).foregroundStyle(Palette.brand).accessibilityHidden(true)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(profile?.name ?? String(localized: "Spielerprofil")).font(.headline)
                                Text(Self.summary(profile)).font(.subheadline).foregroundStyle(Palette.textSecondary)
                            }
                        }
                    }
                }
                Section {
                    NavigationLink { DashboardSettingsView() } label: { Label("Heute anpassen", systemImage: "slider.horizontal.3") }
                    Picker(selection: $appearance) {
                        ForEach(Appearance.allCases, id: \.self) { Text($0.title).tag($0) }
                    } label: {
                        Label("Darstellung", systemImage: "circle.lefthalf.filled")
                    }
                    NavigationLink { WorkoutDisplayView() } label: { Label("Workout-Anzeige auf der Watch", systemImage: "applewatch") }
                } header: {
                    Text("App")
                }
                Section {
                    NavigationLink { HealthDataView(health: health) } label: { Label("Apple Health & Datenquellen", systemImage: "heart.text.square") }
                } header: {
                    Text("Daten & Gesundheit")
                } footer: {
                    Text("Welche Daten PlayerPulse liest, ob sie gemessen oder geschätzt sind, wie aktuell sie sind und wo du die Freigaben änderst.")
                }
                Section {
                    NavigationLink { DiagnosticsView(store: store) } label: { Label("Gerätetest", systemImage: "stethoscope") }
                    NavigationLink {
                        List { MotionPrototypeSection() }.navigationTitle("Sensor-Prototyp").navigationBarTitleDisplayMode(.inline)
                    } label: {
                        Label("Sensor-Prototyp", systemImage: "flask")
                    }
                    NavigationLink { SensorValidationView() } label: { Label("Sensor-Validierung", systemImage: "rectangle.split.2x1") }
                } header: {
                    Text("Labor · experimentell")
                } footer: {
                    Text("Werkzeuge für Gerätetests und Messversuche. Sie fließen nicht in Tagesform, Belastung oder Performance Index ein.")
                }
                Section {
                    NavigationLink { ExplanationsListView() } label: { Label("Erklärungen & Methodik", systemImage: "info.circle") }
                    NavigationLink { AboutView() } label: { Label("Über PlayerPulse & Datenschutz", systemImage: "hand.raised.square") }
                } header: {
                    Text("Über")
                } footer: {
                    Text("PlayerPulse \(Self.version) · Alle Daten bleiben auf deinen Geräten und in Apple Health.")
                }
            }
            .navigationTitle("Profil")
        }
    }

    static var version: String { Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "" }

    private static func summary(_ profile: PlayerProfile?) -> String {
        guard let profile, !profile.sanitized().isEmpty else { return String(localized: "Position, Fuß, Team, Ziele – freiwillig") }
        let parts = [
            profile.preferredPosition.map { PlayerProfile.positionTitles[$0] ?? $0 },
            profile.strongFoot.map { String(localized: "Fuß: \($0.title)") },
            profile.team,
        ].compactMap { $0 }
        return parts.isEmpty ? String(localized: "Profil ohne Fußballangaben") : parts.joined(separator: " · ")
    }
}

/// Darstellung der App – Dunkel bleibt Standard.
enum Appearance: String, CaseIterable {
    case dark, system, light

    static let key = "appearance"

    var title: String {
        switch self {
        case .dark: String(localized: "Dunkel")
        case .system: String(localized: "Wie System")
        case .light: String(localized: "Hell")
        }
    }

    var colorScheme: ColorScheme? {
        switch self {
        case .dark: .dark
        case .system: nil
        case .light: .light
        }
    }
}

/// Alle Erklärungen an einem Ort (Phase 12.5): nach Themen gruppiert aus `MetricTopic`; Themen ohne geprüften Text stehen
/// ehrlich als „in Vorbereitung“ da. Dazu die Leistungstests.
struct ExplanationsListView: View {
    var body: some View {
        List {
            ForEach(MetricTopic.Group.allCases, id: \.self) { group in
                Section(group.title) {
                    ForEach(MetricTopic.allCases.filter { $0.group == group }) { topic in
                        if let explanation = topic.explanation {
                            NavigationLink(topic.title) { ExplanationView(explanation: explanation) }
                        } else {
                            LabeledContent(topic.title) { Text("in Vorbereitung").foregroundStyle(Palette.textSecondary) }
                        }
                    }
                }
            }
            Section("Leistungstests") {
                ForEach(PerformanceTestType.allCases.filter { $0 != .yoyoIR2 }) { type in
                    NavigationLink(type.explanation.title) { ExplanationView(explanation: type.explanation) }
                }
            }
        }
        .navigationTitle("Erklärungen & Methodik")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// Über PlayerPulse (Phase 12.5) – nur Aussagen, die die App bereits einhält: lokal, Apple Health, keine Profivergleiche.
struct AboutView: View {
    var body: some View {
        List {
            Section {
                LabeledContent("Version", value: ProfileView.version)
            }
            Section("Datenschutz") {
                Label("Alle Daten bleiben auf deinen Geräten und in Apple Health.", systemImage: "iphone")
                Label("PlayerPulse schreibt nur eigene Workouts mit Herzfrequenz, Energie, Distanz und GPS-Route.", systemImage: "heart.text.square")
                Label("Freigaben änderst du in der Health-App unter Profil › Apps › PlayerPulse.", systemImage: "lock.shield")
            }
            Section("Grundsätze") {
                Label("Verglichen wird nur mit dir selbst – keine Profi- oder Altersnormen.", systemImage: "person")
                Label("Fehlende Daten bleiben leer – geschätzt wird nichts.", systemImage: "tray")
                Label(ScoreExplanation.disclaimer, systemImage: "cross.case")
            }
            Section {
                NavigationLink { ExplanationsListView() } label: { Label("Erklärungen & Methodik", systemImage: "info.circle") }
            }
        }
        .navigationTitle("Über PlayerPulse")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// Welche Health-Daten PlayerPulse nutzt, wie aktuell sie sind, wo man die Freigaben ändert (E35).
struct HealthDataView: View {
    let health: HealthHistoryStore

    var body: some View {
        let history = health.history
        let references = AthleteReferences(profile: ProfileStore.shared.profile, health: history, hidden: HiddenWorkouts.shared.hidden)
        List {
            Section {
                if health.loadFailed {
                    Label(UserMessage.healthLocked, systemImage: "exclamationmark.triangle").foregroundStyle(StatusLevel.attention.color)
                }
                LabeledContent("Stand", value: health.lastLoaded.map { $0.formatted(date: .abbreviated, time: .shortened) } ?? String(localized: "noch nicht geladen"))
            }
            Section {
                row(String(localized: "Workouts"), kind: String(localized: "Aufzeichnung"), count: history.workouts.count, latest: history.workouts.map(\.start).max())
                row(String(localized: "Schlaf"), count: history.sleepHours.count, latest: history.sleepHours.last?.date, topic: .sleep)
                row(String(localized: "Ruhepuls"), count: history.restingHR.count, latest: history.restingHR.last?.date, topic: .restingHR)
                row("HRV", count: history.hrv.count, latest: history.hrv.last?.date, topic: .hrv)
                row(String(localized: "Cardio-Fitness (VO₂max)"), count: history.vo2max.count, latest: history.vo2max.last?.date, topic: .vo2max)
                row(String(localized: "Trainingsminuten"), kind: String(localized: "Apple Health"), count: history.exerciseMinutes.count, latest: history.exerciseMinutes.last?.date)
            } header: {
                Text("Gelesen aus Apple Health")
            } footer: {
                Text("Je Datenart: Herkunft, Anzahl Tage bzw. Workouts und wann zuletzt ein Wert kam. „Keine Daten“ heißt: Apple Health liefert nichts – meist fehlt die Freigabe oder die Watch wurde nachts nicht getragen. PlayerPulse selbst schätzt nichts.")
            }
            Section {
                LabeledContent("HFmax", value: references.maxHR.map { String(localized: "\(Int($0.value.rounded())) bpm · \($0.source.title)") } ?? "–")
                LabeledContent("Ruhepuls", value: references.restingHR.map { String(localized: "\(Int($0.value.rounded())) bpm · \($0.source.title)") } ?? "–")
                LabeledContent("Alter", value: references.age.map { "\($0) Jahre" } ?? "–")
            } header: {
                Text("Referenzwerte (wirksam)")
            } footer: {
                Text("In Klammern die Herkunft: Apple Health oder gemessen = aus deinen Daten; Profil = von dir eingetragen; „220 − Alter“ = Schätzformel, wenn nichts anderes vorliegt.")
            }
            Section {
                Link(destination: URL(string: "x-apple-health://")!) { Label("Health-App öffnen", systemImage: "arrow.up.forward.app") }
            } header: {
                Text("Freigaben")
            } footer: {
                Text("In der Health-App: Profil › Apps › PlayerPulse. PlayerPulse schreibt nur eigene Workouts mit Herzfrequenz, Energie, Distanz und GPS-Route.")
            }
        }
        .navigationTitle("Apple Health")
        .navigationBarTitleDisplayMode(.inline)
    }

    /// Datenart mit Herkunft, Anzahl und letztem Wert relativ („vor 3 Tagen“); ⓘ, wo es eine Erklärung gibt. Herkunft aus
    /// demselben Register wie die Erklärung (Phase 12.6) – nie zwei verschiedene Angaben.
    private func row(_ title: String, kind: String? = nil, count: Int, latest: Date?, topic: MetricTopic? = nil) -> some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                Text(kind ?? topic?.origin.title ?? "").font(.ppFootnote).foregroundStyle(Palette.textSecondary)
            }
            Spacer(minLength: Spacing.xs)
            // Vor dem Laden „lädt“; danach „nichts gelesen“ statt „keine Daten“ – oft fehlt nur die Freigabe (Phase 12.9).
            Text(!health.isLoaded ? String(localized: "lädt …") : count == 0 ? String(localized: "nichts gelesen") : String(localized: "\(count) · zuletzt \(latest?.formatted(.relative(presentation: .named)) ?? "–")"))
                .font(.ppSecondary)
                .multilineTextAlignment(.trailing)
                .foregroundStyle(health.isLoaded && count == 0 ? StatusLevel.moderate.color : Palette.textSecondary)
            if let explanation = topic?.explanation {
                InfoButton(explanation: explanation,
                           context: health.isLoaded && count == 0 ? MetricContext(caution: String(localized: "Nichts aus Apple Health gelesen – evtl. fehlt die Freigabe")) : nil)
            }
        }
    }
}

/// Spielerprofil bearbeiten (E32). Alles freiwillig; gespeichert wird erst mit „Speichern“ – bereinigt, fehlend bleibt leer.
struct PlayerProfileForm: View {
    let health: HealthHistoryStore
    @State private var draft = ProfileStore.shared.profile ?? PlayerProfile()
    /// Eingetippter Text der Kommafelder – sonst würde „72,“ beim Tippen sofort zu „72“ und „72,5“ unmöglich.
    @State private var decimalText: [String: String] = [:]
    @State private var saved = false
    @FocusState private var focus: String?

    var body: some View {
        // Grau im leeren Feld: der Wert, der gerade gilt (Apple Health bzw. gemessene HFmax) – E35.
        let references = AthleteReferences(profile: draft, health: health.history, hidden: HiddenWorkouts.shared.hidden)
            Form {
                Section {
                    TextField("Name", text: text(\.name)).focused($focus, equals: String(localized: "Name"))
                    Toggle("Geburtsdatum", isOn: Binding(
                        get: { draft.birthDate != nil },
                        set: { draft.birthDate = $0 ? (draft.birthDate ?? Calendar.current.date(byAdding: .year, value: -20, to: .now)) : nil }
                    ))
                    if let birthDate = draft.birthDate {
                        DatePicker("Geboren am", selection: Binding(get: { birthDate }, set: { draft.birthDate = $0 }),
                                   in: ...Date.now, displayedComponents: .date)
                    }
                    number(String(localized: "Größe (cm)"), $draft.heightCm, current: references.heightCm)
                    decimal(String(localized: "Gewicht (kg)"), $draft.weightKg, current: references.weightKg)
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
                    TextField("Mannschaft", text: text(\.team)).focused($focus, equals: String(localized: "Mannschaft"))
                    TextField("Liga", text: text(\.league)).focused($focus, equals: String(localized: "Liga"))
                }
                Section("Positionen") {
                    ForEach(MatchRecord.positions, id: \.self) { code in
                        Toggle(Self.title(code), isOn: member(code, of: \.positions))
                    }
                }
                Section("Ziele & Trainingsfokus") {
                    TextField("Persönliche Ziele", text: text(\.personalGoals), axis: .vertical).focused($focus, equals: String(localized: "Ziele"))
                    ForEach(PlayerProfile.TrainingFocus.allCases, id: \.self) { focus in
                        Toggle(focus.title, isOn: member(focus.rawValue, of: \.trainingFocus))
                    }
                }
                Section {
                    number(String(localized: "HFmax (bpm)"), $draft.maxHR, current: references.maxHR)
                    number(String(localized: "Ruhepuls-Basis (bpm)"), $draft.restingHRBaseline, current: references.restingHR)
                    decimal(String(localized: "VO₂max-Basis (ml/kg·min)"), $draft.vo2maxBaseline, current: references.vo2max)
                } header: {
                    Text("Referenzwerte")
                } footer: {
                    Text("HFmax: ein Testwert hier gilt immer – sonst der gemessene Höchstwert deiner Fußball- und Laufeinheiten, sonst 220 − Alter\(references.maxHR.map { String(localized: " (aktuell \(Int($0.value.rounded())) bpm, \($0.source.title))") } ?? ""). Er gilt für HF-Zonen und die HF-Belastung neuer Einheiten, auch auf der Watch. Ruhepuls und VO₂max aus Apple Health haben Vorrang; eigene Werte sind Rückfall.")
                }
            }
            .navigationTitle("Spielerprofil")
            .navigationBarTitleDisplayMode(.inline)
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
                    Button(saved && !hasChanges ? String(localized: "Gespeichert") : String(localized: "Speichern")) {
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
                .frame(minWidth: 80, maxWidth: 120) // bei großer Schrift nicht abschneiden
                .focused($focus, equals: title)
        }
    }
}
