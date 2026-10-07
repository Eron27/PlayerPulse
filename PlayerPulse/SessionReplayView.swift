import MapKit
import SwiftUI

/// Was das Session-Detail für das Abspielen schon geladen hat – für die Wiedergabe wird nichts neu gelesen.
struct ReplaySource {
    /// GPS-Geschwindigkeiten der Route (ungefiltert; `SessionReplay` bereinigt wie die Sprintanalyse).
    let speeds: [SpeedSample]
    let heartRates: [HeartRatePoint]
    /// Zentrale HFmax; nil = keine Zonen.
    let maxHR: Double?
}

/// „Einheit abspielen“ / „Sprint abspielen“ (E63): die aufgezeichnete Route zeitlich abspielen – Position, Tempo, HF und
/// HF-Zone am selben Zeitstempel, Spielabschnitt aus der Timeline. Nur Darstellung vorhandener Daten: keine Interpolation,
/// keine neue Erkennung, eine Aufbereitung beim Öffnen, danach nur Nachschlagen.
struct SessionReplayView: View {
    let session: ActivitySession
    /// Pausen schon entfernt.
    let points: [RoutePoint]
    let pauses: [DateInterval]
    let recording: DateInterval
    let source: ReplaySource
    /// Bereits erkannte Sprints des gewählten Zeitraums – dieselben Nummern wie in „Raum“.
    let efforts: [SprintEffort]
    /// Direkt diesen Sprint abspielen (Nummer); nil = ganze Einheit.
    var focus: Int? = nil

    private enum Mode: Hashable { case whole, sprints }

    private struct Prepared {
        let replay: SessionReplay
        let analysis: RouteAnalysis
        /// Laufspur für die Karte – einmal als Kartenobjekte erzeugt, damit MapKit sie beim Abspielen nicht neu anlegt.
        let trail: [MKPolyline]
        /// Fester Kartenausschnitt über die ganze Route – die Kamera folgt nicht dem wandernden Marker.
        let frame: MKMapRect?
    }

    @AppStorage("pitchStyle") private var style = PitchStyle.classic
    @Environment(\.dismiss) private var dismiss
    @State private var prepared: Prepared?
    @State private var mode = Mode.whole
    /// Gewählter Sprint im Sprint-Modus.
    @State private var sprint: Int?
    @State private var time: Date?
    @State private var playing = false
    @State private var rate = 1.0
    /// Im Sprint-Modus nach dem Ende automatisch weiter („Nur Sprints“); „Sprint X abspielen“ hält nach diesem Sprint.
    @State private var chain = true
    /// Beim Ziehen am Regler angehalten – danach weiter.
    @State private var resumeAfterScrub = false

    /// Tick der Wiedergabe – Werte ändern sich ohnehin nur mit den 1-Hz-Daten.
    private static let tick = 0.25

    var body: some View {
        NavigationStack {
            Group {
                if let prepared, let time {
                    if prepared.replay.isEmpty {
                        EmptyHint(icon: "location.slash", title: String(localized: "Nichts abzuspielen"),
                                  message: String(localized: "Diese Einheit hat keine gültigen GPS-Positionen – ohne Route gibt es keine Wiedergabe."))
                    } else {
                        content(prepared, at: time)
                    }
                } else {
                    LoadingState(text: String(localized: "Bereite Wiedergabe vor …"))
                }
            }
            .navigationTitle(focus == nil ? String(localized: "Einheit abspielen") : String(localized: "Sprint abspielen"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Fertig") { dismiss() } }
                ToolbarItem(placement: .topBarLeading) { settingsMenu }
            }
        }
        .task { await prepare() }
        .task(id: playing) { await play() }
    }

    // MARK: Aufbereitung und Wiedergabe

    private func prepare() async {
        guard prepared == nil else { return }
        let pitch = PitchStore.shared.pitch(for: session.id)
        // Wirkliche Lage, nie gedreht; dieselbe Aufbereitung wie „Raum“ (Spielfeld, Laufspur, Sprint-Strecken).
        let analysis = await RouteAnalysis.compute(points: points, intervals: [recording], pauses: pauses, pitch: pitch,
                                                   rotated: [], efforts: efforts)
        let replay = await SessionReplay.make(points: points, speeds: source.speeds, heartRates: source.heartRates,
                                              maxHR: source.maxHR, segments: session.timeline?.segments(end: recording.end) ?? [],
                                              pauses: pauses, sprints: analysis.sprints, range: recording)
        let trail = analysis.segments.map { segment in MKPolyline(coordinates: segment.map(\.coordinate), count: segment.count) }
        var frame: MKMapRect?
        for line in trail { frame = frame?.union(line.boundingMapRect) ?? line.boundingMapRect }
        let padded = frame.map { rect in rect.insetBy(dx: -rect.width * 0.15 - 40, dy: -rect.height * 0.15 - 40) }
        prepared = Prepared(replay: replay, analysis: analysis, trail: trail, frame: padded)
        if let focus, let track = replay.sprints.first(where: { $0.number == focus }) {
            mode = .sprints
            chain = false
            sprint = focus
            time = replay.window(track).start
        } else {
            time = recording.start
        }
    }

    private func play() async {
        // Tatsächlich vergangene Zeit statt fester Schritte – sonst liefe die Wiedergabe langsamer als angezeigt.
        let clock = ContinuousClock()
        var last = clock.now
        while playing, !Task.isCancelled {
            try? await Task.sleep(for: .seconds(Self.tick))
            guard playing, !Task.isCancelled, let replay = prepared?.replay else { return }
            let now = clock.now
            let elapsed = now - last
            last = now
            let seconds = Double(elapsed.components.seconds) + Double(elapsed.components.attoseconds) / 1e18
            advance(by: seconds * rate, replay)
        }
    }

    /// Weiter um `seconds`; am Ende des Bereichs im Sprint-Modus automatisch zum nächsten Sprint, sonst anhalten.
    private func advance(by seconds: TimeInterval, _ replay: SessionReplay) {
        guard let time else { return }
        let range = playRange(replay)
        let next = time.addingTimeInterval(seconds)
        if next < range.end {
            self.time = next
        } else if mode == .sprints, chain, let sprint, let following = replay.sprint(after: sprint) {
            self.sprint = following.number
            self.time = replay.window(following).start
        } else {
            self.time = range.end
            playing = false
        }
    }

    private func playRange(_ replay: SessionReplay) -> DateInterval {
        guard mode == .sprints, let track = replay.sprints.first(where: { $0.number == sprint }) else { return replay.range }
        return replay.window(track)
    }

    private func select(_ number: Int, _ replay: SessionReplay) {
        guard let track = replay.sprints.first(where: { $0.number == number }) else { return }
        sprint = number
        time = replay.window(track).start
    }

    // MARK: Ansicht

    private func content(_ prepared: Prepared, at time: Date) -> some View {
        let replay = prepared.replay
        let state = replay.state(at: time)
        let range = playRange(replay)
        return ScrollView {
            VStack(alignment: .leading, spacing: Spacing.m) {
                ReplayHeader(state: state, elapsed: time.timeIntervalSince(replay.range.start),
                             hasHeartRate: !replay.heartRates.isEmpty, hasZones: replay.maxHR != nil, hasSegments: !replay.segments.isEmpty)
                stage(prepared, state: state)
                if mode == .sprints { SprintLegend() }
                timeline(replay, range: range, time: time)
                controls(replay)
                options(prepared)
            }
            .padding(Spacing.m)
        }
        .background(Palette.background)
    }

    @ViewBuilder
    private func stage(_ prepared: Prepared, state: SessionReplay.State) -> some View {
        let analysis = prepared.analysis
        let pitch = PitchStore.shared.pitch(for: session.id)
        let tracks = mode == .whole ? analysis.sprints : analysis.sprints.filter { $0.number == sprint }
        let fastest = SprintTrack.fastest(analysis.sprints)
        let selected = mode == .sprints ? sprint : nil
        let onCanvas = pitch != nil && style != .map && analysis.heatmap != nil
        // Position außerhalb des gezeichneten Spielfelds: Marker fehlt dort – deshalb ein Hinweis.
        let outside = onCanvas && state.position.map { point in
            pitch.map { !(0...1).contains(PitchGeometry.position(point.position, pitch: $0).x)
                || !(0...1).contains(PitchGeometry.position(point.position, pitch: $0).y) } ?? false
        } == true
        Group {
            if let pitch, style != .map, let heatmap = analysis.heatmap {
                ReplayPitch(heatmap: heatmap, pitch: pitch, trail: mode == .whole ? analysis.trail : nil, style: style,
                            sprints: tracks, selected: selected, fastest: fastest)
                    .equatable()
                    .overlay { PitchMarker(position: state.position.map { PitchGeometry.position($0.position, pitch: pitch) }) }
                    .frame(maxWidth: .infinity, maxHeight: 420)
            } else {
                RouteMap(segments: [], pitch: pitch, sprints: tracks, selected: selected, fastest: fastest,
                         current: state.position?.position, trail: mode == .whole ? prepared.trail : [], frame: prepared.frame)
                    .frame(height: 380)
                    .clipShape(.rect(cornerRadius: Radius.tile))
            }
        }
        .overlay(alignment: .topLeading) {
            // Lücke sichtbar statt einer stehengebliebenen Position.
            if state.isPaused || state.position == nil || outside {
                Label(state.isPaused ? String(localized: "Pause") : outside ? String(localized: "Außerhalb des Spielfelds") : String(localized: "Keine GPS-Position"),
                      systemImage: state.isPaused ? "pause.circle" : outside ? "arrow.up.left.and.arrow.down.right" : "location.slash")
                    .font(.ppFootnote.weight(.semibold))
                    .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                    .padding(.horizontal, Spacing.xs)
                    .padding(.vertical, Spacing.xxs)
                    .background(.black.opacity(0.7), in: .capsule)
                    .foregroundStyle(.white)
                    .padding(Spacing.xs)
            }
        }
        .accessibilityElement(children: .contain)
    }

    private func timeline(_ replay: SessionReplay, range: DateInterval, time: Date) -> some View {
        let elapsed = time.timeIntervalSince(range.start)
        return VStack(spacing: Spacing.xxs) {
            Slider(value: Binding(get: { min(max(0, elapsed), range.duration) },
                                  set: { self.time = range.start.addingTimeInterval($0) }),
                   in: 0...max(1, range.duration)) { editing in
                // Beim Ziehen anhalten – sonst springt der Regler unter dem Finger weg.
                if editing {
                    resumeAfterScrub = playing
                    playing = false
                } else if resumeAfterScrub {
                    resumeAfterScrub = false
                    playing = true
                }
            }
                .tint(Palette.brand)
                .accessibilityLabel("Zeitleiste")
                .accessibilityValue("\(SessionReplay.spoken(elapsed)) von \(SessionReplay.spoken(range.duration))")
            if mode == .whole {
                ReplayStrip(replay: replay)
            }
            HStack {
                Text(SessionReplay.clock(elapsed))
                Spacer()
                Text(SessionReplay.clock(range.duration))
            }
            .font(.ppFootnote.monospacedDigit())
            .foregroundStyle(Palette.textSecondary)
            .accessibilityHidden(true)
        }
    }

    private func controls(_ replay: SessionReplay) -> some View {
        let sprints = mode == .sprints
        return HStack(spacing: Spacing.l) {
            Spacer()
            Button {
                if sprints, let sprint, let previous = replay.sprints.last(where: { $0.number < sprint }) {
                    select(previous.number, replay)
                } else if !sprints, let time {
                    self.time = max(replay.range.start, time.addingTimeInterval(-10))
                }
            } label: {
                Image(systemName: sprints ? "backward.end.fill" : "gobackward.10")
                    .font(.title2)
                    .frame(minWidth: TouchTarget.minimum, minHeight: TouchTarget.minimum)
                    .contentShape(.rect)
            }
            .disabled(sprints && replay.sprints.first?.number == sprint)
            .accessibilityLabel(sprints ? String(localized: "Vorheriger Sprint") : String(localized: "10 Sekunden zurück"))
            Button {
                if !playing, let time, time >= playRange(replay).end { self.time = playRange(replay).start }
                playing.toggle()
            } label: {
                Image(systemName: playing ? "pause.fill" : "play.fill")
                    .font(.title)
                    .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                    .contentTransition(.symbolEffect(.replace))
                    .foregroundStyle(Palette.onBrand)
                    .frame(width: 60, height: 60)
                    .background(Palette.brand, in: .circle)
            }
            .accessibilityLabel(playing ? String(localized: "Pause") : String(localized: "Abspielen"))
            Button {
                if sprints, let sprint, let next = replay.sprint(after: sprint) {
                    select(next.number, replay)
                } else if !sprints, let time {
                    self.time = min(replay.range.end, time.addingTimeInterval(10))
                }
            } label: {
                Image(systemName: sprints ? "forward.end.fill" : "goforward.10")
                    .font(.title2)
                    .frame(minWidth: TouchTarget.minimum, minHeight: TouchTarget.minimum)
                    .contentShape(.rect)
            }
            .disabled(sprints && replay.sprints.last?.number == sprint)
            .accessibilityLabel(sprints ? String(localized: "Nächster Sprint") : String(localized: "10 Sekunden vor"))
            Spacer()
        }
        .buttonStyle(.plain)
        .foregroundStyle(Palette.textPrimary)
    }

    @ViewBuilder
    private func options(_ prepared: Prepared) -> some View {
        let replay = prepared.replay
        Picker("Abspielen", selection: Binding(get: { mode }, set: { newMode in
            mode = newMode
            chain = true
            if newMode == .sprints, let first = sprint ?? replay.sprints.first?.number { select(first, replay) }
        })) {
            Text("Gesamte Einheit").tag(Mode.whole)
            Text("Sprints").tag(Mode.sprints)
        }
        .pickerStyle(.segmented)
        // Ohne erkannte Sprints gibt es nur die ganze Einheit – kein gesperrter Schalter, kein Erklärtext.
        .opacity(replay.sprints.isEmpty ? 0 : 1)
        .frame(height: replay.sprints.isEmpty ? 0 : nil)
        .accessibilityHidden(replay.sprints.isEmpty)
        if mode == .sprints, !replay.sprints.isEmpty {
            let fastest = SprintTrack.fastest(replay.sprints)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: Spacing.xs) {
                    ForEach(replay.sprints, id: \.number) { track in
                        FilterChip(title: track.number == fastest ? "\(track.number) ⚡︎" : "\(track.number)", isSelected: sprint == track.number) {
                            select(track.number, replay)
                        }
                        .accessibilityLabel(track.summary + (track.number == fastest ? String(localized: ", schnellster") : ""))
                    }
                }
            }
            if let track = replay.sprints.first(where: { $0.number == sprint }) {
                SprintFacts(track: track, isFastest: track.number == fastest)
            }
        }
    }

    /// Darstellung und Tempo der Wiedergabe – selten gebraucht, deshalb im Menü statt als weitere Schalterreihen.
    private var settingsMenu: some View {
        Menu {
            if PitchStore.shared.pitch(for: session.id) != nil {
                Picker("Darstellung", selection: $style) {
                    ForEach(PitchStyle.allCases, id: \.self) { Text($0.title).tag($0) }
                }
            }
            Picker("Geschwindigkeit", selection: $rate) {
                Text(verbatim: "0,5×").tag(0.5)
                Text(verbatim: "1×").tag(1.0)
                Text(verbatim: "2×").tag(2.0)
                if mode == .whole { Text(verbatim: "10×").tag(10.0) }
            }
        } label: {
            Label("Darstellung und Geschwindigkeit", systemImage: "slider.horizontal.3")
        }
        .onChange(of: mode) { if mode == .sprints, rate > 2 { rate = 1 } }
    }
}

/// Kompakter Kopf: Zeit, Abschnitt, Tempo, HF, Zone, Sprint – ein VoiceOver-Element. Feste Zeilen (auch „–“), damit
/// beim Abspielen nichts springt und Regler/Tasten unter dem Finger bleiben.
private struct ReplayHeader: View {
    let state: SessionReplay.State
    /// s seit Beginn der Aufzeichnung.
    let elapsed: TimeInterval
    let hasHeartRate: Bool
    let hasZones: Bool
    let hasSegments: Bool
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let speed = state.speed.map { String(localized: "\(Format.kmh($0)) km/h") } ?? String(localized: "– km/h")
        let heartRate = hasHeartRate ? state.heartRate.map { String(localized: "\(Int($0.rounded())) bpm") } ?? String(localized: "– bpm") : String(localized: "keine HF")
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: Spacing.xxs))
            : AnyLayout(HStackLayout(spacing: Spacing.m))
        VStack(alignment: .leading, spacing: Spacing.xs) {
            HStack(alignment: .firstTextBaseline) {
                Text(SessionReplay.clock(elapsed)).font(.ppHero)
                Spacer()
                if let sprint = state.sprint {
                    Text("Sprint \(sprint)" + (state.phase.map { " · \($0.title)" } ?? ""))
                        .font(.ppFootnote.weight(.semibold))
                        .padding(.horizontal, Spacing.xs)
                        .padding(.vertical, Spacing.xxs)
                        .background(MetricKind.speed.color.opacity(0.15), in: .capsule)
                        .foregroundStyle(MetricKind.speed.color)
                }
            }
            if hasSegments {
                Text(section ?? String(localized: "außerhalb der Spielabschnitte")).font(.ppSecondary).foregroundStyle(Palette.textSecondary)
            }
            layout {
                Label(speed, systemImage: "bolt.fill")
                    .foregroundStyle(MetricKind.speed.color)
                Label(heartRate, systemImage: "heart.fill")
                    .foregroundStyle(MetricKind.heartRate.color)
                if hasZones && hasHeartRate {
                    let color = state.zone.map(HeartRateZonePalette.color) ?? Palette.textSecondary
                    Text(state.zone.map { "Zone \($0)" } ?? String(localized: "Zone –"))
                        .padding(.horizontal, Spacing.xs)
                        .background(color.opacity(0.15), in: .capsule)
                        .foregroundStyle(color)
                }
            }
            .font(.ppBody.monospacedDigit())
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText(speed: speed))
        .accessibilityAddTraits(.updatesFrequently)
    }

    /// Abschnitt der Timeline mit Zeit darin, z. B. „2. Halbzeit · 12:31“.
    private var section: String? {
        guard let segment = state.segment else { return nil }
        return "\(segment.title) · \(SessionReplay.clock(state.date.timeIntervalSince(segment.start)))"
    }

    private func accessibilityText(speed: String) -> String {
        var parts = [String(localized: "Zeit \(SessionReplay.spoken(elapsed))")]
        if let segment = state.segment {
            parts.append("\(segment.title), \(SessionReplay.spoken(state.date.timeIntervalSince(segment.start)))")
        }
        if state.isPaused { parts.append(String(localized: "Pause")) } else if state.position == nil { parts.append(String(localized: "keine GPS-Position")) }
        parts.append(state.speed == nil ? String(localized: "Tempo nicht verfügbar") : speed)
        parts.append(state.heartRate.map { String(localized: "Herzfrequenz \(Int($0.rounded())) bpm") } ?? String(localized: "Herzfrequenz nicht verfügbar"))
        if let zone = state.zone { parts.append("Zone \(zone)") }
        if let sprint = state.sprint { parts.append("Sprint \(sprint)" + (state.phase.map { ", \($0.title)" } ?? "")) }
        return parts.joined(separator: ", ")
    }
}

/// Spielfeld der Wiedergabe – ändert sich nicht mit der Zeit und wird deshalb beim Abspielen nicht neu gezeichnet.
private struct ReplayPitch: View, Equatable {
    let heatmap: Heatmap
    let pitch: Pitch
    let trail: [[PitchPosition]]?
    let style: PitchStyle
    let sprints: [SprintTrack]
    let selected: Int?
    let fastest: Int?

    var body: some View {
        HeatmapCanvas(heatmap: heatmap, pitch: pitch, trail: trail, style: style, showsHeat: false, sprints: sprints,
                      selected: selected, fastest: fastest)
    }
}

/// Aktuelle Position auf dem Spielfeld; außerhalb des Rahmens kein Marker (das Spielfeld schneidet ab).
private struct PitchMarker: View {
    let position: PitchPosition?

    var body: some View {
        GeometryReader { proxy in
            if let position, (0...1).contains(position.x), (0...1).contains(position.y) {
                ReplayMarker()
                    .position(x: position.x * proxy.size.width, y: (1 - position.y) * proxy.size.height)
            }
        }
        .accessibilityHidden(true)
    }
}

/// Zeitleiste unter dem Regler: Spielabschnitte als Bänder, erkannte Sprints als Striche.
private struct ReplayStrip: View {
    let replay: SessionReplay

    var body: some View {
        Canvas { context, size in
            let total = max(1, replay.range.duration)
            func x(_ date: Date) -> CGFloat { CGFloat(date.timeIntervalSince(replay.range.start) / total) * size.width }
            context.fill(Path(roundedRect: CGRect(origin: .zero, size: size), cornerRadius: 2), with: .color(Palette.chartGrid))
            for segment in replay.segments where segment.kind.isHalf {
                let rect = CGRect(x: x(segment.start), y: 0, width: max(1, x(segment.end) - x(segment.start)), height: size.height)
                context.fill(Path(rect), with: .color(Palette.chartHistory))
            }
            for track in replay.sprints {
                context.fill(Path(CGRect(x: x(track.effort.start) - 1, y: 0, width: 2, height: size.height)),
                             with: .color(MetricKind.speed.color))
            }
        }
        .frame(height: 6)
        .accessibilityHidden(true)
    }
}

/// Kennzahlen eines erkannten Sprints (E63) – nur Werte der Erkennung, Uhrzeiten aus den Zeitstempeln.
struct SprintFacts: View {
    let track: SprintTrack
    let isFastest: Bool

    var body: some View {
        let effort = track.effort
        VStack(alignment: .leading, spacing: Spacing.xs) {
            HStack {
                Text(isFastest ? String(localized: "Sprint \(track.number) · schnellster") : "Sprint \(track.number)")
                    .font(.ppTitle)
                Spacer()
                // „Warum gezählt?“ – Methodik hinter ⓘ, nicht als Text auf der Seite.
                InfoButton(explanation: Explanations.sprint,
                           context: MetricContext(value: String(localized: "\(Format.kmh(effort.peakSpeed)) km/h · \(Int(effort.distance.rounded())) m"),
                                                  status: String(localized: "Gezählt: über deiner persönlichen Sprintschwelle, danach gemessenes Abbremsen.")))
            }
            StatRow {
                Stat(label: String(localized: "Spitze"), value: String(localized: "\(Format.kmh(effort.peakSpeed)) km/h"))
                Stat(label: String(localized: "Dauer"), value: String(localized: "\(effort.duration.formatted(.number.precision(.fractionLength(0...1)))) s"))
                Stat(label: String(localized: "Distanz"), value: String(localized: "\(Int(effort.distance.rounded())) m"))
            }
            Text("Start \(Self.clock(effort.start)) · Ende \(Self.clock(effort.end))")
                .font(.ppFootnote.monospacedDigit())
                .foregroundStyle(Palette.textSecondary)
            if !track.isDrawable {
                Text("Strecke nicht verfügbar – zu wenige gültige GPS-Positionen in diesem Zeitfenster.")
                    .font(.ppFootnote)
                    .foregroundStyle(Palette.textSecondary)
            }
        }
    }

    static func clock(_ date: Date) -> String {
        date.formatted(.dateTime.hour().minute().second())
    }
}

/// Was die Zeichen bedeuten (Phase 12.11) – auf Spielfeld und Karte gleich: Ring = Start, Pfeil = Richtung und Ende,
/// Raute = schnellster Punkt, ⚡︎ = schnellster Sprint.
struct SprintLegend: View {
    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: Spacing.s) { items }
            VStack(alignment: .leading, spacing: Spacing.xxs) { items }
        }
        .font(.ppFootnote)
        .foregroundStyle(Palette.textSecondary)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private var items: some View {
        Label("Start", systemImage: "circle")
        Label("Ende", systemImage: "arrowtriangle.up.fill")
        Label("Schnellster Punkt", systemImage: "diamond.fill")
        Label("Schnellster Sprint", systemImage: "bolt.fill")
    }
}
