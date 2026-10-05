import HealthKit
import SwiftUI
import WatchKit

struct ContentView: View {
    @Bindable private var manager = WorkoutManager.shared

    var body: some View {
        Group {
            switch manager.phase {
            case .idle: StartView()
            case .starting: ProgressStateView(title: "Startet …", symbol: "figure.soccer")
            case .ending: ProgressStateView(title: "Wird gespeichert …", symbol: "checkmark.circle")
            case .countdown(let type): CountdownView(type: type)
            case .running:
                if manager.test == nil { LiveView() } else { TestLiveView() }
            case .rating: RatingView()
            case .summary(let summary): SummaryView(summary: summary)
            }
        }
        .alert("Nicht gespeichert", isPresented: Binding(get: { manager.notice != nil }, set: { if !$0 { manager.notice = nil } })) {
            Button("OK") {}
        } message: {
            Text(manager.notice ?? "")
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
    @State private var showSubmax = false
    @AppStorage(MotionPrototypeMode.defaultsKey) private var motionMode = MotionPrototypeMode.off

    var body: some View {
        ScrollView {
            VStack(spacing: 8) {
                Text("Fußball starten").font(.headline)
                ForEach(SessionType.allCases) { type in
                    Button {
                        manager.prepare(type)
                    } label: {
                        Label(type.title, systemImage: type.symbol)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .buttonStyle(.bordered)
                    .tint(type == .training ? .green : .primary)
                }
                Text("Leistungstest").font(.headline).padding(.top, 6)
                Button {
                    showSubmax = true
                } label: {
                    Label("Submax-Lauf", systemImage: "heart.fill")
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .buttonStyle(.bordered)
                SyncStatus()
                    .padding(.top, 4)
                // Messmodus Sensor-Prototyp (E41) – A/B-Vergleich für Akku und Datenqualität, Standard „Aus“.
                Picker("Sensor-Prototyp", selection: $motionMode) {
                    ForEach(MotionPrototypeMode.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                .font(.caption2)
            }
        }
        .disabled(manager.phase.isStarting)
        .sheet(isPresented: $showSubmax) {
            SubmaxIntro {
                showSubmax = false
                Task { await manager.start(.individual, test: SubmaxProtocol.id) }
            }
        }
    }
}

/// 3 → 2 → 1 → START (E42). Tipp auf die Anzeige startet sofort; Abbrechen hinterlässt kein Workout.
private struct CountdownView: View {
    let type: SessionType
    private let manager = WorkoutManager.shared

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.1)) { context in
            let stage = manager.countdown?.stage(at: context.date) ?? .go
            VStack(spacing: 6) {
                Button {
                    manager.startNow()
                } label: {
                    VStack(spacing: 2) {
                        Text(Self.text(stage))
                            .font(.system(size: stage == .go ? 44 : 72, weight: .bold, design: .rounded).monospacedDigit())
                            .foregroundStyle(stage == .go ? .green : .yellow)
                            .contentTransition(.numericText(countsDown: true))
                        Text("\(type.title) · tippen = sofort starten").font(.caption2).foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Start in \(Self.text(stage)). Tippen startet sofort.")
                Button("Abbrechen", role: .cancel) { manager.cancelCountdown() }
                    .buttonStyle(.bordered)
            }
        }
    }

    private static func text(_ stage: StartCountdown.Stage) -> String {
        switch stage {
        case .count(let value): "\(value)"
        case .go: "START"
        }
    }
}

/// Übergang ohne Bedienung (E46): Starten bzw. Speichern – klar sichtbar statt eines scheinbar eingefrorenen Bildschirms.
private struct ProgressStateView: View {
    let title: String
    let symbol: String

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: symbol).font(.title2).foregroundStyle(.green).accessibilityHidden(true)
            ProgressView()
            Text(title).font(.headline)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .combine)
    }
}

/// Kurzanleitung vor dem Submax-Lauf (E40) – kein Maximaltest.
private struct SubmaxIntro: View {
    let start: () -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 6) {
                Text("Submax-Lauf").font(.headline)
                Text("ca. 6 min · locker, kein Maximaltest").font(.caption2).foregroundStyle(.secondary)
                ForEach(Self.steps, id: \.self) { Text("• " + $0).font(.caption) }
                Button("Starten", action: start)
                    .buttonStyle(.bordered)
                    .tint(.green)
                    .padding(.top, 4)
            }
        }
    }

    private static let steps = [
        "2 Hütchen, 20 m mit Maßband abgemessen",
        "10 s Countdown, dann 5 min hin und her",
        "Bei jedem Tippen der Uhr am nächsten Hütchen sein (9 km/h)",
        "Danach sofort hinsetzen und sitzen bleiben, bis die Uhr den Test beendet",
        "Immer ähnlich: gleicher Ort und Schuhe, ähnliche Tageszeit, ausgeruht (≥ 48 h nach dem Spiel), Uhr fest",
    ]
}

/// Gerätetest: Was wartet noch auf die Übertragung ans iPhone? (Ausgang, E10/E30)
private struct SyncStatus: View {
    var body: some View {
        let ratings = Outboxes.feedback.pending.count
        let timelines = Outboxes.timeline.pending.count
        Group {
            if ratings + timelines == 0 {
                Label("Alles ans iPhone übertragen", systemImage: "checkmark.icloud")
            } else {
                Label("Wartet aufs iPhone: " + [
                    ratings > 0 ? "\(ratings) \(ratings == 1 ? "Bewertung" : "Bewertungen")" : nil,
                    timelines > 0 ? "\(timelines) \(timelines == 1 ? "Timeline" : "Timelines")" : nil,
                ].compactMap { $0 }.joined(separator: ", "), systemImage: "arrow.triangle.2.circlepath")
            }
        }
        .font(.caption2)
        .foregroundStyle(.secondary)
    }
}

/// Live wie in der Workout-App: links die Steuerung, im Spiel dann die Spielseite, danach die Messwerte-Seiten aus der
/// Konfiguration (E36). Beenden nur auf der Steuerung und nur mit Bestätigung.
private struct LiveView: View {
    private enum Page: Hashable { case controls, match, data(Int) }
    private let manager = WorkoutManager.shared
    @State private var page: Page?
    @State private var confirmEnd = false

    var body: some View {
        let pages = manager.display.pages
        TabView(selection: Binding(get: { current(pageCount: pages.count) }, set: { page = $0 })) {
            ControlsPage(showMetrics: { page = start }, requestEnd: { confirmEnd = true }).tag(Page.controls)
            if let timeline = manager.timeline {
                MatchPage(timeline: timeline).tag(Page.match)
            }
            ForEach(pages.indices, id: \.self) { index in
                DataPage(fields: pages[index]).tag(Page.data(index))
            }
        }
        .tabViewStyle(.page)
        .endConfirmation(isPresented: $confirmEnd)
    }

    private var start: Page { manager.timeline == nil ? .data(0) : .match }

    /// Neue Konfiguration mitten im Training: fällt die gewählte Seite weg, zurück zur Startseite – das Workout läuft weiter.
    private func current(pageCount: Int) -> Page {
        if case .data(let index) = page, index >= pageCount { return start }
        return page ?? start
    }
}

/// Submax-Lauf (E40): links Sperren/Beenden, sonst die Testseite mit Abschnitt, Restzeit und HF.
private struct TestLiveView: View {
    @State private var page = 1
    @State private var confirmEnd = false

    var body: some View {
        TabView(selection: $page) {
            ControlsPage(showMetrics: { page = 1 }, requestEnd: { confirmEnd = true }).tag(0)
            SubmaxPage().tag(1)
        }
        .tabViewStyle(.page)
        .endConfirmation(isPresented: $confirmEnd)
    }
}

private struct SubmaxPage: View {
    private let manager = WorkoutManager.shared

    var body: some View {
        Ticking { now, dimmed in
            let stage = SubmaxProtocol.stage(at: now.timeIntervalSince(manager.builder?.startDate ?? now))
            let info = Self.info(stage)
            VStack(alignment: .leading, spacing: 2) {
                Text(info.title).font(.system(size: 13, weight: .bold)).foregroundStyle(.secondary)
                Text(dimmed ? "\(Int((info.remaining / 60).rounded(.up)))'" : Duration.seconds(info.remaining.rounded(.up)).formatted(.time(pattern: .minuteSecond)))
                    .font(.system(size: 44, weight: .semibold, design: .rounded).monospacedDigit())
                    .foregroundStyle(info.color)
                Text(info.detail).font(.system(size: 15, weight: .semibold)).lineLimit(2).minimumScaleFactor(0.8)
                HStack(spacing: 6) {
                    Image(systemName: "heart.fill").font(.system(size: 18)).foregroundStyle(.red)
                    Text(manager.heartRate > 0 ? "\(Int(manager.heartRate))" : "--")
                        .font(.system(size: 28, weight: .semibold, design: .rounded).monospacedDigit())
                }
            }
        }
    }

    private static func info(_ stage: SubmaxProtocol.Stage) -> (title: String, remaining: TimeInterval, detail: String, color: Color) {
        switch stage {
        case .countdown(let remaining): ("BEREIT MACHEN", remaining, "Am ersten Hütchen aufstellen", .secondary)
        case .run(let shuttle, let remaining): ("LAUF · 9 KM/H", remaining, "Strecke \(shuttle) – bei jedem Tippen wenden", .yellow)
        case .recovery(let remaining): ("HINSETZEN · RUHIG", remaining, "Erholung wird gemessen", .green)
        case .done: ("FERTIG", 0, "Wird gespeichert …", .green)
        }
    }
}

/// Sperren, Pause/Fortsetzen, Beenden – getrennt, groß, mit Beschriftung. Im Test ohne Pause (der Takt läuft weiter).
/// Beenden fragt nur an; der Bestätigungsdialog hängt außerhalb der Seiten (`endConfirmation`).
private struct ControlsPage: View {
    let showMetrics: () -> Void
    let requestEnd: () -> Void
    private let manager = WorkoutManager.shared

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                control("Sperren", "drop.fill", .cyan) {
                    WKInterfaceDevice.current().enableWaterLock()
                    showMetrics()
                }
                if manager.test == nil {
                    // Sofort der angeforderte Zustand (E46) – kein zweiter Tipp nötig, bis HealthKit bestätigt.
                    control(manager.displayedPaused ? "Fortsetzen" : "Pause", manager.displayedPaused ? "arrow.clockwise" : "pause.fill", .yellow) {
                        manager.togglePause()
                    }
                }
            }
            control("Beenden", "xmark", .red, action: requestEnd)
        }
    }

    private func control(_ title: String, _ symbol: String, _ color: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: symbol).font(.title2)
                Text(title).font(.caption2)
            }
            .frame(maxWidth: .infinity, minHeight: 56)
        }
        .buttonStyle(.bordered)
        .tint(color)
    }
}

/// Bestätigung zum Beenden (Phase 11.2): am Live-Container statt an einer Seite der Wisch-`TabView`. Präsentationen aus
/// einer Seite heraus sind während eines Seitenwechsels unzuverlässig (der Tipp öffnet nichts, man tippt erneut), und die
/// Seite verschwindet beim Beenden, während der Dialog noch schließt.
private struct EndConfirmation: ViewModifier {
    @Binding var isPresented: Bool
    private let manager = WorkoutManager.shared

    func body(content: Content) -> some View {
        content.confirmationDialog(manager.test != nil ? "Test abbrechen?" : manager.timeline == nil ? "Training beenden?" : "Spiel beenden?",
                                   isPresented: $isPresented, titleVisibility: .visible) {
            if manager.test != nil {
                // Vorzeitig beendet: gespeichert, am iPhone als unvollständig markiert (nicht im Vergleich).
                // Nicht „Abbrechen …“ – das stünde direkt neben dem Abbrechen des Dialogs.
                Button("Test beenden & speichern", role: .destructive) { manager.end() }
            } else if manager.timeline?.kickoff != nil {
                Button("Abpfiff & speichern", role: .destructive) { manager.endMatch() }
                // Ausgewechselt, verletzt, abgebrochen: kein falscher Abpfiff in den Daten.
                Button("Beenden ohne Abpfiff") { manager.end() }
            } else {
                // Training – oder Spiel noch ohne Anpfiff (ausgefallen, nur aufgewärmt): nichts erfinden.
                Button("Beenden & speichern", role: .destructive) { manager.end() }
            }
        }
    }
}

private extension View {
    func endConfirmation(isPresented: Binding<Bool>) -> some View {
        modifier(EndConfirmation(isPresented: isPresented))
    }
}

/// Sekundentakt; gedimmt (Always On) nur jede volle Minute seit Workout-Start – watchOS dimmt und weckt selbst, neue
/// Messwerte (HF, GPS) zeichnen ohnehin sofort neu.
private struct Ticking<Content: View>: View {
    @Environment(\.isLuminanceReduced) private var dimmed
    @ViewBuilder let content: (Date, Bool) -> Content

    var body: some View {
        let start = WorkoutManager.shared.builder?.startDate ?? .now
        TimelineView(.periodic(from: dimmed ? start : .now, by: dimmed ? 60 : 1)) { context in
            content(max(context.date, .now), dimmed)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .padding(.horizontal, 6) // Abstand zur gewölbten Displaykante
        }
    }
}

/// Höchstens 4 Werte, groß, ohne Scrollen (45 mm): der erste als Hauptwert, oben Art bzw. „Pausiert“.
private struct DataPage: View {
    let fields: [WorkoutField]
    private let manager = WorkoutManager.shared

    var body: some View {
        Ticking { now, dimmed in
            VStack(alignment: .leading, spacing: 2) {
                Text(header).font(.system(size: 13, weight: .bold)).foregroundStyle(manager.displayedPaused ? .yellow : .secondary).lineLimit(1)
                ForEach(Array(fields.enumerated()), id: \.element) { index, field in
                    FieldRow(field: field, now: now, dimmed: dimmed, primary: index == 0)
                }
            }
        }
    }

    /// Sprintwerte sind live nur vorläufig – das steht dort, wo sie angezeigt werden (kurz, passt auf 45 mm).
    private var header: String {
        if manager.displayedPaused { return "PAUSIERT" }
        guard fields.contains(where: \.isSprint) else { return manager.sessionType.title.uppercased() }
        return manager.sprints == nil ? "SPRINTS: KEIN BESTWERT" : "SPRINTS VORLÄUFIG"
    }
}

/// Ein Wert: Zahl groß, Einheit und Name klein daneben. HF-Zone als farbiges Abzeichen mit Zonenleiste.
private struct FieldRow: View {
    let field: WorkoutField
    let now: Date
    let dimmed: Bool
    let primary: Bool
    private let manager = WorkoutManager.shared

    var body: some View {
        if field == .heartRateZone {
            ZoneBadge(zone: manager.maxHRReference.flatMap { HeartRateZone.zone(bpm: manager.heartRate, maxHR: $0.value) })
        } else {
            let shown = value
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(shown.value)
                    .font(.system(size: primary ? 40 : 28, weight: .semibold, design: .rounded).monospacedDigit())
                    .foregroundStyle(shown.color)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                Text(shown.unit).font(.system(size: 15, weight: .semibold, design: .rounded)).foregroundStyle(.secondary)
                Spacer(minLength: 2)
                Text(shown.label).font(.system(size: 13, weight: .bold)).foregroundStyle(shown.labelColor).lineLimit(1)
            }
        }
    }

    private var value: (value: String, unit: String, label: String, color: Color, labelColor: Color) {
        func speed(_ metersPerSecond: Double?) -> String { metersPerSecond.map(Format.kmh) ?? "--" }
        let elapsed = manager.builder?.elapsedTime(at: now) ?? 0
        let sprints = manager.sprints
        return switch field {
        case .duration:
            (Duration.seconds(elapsed).formatted(.time(pattern: dimmed ? .hourMinute : .hourMinuteSecond)), "", "DAUER",
             manager.displayedPaused ? .secondary : .yellow, .secondary)
        case .heartRate: (manager.heartRate > 0 ? "\(Int(manager.heartRate))" : "--", "bpm", "HF", .primary, .red)
        case .heartRateZone: ("", "", "", .primary, .secondary) // eigenes Abzeichen
        case .distance: ((manager.distance / 1000).formatted(.number.precision(.fractionLength(2))), "km", "DISTANZ", .primary, .secondary)
        case .currentSpeed: (speed(manager.currentSpeed), "km/h", "TEMPO", .primary, .secondary)
        case .topSpeed: (speed(manager.topSpeed), "km/h", "TOP", .orange, .orange)
        case .lastSprint: (sprints == nil ? "--" : speed(sprints?.last?.peakSpeed), "km/h", "LETZTER", .primary, .green)
        case .sprintCount: (sprints.map { "\($0.count)" } ?? "--", "", "SPRINTS", .primary, .green)
        case .averageSprintSpeed: (speed(sprints?.averageSpeed), "km/h", "Ø SPRINT", .primary, .green)
        case .averageSpeed: (speed(WorkoutManager.averageSpeed(distance: manager.distance, duration: elapsed)), "km/h", "Ø TEMPO", .primary, .secondary)
        case .energy: (manager.energy > 0 ? "\(Int(manager.energy))" : "--", "kcal", "KALORIEN", .primary, .secondary)
        case .load: (manager.heartRate > 0 ? "\(Int(manager.load))" : "--", "", "BELASTUNG", .green, .green)
        }
    }
}

/// Zone groß und farbig („Z4“) plus Leiste Z1–Z5 – auf einen Blick, auch ohne Zahl zu lesen.
private struct ZoneBadge: View {
    @Environment(\.isLuminanceReduced) private var dimmed
    let zone: Int?
    /// Spielseite: nur das Abzeichen neben der HF (Platz für den Phasen-Button).
    var showsBar = true

    var body: some View {
        HStack(spacing: 8) {
            Text(zone.map { "Z\($0)" } ?? "Z–")
                .font(.system(size: 22, weight: .heavy, design: .rounded))
                .foregroundStyle(zone == nil ? Color.primary : .black)
                .padding(.horizontal, 10)
                .padding(.vertical, 2)
                .background((zone.map(Self.color) ?? .gray).opacity(zone == nil ? 0.35 : dimmed ? 0.5 : 1), in: .capsule)
            if showsBar {
                HStack(alignment: .bottom, spacing: 3) {
                    ForEach(1...5, id: \.self) { index in
                        RoundedRectangle(cornerRadius: 2)
                            .fill(Self.color(index).opacity(index == zone ? 1 : 0.3))
                            .frame(height: index == zone ? 16 : 8)
                    }
                }
                .frame(height: 16)
            }
        }
    }

    static func color(_ zone: Int) -> Color {
        switch zone {
        case 1: .gray
        case 2: .blue
        case 3: .green
        case 4: .orange
        default: .red
        }
    }
}

/// Spiel: Phase, Spieluhr groß (Aufwärmen: seit Start; Spiel: Nettospielzeit; Halbzeit: deren Dauer), HF mit Zone und
/// unten der eine passende Button (Anpfiff/Halbzeit/2. Halbzeit, E31). Die Gesamtdauer steht auf den Messwerte-Seiten.
private struct MatchPage: View {
    let timeline: MatchTimeline
    private let manager = WorkoutManager.shared

    var body: some View {
        Ticking { now, dimmed in
            let phase = timeline.phase(at: now)
            let clock = Self.clock(timeline, phase, at: now)
            VStack(alignment: .leading, spacing: 2) {
                Text(manager.displayedPaused ? "PAUSIERT" : Self.title(phase))
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(manager.displayedPaused ? .yellow : .secondary)
                // Gedimmt nur Minuten wie im Fußball (23'), sonst stünden eingefrorene Sekunden da.
                Text(dimmed ? "\(Int((clock / 60).rounded(.up)))'" : Duration.seconds(clock).formatted(.time(pattern: .minuteSecond)))
                    .font(.system(size: 44, weight: .semibold, design: .rounded).monospacedDigit())
                    .foregroundStyle(phase == .halftime ? .orange : phase == .warmup || phase == .notStarted ? .secondary : .yellow)
                HStack(alignment: .center, spacing: 6) {
                    Image(systemName: "heart.fill").font(.system(size: 18)).foregroundStyle(.red)
                    Text(manager.heartRate > 0 ? "\(Int(manager.heartRate))" : "--")
                        .font(.system(size: 28, weight: .semibold, design: .rounded).monospacedDigit())
                    Spacer(minLength: 4)
                    ZoneBadge(zone: manager.maxHRReference.flatMap { HeartRateZone.zone(bpm: manager.heartRate, maxHR: $0.value) }, showsBar: false)
                }
                Spacer(minLength: 4)
                if !dimmed, let action = Self.action(phase) {
                    Button { manager.mark(action.kind) } label: {
                        // Trefferfläche im Label – sonst ist nur der Text antippbar, nicht die ganze Taste.
                        Text(action.title)
                            .font(.system(size: 18, weight: .bold))
                            .frame(maxWidth: .infinity, minHeight: 44)
                    }
                        .buttonStyle(.bordered)
                        .tint(action.color)
                        // Doppeltipp-Sperre sichtbar: 3 s grau statt still verworfen.
                        .disabled(now.timeIntervalSince(timeline.events.last?.date ?? .distantPast) < WorkoutManager.doubleTapInterval)
                }
            }
        }
    }

    private static func action(_ phase: MatchTimeline.Phase) -> (title: String, kind: MatchTimeline.Event.Kind, color: Color)? {
        switch phase {
        case .notStarted, .warmup: ("Anpfiff", .matchStart, .green)
        case .firstHalf: ("Halbzeit", .firstHalfEnd, .orange)
        case .halftime: ("2. Halbzeit", .secondHalfStart, .green)
        case .secondHalf, .ended: nil
        }
    }

    private static func title(_ phase: MatchTimeline.Phase) -> String {
        switch phase {
        case .notStarted, .warmup: "AUFWÄRMEN"
        case .firstHalf: "1. HALBZEIT"
        case .halftime: "HALBZEITPAUSE"
        case .secondHalf: "2. HALBZEIT"
        case .ended: "ABPFIFF"
        }
    }

    private static func clock(_ timeline: MatchTimeline, _ phase: MatchTimeline.Phase, at date: Date) -> TimeInterval {
        if phase == .halftime, let firstHalfEnd = timeline.firstHalfEnd { return date.timeIntervalSince(firstHalfEnd) }
        if phase == .warmup, let warmupStart = timeline.warmupStart { return date.timeIntervalSince(warmupStart) }
        return timeline.playTime(at: date) ?? 0
    }
}

private struct RatingView: View {
    private let manager = WorkoutManager.shared
    private let columns = Array(repeating: GridItem(.flexible(), spacing: 6), count: 3)
    /// Kurz gesperrt: Das Raster erscheint unter dem Finger, der gerade „Beenden“ bestätigt hat – kein Versehens-Wert.
    /// Die Sperre zählt ab dem Beenden (`RatingLock`), nicht ab dem Erscheinen – nach dem Speichern meist schon vorbei.
    @State private var ready = false

    var body: some View {
        ScrollView {
            VStack(spacing: 8) {
                Text("Wie anstrengend war diese Einheit?")
                    .font(.headline)
                    .multilineTextAlignment(.center)
                Text("1 sehr leicht · 10 maximal")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                LazyVGrid(columns: columns, spacing: 6) {
                    ForEach(Array(TrainingFeedback.rpeRange), id: \.self) { value in
                        Button("\(value)") { manager.rate(value) }
                            .font(.system(.title2, design: .rounded).bold().monospacedDigit())
                            .buttonStyle(.bordered)
                            .tint(Self.color(for: value))
                    }
                }
                .disabled(!ready)
                Button("Überspringen") { manager.rate(nil) }
                    .font(.footnote)
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                    .padding(.top, 4)
            }
        }
        .task {
            let wait = RatingLock.remaining(endRequested: manager.endRequestedAt, shown: .now, now: .now)
            if wait > 0 { try? await Task.sleep(for: .seconds(wait)) }
            ready = true
        }
    }

    private static func color(for value: Int) -> Color {
        switch value {
        case ...3: .green
        case ...6: .yellow
        case ...8: .orange
        default: .red
        }
    }
}

private struct SummaryView: View {
    let summary: WorkoutManager.Summary

    var body: some View {
        // „Fertig“ oben erreichbar (Phase 11.2) – sonst erst nach Scrollen durch die ganze Zusammenfassung.
        NavigationStack {
            list
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Fertig") { WorkoutManager.shared.reset() }
                    }
                }
        }
    }

    private var list: some View {
        List {
            if summary.isTest {
                Section("Submax-Lauf") {
                    LabeledContent("Belastungs-HF", value: Format.bpm(summary.submax?.exerciseHR))
                    LabeledContent("HF-Erholung", value: summary.submax?.recoveryDrop.map { "\(Int($0.rounded())) bpm" } ?? "–")
                    Text(summary.submax == nil ? "Zu wenige HF-Werte oder vorzeitig beendet – am iPhone als unvollständig markiert."
                                               : "Verlauf und Vergleich am iPhone unter Leistungstests.")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            Section(summary.isTest ? "Workout" : summary.type.title) {
                LabeledContent("Dauer", value: Format.minutes(summary.duration))
                LabeledContent("Distanz", value: Format.km(summary.distance))
                LabeledContent("Ø Tempo", value: summary.averageSpeed.map { Format.kmh($0) + " km/h" } ?? "–")
                LabeledContent("Max HF", value: Format.bpm(summary.maxHR))
                LabeledContent("Ø HF", value: Format.bpm(summary.averageHR))
                LabeledContent("Kalorien", value: "\(Int(summary.energy)) kcal")
                LabeledContent("Belastung", value: Format.load(summary.load))
                if let rpe = summary.rpe {
                    LabeledContent("Eigene Einschätzung", value: "\(rpe)/10")
                }
                // Gerätetest: Wurde eine Route aufgezeichnet? (Tests ohne GPS)
                if !summary.isTest {
                    LabeledContent("GPS", value: summary.gpsAllowed ? (summary.gpsPoints > 0 ? "\(summary.gpsPoints) Punkte" : "keine Punkte")
                                                                    : "keine Berechtigung")
                }
            }
            if let motion = summary.motion {
                Section("Sensor-Prototyp") {
                    LabeledContent("Modus", value: motion.mode.title)
                    LabeledContent("Akku", value: motion.batteryStart.flatMap { start in motion.batteryEnd.map { "\(Int((start * 100).rounded())) → \(Int(($0 * 100).rounded())) %" } } ?? "–")
                    LabeledContent("CPU", value: motion.cpuSeconds.map { "\(Int($0.rounded())) s" } ?? "–")
                    if let summary = motion.motion {
                        LabeledContent("Rate", value: summary.effectiveRate.map { "\(Int($0.rounded())) Hz" } ?? "–")
                        LabeledContent("Lücken", value: "\(summary.gaps)")
                    }
                    Text("Auswertung am iPhone: Profil › Gerätetest").font(.caption2).foregroundStyle(.secondary)
                }
            }
            if let timeline = summary.timeline, !timeline.displayEntries.isEmpty {
                Section("Timeline") {
                    ForEach(Array(timeline.displayEntries.enumerated()), id: \.offset) { Text($0.element) }
                }
            }
            Button("Fertig") { WorkoutManager.shared.reset() }
        }
    }
}

private extension WorkoutManager.Phase {
    var isStarting: Bool {
        if case .starting = self { true } else { false }
    }
}

#Preview {
    ContentView()
}
