import HealthKit
import SwiftUI
import WatchKit

struct ContentView: View {
    @Bindable private var manager = WorkoutManager.shared
    /// Bestätigung zum Beenden (Phase 12.7, E56): am beständigen Container statt an der Live-Ansicht, die beim Beenden
    /// verschwindet, während der Dialog noch schließt. Endet das Workout ohne Tipp (Test, System), schließt er sich.
    @State private var confirmEnd = false

    var body: some View {
        // ZStack statt Group (Phase 12.9): Modifier an einer Group gelten für jedes Kind einzeln – der Dialog hinge dann
        // doch wieder an der Phasen-Ansicht, die beim Wechsel verschwindet. Am ZStack hängt er am beständigen Container.
        ZStack {
            switch manager.phase {
            case .idle: StartView()
            case .starting: ProgressStateView(title: String(localized: "Startet …"), symbol: "figure.soccer")
            case .ending: ProgressStateView(title: String(localized: "Wird gespeichert …"), symbol: "checkmark.circle")
            case .countdown(let type): CountdownView(type: type)
            case .running:
                if manager.test == nil { LiveView(requestEnd: { confirmEnd = true }) } else { TestLiveView(requestEnd: { confirmEnd = true }) }
            case .rating: RatingView()
            case .summary(let summary): SummaryView(summary: summary)
            }
        }
        .endConfirmation(isPresented: $confirmEnd)
        .onChange(of: manager.phase.isRunning) { _, running in
            if !running { confirmEnd = false }
        }
        // „OK“ liegt über dem Startmenü – danach dieselbe Doppeltipp-Frist wie nach „Fertig“.
        .alert("Nicht gespeichert", isPresented: Binding(get: { manager.notice != nil }, set: { if !$0 { manager.notice = nil; manager.noteReturn() } })) {
            Button("OK") {}
        } message: {
            Text(manager.notice ?? "")
        }
        .alert("Fehler", isPresented: Binding(get: { manager.errorMessage != nil }, set: { if !$0 { manager.errorMessage = nil; manager.noteReturn() } })) {
            Button("OK") {}
        } message: {
            Text(manager.errorMessage ?? "")
        }
    }
}

private struct StartView: View {
    private let manager = WorkoutManager.shared
    @State private var showSubmax = false
    @State private var showDeviceTest = false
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
                            .frame(maxWidth: .infinity, minHeight: TouchTarget.minimum, alignment: .leading)
                    }
                    .buttonStyle(.bordered)
                    // Primäre Aktion in der Markenfarbe (E50) – wie am iPhone.
                    .tint(type == .training ? Palette.brand : .primary)
                }
                Text("Leistungstest").font(.headline).padding(.top, 6)
                Button {
                    showSubmax = true
                } label: {
                    Label("Submax-Lauf", systemImage: "heart.fill")
                        .frame(maxWidth: .infinity, minHeight: TouchTarget.minimum, alignment: .leading)
                }
                .buttonStyle(.bordered)
                // Gerätetest (Labor) hinter einer Zeile (Phase 12.11) – an der Funktion ändert sich nichts.
                Button {
                    showDeviceTest = true
                } label: {
                    Label("Gerätetest", systemImage: "wrench.and.screwdriver")
                        .font(.caption2)
                        .foregroundStyle(Palette.textSecondary)
                        .frame(maxWidth: .infinity, minHeight: TouchTarget.minimum, alignment: .leading)
                }
                .buttonStyle(.plain)
                .padding(.top, 8)
            }
        }
        .sheet(isPresented: $showDeviceTest) {
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    SyncStatus()
                    // Messmodus Sensor-Prototyp (E41) – A/B-Vergleich für Akku und Datenqualität, Standard „Aus“.
                    Picker("Sensor-Prototyp", selection: $motionMode) {
                        ForEach(MotionPrototypeMode.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                    .font(.caption2)
                }
            }
            .navigationTitle("Gerätetest")
        }
        .task { await manager.requestHealthAccess() }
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
                            .foregroundStyle(Palette.brand)
                            .contentTransition(.numericText(countsDown: true))
                        // Zwei feste Zeilen – auch bei großer Schrift nichts abgeschnitten.
                        Text(type.title).font(.caption2.bold()).foregroundStyle(Palette.textSecondary)
                        Text("Tippen startet sofort").font(.caption2).foregroundStyle(Palette.textSecondary)
                            .minimumScaleFactor(0.8)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Start in \(Self.text(stage)). Tippen startet sofort.")
                Button("Abbrechen", role: .cancel) { manager.cancelCountdown() }
                    .buttonStyle(.bordered)
                    // Erst nach der kurzen Frist (wie Sofortstart) – vorher sichtbar grau, nicht still wirkungslos.
                    .disabled(!(manager.countdown?.canCancel(at: context.date) ?? false))
                    .padding(.top, Spacing.xs) // Abstand zur Sofortstart-Fläche – ein Fehltipp beim Abbrechen startet nicht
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
            Image(systemName: symbol).font(.title2).foregroundStyle(Palette.brand).accessibilityHidden(true)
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
                    .tint(Palette.brand)
                    .padding(.top, 4)
            }
        }
    }

    private static let steps = [
        String(localized: "2 Hütchen, 20 m mit Maßband abgemessen"),
        String(localized: "10 s Countdown, dann 5 min hin und her"),
        String(localized: "Bei jedem Tippen der Uhr am nächsten Hütchen sein (9 km/h)"),
        String(localized: "Danach sofort hinsetzen und sitzen bleiben, bis die Uhr den Test beendet"),
        String(localized: "Gleicher Ort, Schuhe, Tageszeit · ≥ 48 h nach dem Spiel"),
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
                Label(String(localized: "Wartet aufs iPhone: ") + [
                    ratings > 0 ? "\(ratings) \(ratings == 1 ? String(localized: "Bewertung") : String(localized: "Bewertungen"))" : nil,
                    timelines > 0 ? "\(timelines) \(timelines == 1 ? String(localized: "Timeline") : String(localized: "Timelines"))" : nil,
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
    let requestEnd: () -> Void
    private let manager = WorkoutManager.shared
    @State private var page: Page?

    var body: some View {
        let pages = manager.display.pages
        TabView(selection: Binding(get: { current(pageCount: pages.count) }, set: { page = $0 })) {
            ControlsPage(showMetrics: { page = start }, requestEnd: requestEnd).tag(Page.controls)
            if let timeline = manager.timeline {
                MatchPage(timeline: timeline).tag(Page.match)
            }
            ForEach(pages.indices, id: \.self) { index in
                DataPage(fields: pages[index]).tag(Page.data(index))
            }
        }
        .tabViewStyle(.page)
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
    let requestEnd: () -> Void
    @State private var page = 1

    var body: some View {
        TabView(selection: $page) {
            ControlsPage(showMetrics: { page = 1 }, requestEnd: requestEnd).tag(0)
            SubmaxPage().tag(1)
        }
        .tabViewStyle(.page)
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
                    Image(systemName: "heart.fill").font(.system(size: 18)).foregroundStyle(MetricKind.heartRate.color)
                    Text(manager.heartRate > 0 ? "\(Int(manager.heartRate))" : "--")
                        .font(.system(size: 28, weight: .semibold, design: .rounded).monospacedDigit())
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(LiveAccessibility.heartRate(manager.heartRate))
            }
        }
    }

    private static func info(_ stage: SubmaxProtocol.Stage) -> (title: String, remaining: TimeInterval, detail: String, color: Color) {
        switch stage {
        case .countdown(let remaining): (String(localized: "BEREIT MACHEN"), remaining, String(localized: "Am ersten Hütchen aufstellen"), .secondary)
        case .run(let shuttle, let remaining): (String(localized: "LAUF · 9 KM/H"), remaining, String(localized: "Strecke \(shuttle) – bei jedem Tippen wenden"), Palette.brand)
        case .recovery(let remaining): (String(localized: "HINSETZEN · RUHIG"), remaining, String(localized: "Erholung wird gemessen"), StatusLevel.good.color)
        case .done: ("FERTIG", 0, String(localized: "Wird gespeichert …"), StatusLevel.good.color)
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
                control(String(localized: "Sperren"), "drop.fill", StatusLevel.neutral.color) {
                    WKInterfaceDevice.current().enableWaterLock()
                    showMetrics()
                }
                if manager.test == nil {
                    // Sofort der angeforderte Zustand (E46) – kein zweiter Tipp nötig, bis HealthKit bestätigt.
                    control(manager.displayedPaused ? String(localized: "Fortsetzen") : String(localized: "Pause"), manager.displayedPaused ? "play.fill" : "pause.fill", StatusLevel.moderate.color) {
                        manager.togglePause()
                    }
                }
            }
            control(String(localized: "Beenden"), "xmark", StatusLevel.attention.color, action: requestEnd)
        }
    }

    private func control(_ title: String, _ symbol: String, _ color: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: symbol).font(.title2).accessibilityHidden(true)
                Text(title).font(.caption2)
            }
            .frame(maxWidth: .infinity, minHeight: 56)
        }
        .buttonStyle(.bordered)
        .tint(color)
    }
}

/// Bestätigung zum Beenden (Phase 11.2/12.7): nicht an einer Seite der Wisch-`TabView` – Präsentationen aus einer Seite
/// heraus sind während eines Seitenwechsels unzuverlässig (der Tipp öffnet nichts, man tippt erneut). Seit Phase 12.7 am
/// `ContentView`, das beim Wechsel zu „Wird gespeichert …“ bestehen bleibt.
private struct EndConfirmation: ViewModifier {
    @Binding var isPresented: Bool
    private let manager = WorkoutManager.shared

    func body(content: Content) -> some View {
        content.confirmationDialog(manager.test != nil ? String(localized: "Test abbrechen?") : manager.timeline == nil ? String(localized: "Training beenden?") : String(localized: "Spiel beenden?"),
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
                PageHeader(title: header, paused: manager.displayedPaused)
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
        return manager.sprints == nil ? String(localized: "SPRINTS: KEIN BESTWERT") : String(localized: "SPRINTS VORLÄUFIG")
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
                Text(shown.unit).font(.system(size: 15, weight: .semibold, design: .rounded)).foregroundStyle(Palette.textSecondary)
                Spacer(minLength: 2)
                Text(shown.label).font(.system(size: 14, weight: .bold)).foregroundStyle(shown.labelColor).lineLimit(1).minimumScaleFactor(0.8)
            }
            // VoiceOver: ein Satz je Wert („HF 142 bpm“), „--“ als „kein Wert“.
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(LiveAccessibility.label(shown.label, value: shown.value, unit: shown.unit))
        }
    }

    private var value: (value: String, unit: String, label: String, color: Color, labelColor: Color) {
        func speed(_ metersPerSecond: Double?) -> String { metersPerSecond.map(Format.kmh) ?? "--" }
        let elapsed = manager.builder?.elapsedTime(at: now) ?? 0
        let sprints = manager.sprints
        // Farben wie am iPhone (E50): Messgröße statt Systemfarbe – Grün heißt dort „gut“, nicht „Belastung“.
        let heart = MetricKind.heartRate.color, speedColor = MetricKind.speed.color, load = MetricKind.load.color
        let secondary = Palette.textSecondary, primary = Palette.textPrimary
        return switch field {
        case .duration:
            (Duration.seconds(elapsed).formatted(.time(pattern: dimmed ? .hourMinute : .hourMinuteSecond)), "", "DAUER",
             manager.displayedPaused ? secondary : Palette.brand, secondary)
        case .heartRate: (manager.heartRate > 0 ? "\(Int(manager.heartRate))" : "--", "bpm", "HF", primary, heart)
        case .heartRateZone: ("", "", "", primary, secondary) // eigenes Abzeichen
        case .distance: ((manager.distance / 1000).formatted(.number.precision(.fractionLength(2))), "km", "DISTANZ", primary, secondary)
        case .currentSpeed: (speed(manager.currentSpeed), "km/h", "TEMPO", primary, speedColor)
        case .topSpeed: (speed(manager.topSpeed), "km/h", "TOP", speedColor, speedColor)
        case .lastSprint: (sprints == nil ? "--" : speed(sprints?.last?.peakSpeed), "km/h", "LETZTER", primary, speedColor)
        case .sprintCount: (sprints.map { "\($0.count)" } ?? "--", "", "SPRINTS", primary, speedColor)
        case .averageSprintSpeed: (speed(sprints?.averageSpeed), "km/h", String(localized: "Ø SPRINT"), primary, speedColor)
        case .averageSpeed: (speed(WorkoutManager.averageSpeed(distance: manager.distance, duration: elapsed)), "km/h", String(localized: "Ø TEMPO"), primary, secondary)
        case .energy: (manager.energy > 0 ? "\(Int(manager.energy))" : "--", "kcal", "KALORIEN", primary, secondary)
        // Begriff wie am iPhone: „HF-Belastung“ (eine von drei getrennten Belastungsgrößen).
        case .load: (manager.heartRate > 0 ? "\(Int(manager.load))" : "--", "", "HF-BELASTUNG", load, load)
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
            // Gedimmt (Always On) als Umriss in Zonenfarbe statt abgedunkelter Fläche – sonst kaum Kontrast.
            let color = zone.map(HeartRateZonePalette.color) ?? StatusLevel.neutral.color
            Text(zone.map { "Z\($0)" } ?? String(localized: "Z–"))
                .font(.system(size: 22, weight: .heavy, design: .rounded))
                .foregroundStyle(zone == nil ? Palette.textPrimary : dimmed ? color : Palette.onBrand)
                .padding(.horizontal, 10)
                .padding(.vertical, 2)
                .background(zone == nil || dimmed ? Color.clear : color, in: .capsule)
                .overlay(Capsule().strokeBorder(color, lineWidth: zone == nil || dimmed ? 2 : 0))
            if showsBar {
                HStack(alignment: .bottom, spacing: 3) {
                    ForEach(1...5, id: \.self) { index in
                        RoundedRectangle(cornerRadius: 2)
                            .fill(Self.color(index).opacity(index == zone ? 1 : 0.3))
                            .frame(height: index == zone ? 16 : 8)
                    }
                }
                .frame(height: 16)
                .accessibilityHidden(true)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(zone.map { String(localized: "Herzfrequenzzone \($0) von 5") } ?? String(localized: "Herzfrequenzzone unbekannt"))
    }

    /// Dieselbe Zonenskala wie am iPhone (E50).
    static func color(_ zone: Int) -> Color { HeartRateZonePalette.color(zone) }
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
                PageHeader(title: manager.displayedPaused ? "PAUSIERT" : Self.title(phase), paused: manager.displayedPaused)
                // Gedimmt nur Minuten wie im Fußball (23'), sonst stünden eingefrorene Sekunden da.
                Text(dimmed ? "\(Int((clock / 60).rounded(.up)))'" : Duration.seconds(clock).formatted(.time(pattern: .minuteSecond)))
                    .font(.system(size: 44, weight: .semibold, design: .rounded).monospacedDigit())
                    .foregroundStyle(phase == .halftime ? StatusLevel.moderate.color : phase == .warmup || phase == .notStarted ? Palette.textSecondary : Palette.brand)
                HStack(alignment: .center, spacing: 6) {
                    Image(systemName: "heart.fill").font(.system(size: 18)).foregroundStyle(MetricKind.heartRate.color)
                        .accessibilityHidden(true)
                    Text(manager.heartRate > 0 ? "\(Int(manager.heartRate))" : "--")
                        .font(.system(size: 28, weight: .semibold, design: .rounded).monospacedDigit())
                        .accessibilityLabel(LiveAccessibility.heartRate(manager.heartRate))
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
        case .notStarted, .warmup: (String(localized: "Anpfiff"), .matchStart, Palette.brand)
        case .firstHalf: (String(localized: "Halbzeit"), .firstHalfEnd, StatusLevel.moderate.color)
        case .halftime: (String(localized: "2. Halbzeit"), .secondHalfStart, Palette.brand)
        case .secondHalf, .ended: nil
        }
    }

    private static func title(_ phase: MatchTimeline.Phase) -> String {
        switch phase {
        case .notStarted, .warmup: String(localized: "AUFWÄRMEN")
        case .firstHalf: String(localized: "1. HALBZEIT")
        case .halftime: "HALBZEITPAUSE"
        case .secondHalf: String(localized: "2. HALBZEIT")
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
    /// 5 × 2: alle zehn Werte und „Überspringen“ ohne Scrollen auf 45 mm (Phase 12.7) – je Wert 44 pt hoch.
    private let columns = Array(repeating: GridItem(.flexible(), spacing: 4), count: 5)
    /// Kurz gesperrt: Das Raster erscheint unter dem Finger, der gerade „Beenden“ bestätigt hat – kein Versehens-Wert.
    /// Die Sperre zählt ab dem Beenden (`RatingLock`), nicht ab dem Erscheinen – nach dem Speichern meist schon vorbei.
    /// Phase 12.7: schon beim Erscheinen ausgewertet – ist die Sperre vorbei, ist das Raster ab dem ersten Bild bedienbar
    /// (vorher kam `ready` erst mit `.task`, ein sehr schneller erster Tipp konnte ins Leere gehen).
    @State private var ready = RatingLock.remaining(endRequested: WorkoutManager.shared.endRequestedAt, shown: .now, now: .now) == 0

    var body: some View {
        ScrollView {
            VStack(spacing: 6) {
                Text("Wie anstrengend?")
                    .font(.headline)
                    .multilineTextAlignment(.center)
                Text("1 sehr leicht · 10 maximal")
                    .font(.caption2)
                    .foregroundStyle(Palette.textSecondary)
                // Ein Ton für alle Werte (RPE wie am iPhone) – Grün/Rot läse sich wie „gut/schlecht“.
                LazyVGrid(columns: columns, spacing: 4) {
                    ForEach(Array(TrainingFeedback.rpeRange), id: \.self) { value in
                        Button { manager.rate(value) } label: {
                            Text("\(value)")
                                .font(.system(.title3, design: .rounded).bold().monospacedDigit())
                                .minimumScaleFactor(0.7)
                                .frame(maxWidth: .infinity, minHeight: TouchTarget.minimum)
                        }
                        .buttonStyle(RatingButtonStyle())
                        .accessibilityLabel("Anstrengung \(value) von 10")
                    }
                }
                Button { manager.rate(nil) } label: {
                    Text("Überspringen").frame(maxWidth: .infinity, minHeight: TouchTarget.minimum)
                }
                .buttonStyle(.bordered)
            }
            .dynamicTypeSize(...DynamicTypeSize.xxLarge) // größer bricht das Raster
            .disabled(!ready)
        }
        .task {
            guard !ready else { return }
            let wait = RatingLock.remaining(endRequested: manager.endRequestedAt, shown: .now, now: .now)
            if wait > 0 { try? await Task.sleep(for: .seconds(wait)) }
            ready = true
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
                    LabeledContent("HF-Erholung", value: summary.submax?.recoveryDrop.map { String(localized: "\(Int($0.rounded())) bpm") } ?? "–")
                    Text(summary.submax == nil ? String(localized: "Zu wenige HF-Werte oder vorzeitig beendet – am iPhone als unvollständig markiert.")
                                               : String(localized: "Verlauf und Vergleich am iPhone unter Leistungstests."))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            // Das Wichtigste zuerst (Phase 12.7): Dauer, Belastung, eigene Einschätzung, HF – Details darunter, Gerätetest ganz unten.
            Section(summary.isTest ? String(localized: "Workout") : summary.type.title) {
                LabeledContent("Dauer", value: Format.minutes(summary.duration))
                LabeledContent("HF-Belastung", value: Format.load(summary.load))
                if let rpe = summary.rpe {
                    LabeledContent("RPE", value: "\(rpe)/10")
                }
                LabeledContent("Ø HF", value: Format.bpm(summary.averageHR))
            }
            Section("Details") {
                LabeledContent("Max HF", value: Format.bpm(summary.maxHR))
                LabeledContent("Distanz", value: Format.km(summary.distance))
                LabeledContent("Ø Tempo", value: summary.averageSpeed.map { Format.kmh($0) + " km/h" } ?? "–")
                LabeledContent("Kalorien", value: String(localized: "\(Int(summary.energy)) kcal"))
            }
            if let timeline = summary.timeline, !timeline.displayEntries.isEmpty {
                Section("Timeline") {
                    ForEach(Array(timeline.displayEntries.enumerated()), id: \.offset) { Text($0.element) }
                }
            }
            // Gerätetest: Wurde eine Route aufgezeichnet? Nur im Messmodus (Labor) – sonst Entwicklerinfo (Phase 12.11).
            if !summary.isTest, summary.motion != nil {
                Section("Gerätetest") {
                    LabeledContent("GPS", value: summary.gpsAllowed ? (summary.gpsPoints > 0 ? "\(summary.gpsPoints) Punkte" : String(localized: "keine Punkte"))
                                                                    : String(localized: "keine Berechtigung"))
                }
            }
            if let motion = summary.motion {
                Section("Sensor-Prototyp") {
                    LabeledContent("Modus", value: motion.mode.title)
                    LabeledContent("Akku", value: motion.batteryStart.flatMap { start in motion.batteryEnd.map { String(localized: "\(Int((start * 100).rounded())) → \(Int(($0 * 100).rounded())) %") } } ?? "–")
                    LabeledContent("CPU", value: motion.cpuSeconds.map { String(localized: "\(Int($0.rounded())) s") } ?? "–")
                    if let summary = motion.motion {
                        LabeledContent("Rate", value: summary.effectiveRate.map { String(localized: "\(Int($0.rounded())) Hz") } ?? "–")
                        LabeledContent("Lücken", value: "\(summary.gaps)")
                    }
                    Text("Auswertung am iPhone: Profil › Gerätetest").font(.caption2).foregroundStyle(.secondary)
                }
            }
        }
    }
}

/// Bewertungsknopf: kompakte Fläche im RPE-Ton (wie am iPhone), beim Drücken sichtbar heller – der Tipp ist zu sehen,
/// bevor die Zusammenfassung erscheint.
private struct RatingButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(MetricKind.wellness.color)
            .background(MetricKind.wellness.color.opacity(configuration.isPressed ? 0.45 : 0.2), in: .rect(cornerRadius: Radius.chip))
            .scaleEffect(configuration.isPressed ? 0.94 : 1)
            .opacity(isEnabled ? 1 : 0.4)
    }
}

/// Kopfzeile einer Live-Seite: Art bzw. Spielphase; pausiert mit Symbol und Statusfarbe – nie nur über Farbe.
private struct PageHeader: View {
    let title: String
    let paused: Bool

    var body: some View {
        HStack(spacing: 3) {
            if paused { Image(systemName: "pause.fill").accessibilityHidden(true) }
            Text(title)
        }
        .font(.system(size: 14, weight: .bold))
        .foregroundStyle(paused ? StatusLevel.moderate.color : Palette.textSecondary)
        .lineLimit(1)
        .minimumScaleFactor(0.8)
    }
}

/// VoiceOver-Texte der Live-Werte (Phase 12.7): ein Satz je Wert, „--“ als „kein Wert“.
enum LiveAccessibility {
    static func label(_ name: String, value: String, unit: String) -> String {
        guard value != "--", !value.isEmpty else { return String(localized: "\(name) kein Wert") }
        return [name, value, unit].filter { !$0.isEmpty }.joined(separator: " ")
    }

    static func heartRate(_ bpm: Double) -> String {
        label(String(localized: "Herzfrequenz"), value: bpm > 0 ? "\(Int(bpm))" : "--", unit: "bpm")
    }
}

private extension WorkoutManager.Phase {
    var isRunning: Bool {
        if case .running = self { true } else { false }
    }
}

#Preview {
    ContentView()
}
