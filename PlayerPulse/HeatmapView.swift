import SwiftUI

/// Alles, was „Heatmap & Laufspur“ für einen Zeitraum braucht – abseits des Main Threads berechnet (bis ~7000 Punkte).
nonisolated struct RouteAnalysis: Sendable {
    let track: PositionTrack
    /// nil ohne Spielfeld.
    let heatmap: Heatmap?
    /// Feldzonen und Aufenthaltszentrum aus denselben Punkten wie die Heatmap; nil ohne Spielfeld.
    let zones: ZoneStats?
    let trail: [[PitchPosition]]
    let quality: RouteQuality
    /// Laufspur auf der Karte, getrennt an Lücken.
    let segments: [[GeoPoint]]
    /// Bereits erkannte Sprints des Zeitraums mit ihren GPS-Punkten (E61) – leer ohne Sprints.
    var sprints: [SprintTrack] = []
    /// Heatmap für die Karte (zusammengefasste Flächen) – einmal hier berechnet, nicht bei jedem Zeichnen.
    var heatRuns: [HeatRun] = []

    @concurrent static func compute(points: [RoutePoint], intervals: [DateInterval], pauses: [DateInterval], pitch: Pitch?,
                                    rotated: [DateInterval], efforts: [SprintEffort] = []) async -> RouteAnalysis {
        let track = PositionTrack(points: points, intervals: intervals, pauses: pauses)
        let samples = pitch.map { PitchSamples(track: track, pitch: $0, rotated: rotated) }
        let heatmap = pitch.flatMap { pitch in samples.map { Heatmap(samples: $0, pitch: pitch) } }
        return RouteAnalysis(track: track,
                             heatmap: heatmap,
                             zones: samples.map(ZoneStats.init),
                             trail: pitch.map { Heatmap.trail(track: track, pitch: $0, rotated: rotated) } ?? [],
                             quality: RouteQuality(track: track),
                             segments: segments(track),
                             sprints: SprintTrack.make(efforts: efforts, points: points, pitch: pitch, rotated: rotated),
                             heatRuns: heatmap.map(HeatRun.make) ?? [])
    }

    static func segments(_ track: PositionTrack) -> [[GeoPoint]] {
        var segments: [[GeoPoint]] = []
        var previous: Date?
        for sample in track.samples {
            if let previous, sample.point.date.timeIntervalSince(previous) <= Heatmap.trailGap, !segments.isEmpty {
                segments[segments.count - 1].append(sample.point.position)
            } else {
                segments.append([sample.point.position])
            }
            previous = sample.point.date
        }
        return segments.filter { $0.count > 1 }
    }

    /// Mitte der Route (Median je Achse – robust gegen Ausreißer), für neue Plätze und die Entfernung zu gespeicherten.
    static func center(_ points: [RoutePoint]) -> GeoPoint? {
        let valid = points.filter(PositionTrack.isValid)
        guard !valid.isEmpty else { return nil }
        let latitudes = valid.map(\.position.latitude).sorted(), longitudes = valid.map(\.position.longitude).sorted()
        return GeoPoint(latitude: latitudes[latitudes.count / 2], longitude: longitudes[longitudes.count / 2])
    }
}

extension RouteReader.StoredRoute {
    /// Positionen für Heatmap, Zonen und Karte – an einer Stelle aus der gespeicherten Route.
    var points: [RoutePoint] {
        locations.map { RoutePoint(date: $0.timestamp, position: GeoPoint($0.coordinate), horizontalAccuracy: $0.horizontalAccuracy) }
    }

    var recording: DateInterval { DateInterval(start: start, end: max(start, end)) }
}

/// „Heatmap & Laufspur“ in der Detailansicht einer GPS-Einheit (E37/E38). Zeigt nur, wo und wie lange – keine taktische
/// Bewertung. Ohne Spielfeld die gespeicherte Route auf der Karte.
struct RouteHeatmapSection: View {
    let session: ActivitySession
    /// Pausen schon entfernt (`RouteReader.route`).
    let points: [RoutePoint]
    let pauses: [DateInterval]
    /// Tatsächlicher Beginn…Ende des Workouts.
    let recording: DateInterval
    /// Andere GPS-Fußballeinheiten für den Vergleich.
    let others: [ActivitySession]
    /// Bereits berechnete Sprintauswertung des Session-Details (E61) – nil ohne Bestgeschwindigkeit bzw. kein Fußball.
    var sprints: SprintReport? = nil
    /// E63 – bereits geladene Zeitreihen fürs Abspielen; nil = keine Wiedergabe.
    var replay: ReplaySource? = nil

    /// Wiedergabe öffnen: ganze Einheit oder ein Sprint – mit den Sprints des gewählten Zeitraums (gleiche Nummern).
    private struct ReplayRequest: Identifiable {
        let id = UUID()
        let efforts: [SprintEffort]
        let focus: Int?
    }

    private enum Content: Hashable { case heatmap, sprints }
    private enum Period: Hashable { case play, firstHalf, secondHalf, warmup }

    private struct Key: Hashable {
        let pitch: Pitch?
        let intervals: [DateInterval]
        let rotated: [DateInterval]
        let sprintStarts: [Date]
    }

    /// Darstellung je Gerät gemerkt (reine Ansichts-Vorliebe, kein Datenmodell).
    @AppStorage("pitchStyle") private var style = PitchStyle.classic
    @State private var content = Content.heatmap
    /// Ausgewählter Sprint (Nummer); nil = alle.
    @State private var selected: Int?
    @State private var period = Period.play
    /// nil = Standard: im Spiel normalisiert, sobald das geht (bestätigte Angriffsrichtung, beide Halbzeiten).
    @State private var normalized: Bool?
    @State private var showTrail = false
    @State private var picking = false
    @State private var comparing = false
    @State private var shareImage: UIImage?
    @State private var analysis: RouteAnalysis?
    @State private var replaying: ReplayRequest?

    var body: some View {
        let store = PitchStore.shared
        let pitch = store.pitch(for: session.id)
        let attack = store.assignments[session.id]?.attack
        let play = PlayIntervals(session: session)
        let halfToRotate = play?.rotated(attack: attack)
        let shownStyle = pitch == nil ? PitchStyle.map : style
        // Auf der echten Karte nie drehen – dort gilt die tatsächliche Lage.
        let normalizedOn = halfToRotate != nil && (normalized ?? true) && period != .warmup && shownStyle != .map
        let rotated = normalizedOn ? halfToRotate ?? [] : []
        let efforts = efforts(play)
        // Schwerpunkt nur, wo er etwas aussagt: ohne Drehung über beide Halbzeiten heben sich die Seitenwechsel auf.
        let showsCenter = play == nil || normalizedOn || period != .play
        Section {
            anchor(pitch: pitch)
                .task(id: Key(pitch: pitch, intervals: intervals(play), rotated: rotated, sprintStarts: efforts.map(\.start))) {
                    analysis = await RouteAnalysis.compute(points: points, intervals: intervals(play), pauses: pauses, pitch: pitch,
                                                           rotated: rotated, efforts: efforts)
                }
                .onChange(of: period) { selected = nil }
                .sheet(item: $replaying) { request in
                    if let replay {
                        SessionReplayView(session: session, points: points, pauses: pauses, recording: recording, source: replay,
                                          efforts: request.efforts, focus: request.focus)
                    }
                }
                .sheet(isPresented: $picking) {
                    // Zum Kalibrieren immer die ganze Aufzeichnung, nicht nur den gewählten Zeitraum.
                    PitchPickerView(sessionID: session.id,
                                    segments: RouteAnalysis.segments(PositionTrack(points: points, intervals: [recording], pauses: pauses)),
                                    routeCenter: RouteAnalysis.center(points))
                }
            if let analysis {
                if let play {
                    Picker("Zeitraum", selection: $period) {
                        Text("Spiel").tag(Period.play)
                        if play.firstHalf != nil { Text("1. HZ").tag(Period.firstHalf) }
                        if play.secondHalf != nil { Text("2. HZ").tag(Period.secondHalf) }
                        if play.warmup != nil { Text("Aufwärmen").tag(Period.warmup) }
                    }
                    .pickerStyle(.segmented)
                }
                if sprints != nil {
                    Picker("Inhalt", selection: $content) {
                        Text("Heatmap").tag(Content.heatmap)
                        Text("Sprints").tag(Content.sprints)
                    }
                    .pickerStyle(.segmented)
                    if content == .sprints { sprintChips(analysis.sprints, efforts: efforts) }
                }
                if replay != nil {
                    Button("Einheit abspielen", systemImage: "play.circle") {
                        replaying = ReplayRequest(efforts: efforts, focus: nil)
                    }
                }
                if shownStyle != .map, let pitch, let heatmap = analysis.heatmap {
                    heatmapView(heatmap, pitch: pitch, analysis: analysis, attack: attack, play: play, normalized: normalizedOn,
                                showsCenter: showsCenter && content == .heatmap)
                    if content == .heatmap { Toggle("Laufspur anzeigen", isOn: $showTrail) }
                    if halfToRotate != nil {
                        Toggle("Angriff immer nach oben (Seitenwechsel gedreht)", isOn: Binding(get: { normalized ?? true }, set: { normalized = $0 }))
                    }
                    if let zones = analysis.zones, analysis.quality.rating != .insufficient, zones.seconds > 0 {
                        ZoneBreakdown(zones: zones, oriented: normalizedOn, limited: analysis.quality.rating == .limited,
                                      showsLanes: pitch.isFullSize)
                        // Reihenfolge (Phase 12.4): Feldzonen → Vergleich → Teilen.
                        compareButton
                        // Trainer-Bild im Spiel nur einheitlich ausgerichtet – „Tor A/B“ sagt einem Trainer nichts.
                        if play == nil || normalizedOn {
                            shareButton(pitch: pitch, heatmap: heatmap, analysis: analysis, oriented: normalizedOn,
                                        center: showsCenter ? zones.center : nil)
                        } else {
                            Text("Trainer-Bild: erst die Angriffsrichtung der 1. Halbzeit bestätigen und „Angriff immer nach oben“ einschalten.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                } else {
                    // Karte (E61): Satellitenbild → Spielfeldlinien → Heatmap → Sprints, alles über die bestehende Kalibrierung.
                    RouteMap(segments: pitch == nil || showTrail || content == .heatmap && analysis.heatRuns.isEmpty ? analysis.segments : [],
                             pitch: pitch,
                             heat: content == .heatmap ? analysis.heatmap.map { (heatmap: $0, runs: analysis.heatRuns) } : nil,
                             sprints: content == .sprints ? analysis.sprints : [],
                             selected: selected, fastest: SprintTrack.fastest(analysis.sprints))
                        .frame(height: 360)
                        .listRowInsets(EdgeInsets())
                    if pitch != nil {
                        if content == .heatmap { Toggle("Laufspur anzeigen", isOn: $showTrail) }
                        Label("Echte Lage – nicht gedreht. Die Kalibrierung des Spielfelds stammt aus dem Satellitenbild.", systemImage: "map")
                            .font(.ppFootnote)
                            .foregroundStyle(Palette.textSecondary)
                        compareButton
                    }
                }
                pitchRows(pitch: pitch, attack: attack, play: play)
                qualityRows(analysis.quality, onPitchShare: analysis.heatmap?.onPitchShare)
                // Nur die für DIESES Spiel eingetragene Position – nie der Profil-Standard (E32), und nur als Kontext.
                if let position = session.football?.position?.trimmingCharacters(in: .whitespaces), !position.isEmpty {
                    LabeledContent("Position (eingetragen)", value: PlayerProfile.positionTitles[position].map { "\(position) · \($0)" } ?? position)
                }
            } else {
                LoadingState(text: String(localized: "Berechne Heatmap …"))
            }
        } header: {
            // Eigener Abschnitt „Raum“ – deutlich vom Rest der Einheit getrennt.
            Label("Raum · Heatmap & Laufspur", systemImage: "map.fill")
        } footer: {
            Text(footer(play: play, hasPitch: pitch != nil))
        }
    }

    private var compareButton: some View {
        Button("Mit anderer Einheit vergleichen", systemImage: "rectangle.split.2x1") { comparing = true }
            .sheet(isPresented: $comparing) {
                ComparisonPicker(session: session, others: others)
            }
    }

    /// Erste Zeile – trägt die Berechnung (läuft erst, wenn der Bereich sichtbar ist) und die Platzauswahl.
    @ViewBuilder
    private func anchor(pitch: Pitch?) -> some View {
        if pitch != nil {
            Picker("Darstellung", selection: $style) {
                ForEach(PitchStyle.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
        } else {
            Text("Noch kein Spielfeld festgelegt – hier die gespeicherte GPS-Route. Für die Heatmap unten ein Spielfeld wählen oder anlegen.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
    }

    /// Bei „unzureichend“ keine Farbfläche (sähe genauer aus, als sie ist); bei „eingeschränkt“ der Grund direkt darunter.
    @ViewBuilder
    private func heatmapView(_ heatmap: Heatmap, pitch: Pitch, analysis: RouteAnalysis, attack: AttackDirection?,
                             play: PlayIntervals?, normalized: Bool, showsCenter: Bool) -> some View {
        let quality = analysis.quality
        let drawn = quality.rating != .insufficient && heatmap.onPitchSeconds > 0
        VStack(spacing: 6) {
            Text(goalLabel("Tor B", up: true, attack: attack, play: play, normalized: normalized))
                .font(.caption.bold())
                .foregroundStyle(.secondary)
            if drawn {
                HeatmapCanvas(heatmap: heatmap, pitch: pitch, trail: showTrail && content == .heatmap ? analysis.trail : nil,
                              marks: showsCenter ? analysis.zones?.center.map { [.init(position: $0, label: nil)] } ?? [] : [],
                              style: style, showsHeat: content == .heatmap,
                              sprints: content == .sprints ? analysis.sprints : [],
                              selected: selected, fastest: SprintTrack.fastest(analysis.sprints))
                    .frame(maxHeight: 440)
            } else {
                Text(quality.rating == .insufficient
                     ? String(localized: "Für eine Heatmap reichen die GPS-Daten in diesem Zeitraum nicht: \(quality.issues.joined(separator: ", ")).")
                     : String(localized: "In diesem Zeitraum keine gültigen GPS-Punkte im Platzrahmen."))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity, minHeight: 120)
            }
            Text(goalLabel("Tor A", up: false, attack: attack, play: play, normalized: normalized))
                .font(.caption.bold())
                .foregroundStyle(.secondary)
            if drawn, content == .heatmap {
                HeatmapLegend(minutes: Int((heatmap.onPitchSeconds / 60).rounded()), showsCenter: showsCenter)
                if quality.rating == .limited {
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        Image(systemName: "exclamationmark.circle.fill")
                        Text("GPS eingeschränkt: \(quality.issues.joined(separator: " · "))")
                    }
                    .font(.caption)
                    .foregroundStyle(StatusLevel.moderate.color)
                }
            }
        }
        // Volle Breite: Ohne Legende (Sprint-Modus) säße das Spielfeld sonst links statt mittig.
        .frame(maxWidth: .infinity)
        .padding(.vertical, 4)
    }

    /// Bild rendern (nur auf Tipp) und im Vorschau-Sheet mit dem iOS-Teilen-Menü anbieten.
    @ViewBuilder
    private func shareButton(pitch: Pitch, heatmap: Heatmap, analysis: RouteAnalysis, oriented: Bool, center: PitchPosition?) -> some View {
        if let zones = analysis.zones, let card = TrainerShareCard(session: session, pitch: pitch, zones: zones, quality: analysis.quality,
                                                                 oriented: oriented, period: periodTitle) {
            Button("Bild für Trainer teilen", systemImage: "square.and.arrow.up") {
                // Ohne Laufspur: im kleinen Bild nur Rauschen, das präziser wirkt, als es ist.
                shareImage = TrainerShareImage.render(card: card, heatmap: heatmap, pitch: pitch, center: center)
            }
            .sheet(isPresented: Binding(get: { shareImage != nil }, set: { if !$0 { shareImage = nil } })) {
                if let shareImage { SharePreviewSheet(image: shareImage) }
            }
        }
    }

    private var periodTitle: String {
        guard PlayIntervals(session: session) != nil else { return session.kind.isMatch ? String(localized: "ganze Aufzeichnung") : String(localized: "ganze Einheit") }
        return switch period {
        case .play: String(localized: "beide Halbzeiten")
        case .firstHalf: String(localized: "1. Halbzeit")
        case .secondHalf: String(localized: "2. Halbzeit")
        case .warmup: String(localized: "Aufwärmen")
        }
    }

    /// Beschriftung oben/unten – Richtung nur bestätigt und im Spiel, nie geraten. Normalisiert ist eine Halbzeit gedreht:
    /// dann oben das gegnerische, unten das eigene Tor statt „Tor A/B“.
    private func goalLabel(_ goal: String, up: Bool, attack: AttackDirection?, play: PlayIntervals?, normalized: Bool) -> String {
        guard let attack, let play, period != .warmup else { return goal }
        if normalized { return up ? String(localized: "gegnerisches Tor · Angriff ↑") + (period == .play ? String(localized: " (beide Halbzeiten)") : "") : String(localized: "eigenes Tor") }
        let firstHalfUp = attack == .towardB
        let note: String? = switch period {
        case .firstHalf: up == firstHalfUp ? String(localized: "Angriff") : nil
        case .secondHalf: up != firstHalfUp ? String(localized: "Angriff") : nil
        case .play, .warmup: up == firstHalfUp ? String(localized: "Angriff 1. HZ") : play.secondHalf != nil ? String(localized: "Angriff 2. HZ") : nil
        }
        return note.map { "\(goal) · \($0) \(up ? "↑" : "↓")" } ?? goal
    }

    @ViewBuilder
    private func pitchRows(pitch: Pitch?, attack: AttackDirection?, play: PlayIntervals?) -> some View {
        LabeledContent("Spielfeld") {
            Button(pitch.map { $0.name } ?? String(localized: "festlegen")) { picking = true }
                .buttonStyle(.borderless)
        }
        if let pitch, play?.firstHalf != nil {
            Picker("Angriff 1. Halbzeit", selection: Binding(
                get: { attack },
                set: { PitchStore.shared.assign(session.id, to: pitch.id, attack: $0) }
            )) {
                Text(String(localized: "unbekannt")).tag(AttackDirection?.none)
                Text("Richtung Tor B").tag(AttackDirection?.some(.towardB))
                Text("Richtung Tor A").tag(AttackDirection?.some(.towardA))
            }
            // Der Platz-Vorschlag gilt erst nach einem bewussten Tipp – die Seitenwahl ist jedes Spiel neu.
            if attack == nil, let suggestion = pitch.attack {
                Button("Vorschlag übernehmen: Richtung \(suggestion == .towardB ? String(localized: "Tor B") : String(localized: "Tor A"))") {
                    PitchStore.shared.assign(session.id, to: pitch.id, attack: suggestion)
                }
                .buttonStyle(.borderless)
                .font(.subheadline)
            }
        }
    }

    @ViewBuilder
    private func qualityRows(_ quality: RouteQuality, onPitchShare: Double?) -> some View {
        let (symbol, color): (String, Color) = switch quality.rating {
        case .good: ("checkmark.circle.fill", StatusLevel.good.color)
        case .limited: ("exclamationmark.circle.fill", StatusLevel.moderate.color)
        case .insufficient: ("xmark.circle.fill", StatusLevel.attention.color)
        }
        LabeledContent("GPS-Qualität") {
            // HStack statt Label: Label stapelt Symbol und Text in LabeledContent und verdoppelt die Zeilenhöhe.
            HStack(spacing: 4) {
                Image(systemName: symbol)
                Text(quality.rating.title)
            }
            .foregroundStyle(color)
        }
        if !quality.issues.isEmpty {
            Text(quality.issues.joined(separator: " · ")).font(.caption).foregroundStyle(.secondary)
        }
        // Technische Zahlen eingeklappt (Phase 12.11) – die Note oben reicht für den ersten Blick.
        DisclosureGroup("GPS-Details") {
            LabeledContent("Gültige GPS-Punkte", value: quality.coverage.map { "\(quality.validPoints) · \(Self.percent($0))" } ?? "\(quality.validPoints)")
            LabeledContent("Genauigkeit laut Uhr", value: quality.medianAccuracy.map { String(localized: "~\(Int($0.rounded())) m") } ?? "–")
            if let onPitchShare {
                LabeledContent("Im Platzrahmen (±5 m)", value: Self.percent(onPitchShare))
            }
        }
        // Kein Teil der GPS-Note: Bank oder Aufwärmen neben dem Platz sind kein GPS-Fehler.
        if let onPitchShare {
            if onPitchShare < 0.5, period != .warmup {
                Text("Bank oder Aufwärmen neben dem Platz? Sonst Spielfeld oder Kalibrierung prüfen.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private static func percent(_ share: Double) -> String { String(localized: "\(Int((share * 100).rounded())) %") }

    private func footer(play: PlayIntervals?, hasPitch: Bool) -> String {
        // Kurz (Phase 12.11) – Genauigkeit, Glättung und Randregel stehen im ⓘ der GPS-Qualität.
        if play != nil { return String(localized: "Räumlicher Trend aus GPS – keine exakte Position, keine taktische Bewertung. „Spiel“ = beide Halbzeiten.") }
        if session.kind.isMatch { return String(localized: "Räumlicher Trend aus GPS – ohne Anpfiff-Zeitpunkt die ganze Aufzeichnung.") }
        return String(localized: "Räumlicher Trend aus GPS – keine exakte Position, keine taktische Bewertung.")
    }

    /// Bereits erkannte Sprints des gewählten Zeitraums (E61) – aus dem Sprintbericht, nie neu erkannt.
    private func efforts(_ play: PlayIntervals?) -> [SprintEffort] {
        guard let sprints else { return [] }
        if period == .warmup { return sprints.warmup?.sprints ?? [] }
        guard play != nil else { return sprints.main.sprints }
        let chosen = intervals(play)
        return sprints.main.sprints.filter { sprint in chosen.contains { sprint.start >= $0.start && sprint.start < $0.end } }
    }

    /// Auswahl „Alle | 1 | 2 …“ (schnellster mit Blitz) und eine Zeile zum gewählten Sprint – statt einer Legende.
    @ViewBuilder
    private func sprintChips(_ tracks: [SprintTrack], efforts: [SprintEffort]) -> some View {
        if tracks.isEmpty {
            EmptyHint(icon: "bolt.slash", title: String(localized: "Keine Sprints in diesem Zeitraum"),
                      message: String(localized: "Gezeigt werden nur bereits erkannte Sprints – keine werden ergänzt."))
        } else {
            let fastest = SprintTrack.fastest(tracks)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: Spacing.xs) {
                    FilterChip(title: String(localized: "Alle"), isSelected: selected == nil) { selected = nil }
                    ForEach(tracks, id: \.number) { track in
                        FilterChip(title: track.number == fastest ? "\(track.number) ⚡︎" : "\(track.number)", isSelected: selected == track.number) {
                            selected = selected == track.number ? nil : track.number
                        }
                        .accessibilityLabel(track.summary + (track.number == fastest ? String(localized: ", schnellster") : "")
                                            + (track.isDrawable ? "" : String(localized: ", Strecke nicht verfügbar")))
                    }
                }
            }
            if let shown = tracks.first(where: { $0.number == selected }) {
                // E63: Kennzahlen und Uhrzeiten des gewählten Sprints, direkt abspielbar.
                SprintFacts(track: shown, isFastest: shown.number == fastest)
                if replay != nil {
                    Button("Sprint \(shown.number) abspielen", systemImage: "play.circle") {
                        replaying = ReplayRequest(efforts: efforts, focus: shown.number)
                    }
                }
            }
            SprintLegend()
        }
    }

    /// Gewählter Zeitraum, begrenzt auf die Aufzeichnung. Ohne Timeline mit Anpfiff immer die ganze Aufzeichnung.
    private func intervals(_ play: PlayIntervals?) -> [DateInterval] {
        guard let play else { return [recording] }
        let chosen: [DateInterval?] = switch period {
        case .play: play.halves
        case .firstHalf: [play.firstHalf]
        case .secondHalf: [play.secondHalf]
        case .warmup: [play.warmup]
        }
        return chosen.compactMap { $0?.intersection(with: recording) }.filter { $0.duration > 0 }
    }
}

/// Zeitanteile je Drittel (oben = Tor B bzw. Angriff) und Korridor (links → rechts) – in 5-%-Schritten, ohne Bewertung.
struct ZoneBreakdown: View {
    let zones: ZoneStats
    let oriented: Bool
    let limited: Bool
    /// Korridore nur auf dem Großfeld – auf kleineren Plätzen sind sie schmaler als der GPS-Fehler.
    let showsLanes: Bool
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Zeitanteile").font(.subheadline.bold())
                if limited { Text("· GPS eingeschränkt").font(.caption).foregroundStyle(StatusLevel.moderate.color) }
            }
            ForEach(FieldZones.Third.allCases.reversed(), id: \.self) { third in
                row(third.title(oriented: oriented), percent: zones.thirdPercents[third.rawValue])
            }
            if showsLanes {
                Divider()
                HStack(alignment: .bottom, spacing: 6) {
                    ForEach(FieldZones.Lane.allCases, id: \.self) { lane in
                        column(Self.short(lane), percent: zones.lanePercents[lane.rawValue])
                    }
                }
                Text((oriented ? String(localized: "Links/rechts aus Sicht der eigenen Angriffsrichtung.") : String(localized: "Links/rechts mit Blick auf Tor B."))
                     + String(localized: " Korridore auf 10 % gerundet (ein Halbraum ist nur ~11 m breit)."))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
    }

    /// Balken aus dem gerundeten Wert – so zeigen Text und Balken dasselbe, und 0 % bleibt leer.
    @ViewBuilder
    private func row(_ title: String, percent: Int) -> some View {
        if typeSize.isAccessibilitySize {
            // Große Schrift: feste Spaltenbreiten schnitten „≈ 45 %“ ab – Titel über Balken und Wert (Phase 11.3).
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.subheadline)
                HStack {
                    ShareBar(share: Double(percent) / 100)
                    Text("≈ \(percent) %").font(.subheadline.monospacedDigit()).fixedSize()
                }
            }
        } else {
            HStack {
                Text(title).font(.subheadline).frame(width: 130, alignment: .leading)
                ShareBar(share: Double(percent) / 100)
                Text("≈ \(percent) %").font(.subheadline.monospacedDigit()).frame(width: 54, alignment: .trailing)
            }
        }
    }

    private func column(_ title: String, percent: Int) -> some View {
        VStack(spacing: 4) {
            VStack(spacing: 2) {
                Spacer(minLength: 0)
                Text("≈ \(percent) %").font(.caption.monospacedDigit())
                if percent > 0 {
                    RoundedRectangle(cornerRadius: 3).fill(HeatmapCanvas.color(0.75)).frame(height: 44 * Double(percent) / 100)
                }
            }
            .frame(height: 64)
            Text(title).font(.caption2).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity)
    }

    static func short(_ lane: FieldZones.Lane) -> String {
        switch lane {
        case .left: String(localized: "Flügel L")
        case .leftHalfSpace: String(localized: "Halbraum L")
        case .center: String(localized: "Mitte")
        case .rightHalfSpace: String(localized: "Halbraum R")
        case .right: String(localized: "Flügel R")
        }
    }
}

struct ShareBar: View {
    let share: Double
    /// Messgrößenfarbe (Phase 12.3, z. B. Performance-Faktoren); ohne Angabe die Heatmap-Farbe wie bisher.
    var tint: Color?

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.secondary.opacity(0.2))
                if share > 0 {
                    Capsule().fill(tint ?? HeatmapCanvas.color(0.75)).frame(width: max(4, proxy.size.width * min(share, 1)))
                }
            }
        }
        .frame(height: 8)
    }
}

/// Legende: relative Dichte innerhalb dieser Ansicht – ausdrücklich keine absolute Größe.
struct HeatmapLegend: View {
    let minutes: Int
    var showsCenter = true

    var body: some View {
        VStack(spacing: 3) {
            HStack(spacing: 6) {
                Text(String(localized: "wenig"))
                LinearGradient(colors: [0.05, 0.3, 0.55, 0.8, 1].map(HeatmapCanvas.color), startPoint: .leading, endPoint: .trailing)
                    .frame(height: 6)
                    .clipShape(.capsule)
                Text(String(localized: "viel"))
            }
            Text("hell = länger dort (relativ zu dieser Ansicht) · \(minutes) min auf dem Platz erfasst"
                 + (showsCenter ? String(localized: " · ◎ Schwerpunkt (Mittelwert – kann zwischen zwei Bereichen liegen)") : ""))
                .multilineTextAlignment(.center)
        }
        .font(.caption2)
        .foregroundStyle(.secondary)
    }
}

/// Spielfeld senkrecht (Tor A bzw. eigenes Tor unten), Aufenthaltsdichte als Farbfläche, optional Laufspur und Marker.
/// Farbskala dunkel-violett → hell-gelb: Die Helligkeit trägt die Dichte, lesbar auch bei Rot-Grün-Schwäche und in Graustufen.
struct HeatmapCanvas: View {
    struct Mark {
        let position: PitchPosition
        /// z. B. „1“/„2“; nil = nur der Ring.
        let label: String?
    }

    let heatmap: Heatmap
    let pitch: Pitch
    let trail: [[PitchPosition]]?
    var marks: [Mark] = []
    /// E61 – alle mit Standardwert: Vergleich, Halbzeitvergleich und Trainer-Bild zeichnen unverändert.
    var style: PitchStyle = .classic
    var showsHeat = true
    var sprints: [SprintTrack] = []
    var selected: Int? = nil
    var fastest: Int? = nil

    /// Entsättigter Rasen – die Farbfläche soll sich abheben, nicht der Platz.
    static let pitchColor = PitchPalette.classic
    /// Sprintlinie: Tempo-Farbe (fester Ton – das Spielfeld ist ein Bild, nicht hell/dunkel-abhängig).
    static let sprintColor = Color(hex: MetricKind.speed.pair.dark)
    private static let stops: [(value: Double, red: Double, green: Double, blue: Double)] = [
        (0, 0.20, 0.07, 0.36), (0.35, 0.55, 0.12, 0.42), (0.6, 0.88, 0.33, 0.22), (0.8, 0.98, 0.63, 0.10), (1, 0.99, 0.95, 0.60),
    ]

    /// Wenig → viel: dunkel-violett → hell-gelb, zunehmend deckend.
    static func color(_ value: Double) -> Color {
        let value = min(max(value, 0), 1)
        let upper = stops.firstIndex { $0.value >= value } ?? stops.count - 1
        let lower = max(0, upper - 1)
        let a = stops[lower], b = stops[upper]
        let t = b.value > a.value ? (value - a.value) / (b.value - a.value) : 0
        return Color(red: a.red + (b.red - a.red) * t, green: a.green + (b.green - a.green) * t, blue: a.blue + (b.blue - a.blue) * t)
            .opacity(0.35 + 0.6 * value)
    }

    var body: some View {
        Canvas { context, size in
            context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(style == .light ? PitchPalette.light : Self.pitchColor))
            let cellWidth = size.width / CGFloat(heatmap.columns), cellHeight = size.height / CGFloat(heatmap.rows)
            if showsHeat { context.drawLayer { layer in
                // Nur Darstellung: weicher Übergang zwischen den 2-m-Zellen, die Werte sind schon geglättet.
                layer.addFilter(.blur(radius: max(cellWidth, cellHeight)))
                for row in 0..<heatmap.rows {
                    for column in 0..<heatmap.columns {
                        let value = heatmap.value(column: column, row: row)
                        guard value >= 0.05 else { continue }
                        let cell = CGRect(x: CGFloat(column) * cellWidth, y: size.height - CGFloat(row + 1) * cellHeight,
                                          width: cellWidth + 0.5, height: cellHeight + 0.5)
                        layer.fill(Path(cell), with: .color(Self.color(value)))
                    }
                }
            } }
            context.stroke(Self.markings(pitch: pitch, size: size), with: .color(.white.opacity(style == .light ? 0.95 : 0.7)),
                           lineWidth: style == .light ? 1.6 : 1.2)
            if !pitch.isFullSize {
                // Kleinfeld: nur eine gestrichelte Orientierungslinie – echte Markierungen wären erfunden.
                var half = Path()
                half.move(to: CGPoint(x: 0, y: size.height / 2))
                half.addLine(to: CGPoint(x: size.width, y: size.height / 2))
                context.stroke(half, with: .color(.white.opacity(0.35)), style: StrokeStyle(lineWidth: 1, dash: [4, 4]))
            }
            if let trail {
                for segment in trail {
                    var path = Path()
                    path.addLines(segment.map { CGPoint(x: $0.x * size.width, y: (1 - $0.y) * size.height) })
                    context.stroke(path, with: .color(Color(red: 0.55, green: 0.85, blue: 1).opacity(0.75)), lineWidth: 1)
                }
            }
            Self.drawSprints(sprints, selected: selected, fastest: fastest, in: &context, size: size)
            for mark in marks {
                let point = CGPoint(x: mark.position.x * size.width, y: (1 - mark.position.y) * size.height)
                let ring = Path(ellipseIn: CGRect(x: point.x - 8, y: point.y - 8, width: 16, height: 16))
                context.stroke(ring, with: .color(.black.opacity(0.7)), lineWidth: 4)
                context.stroke(ring, with: .color(.white), lineWidth: 2)
                context.fill(Path(ellipseIn: CGRect(x: point.x - 2, y: point.y - 2, width: 4, height: 4)), with: .color(.white))
                if let label = mark.label {
                    context.draw(Text(label).font(.caption2.bold()).foregroundStyle(.white), at: CGPoint(x: point.x + 14, y: point.y))
                }
            }
        }
        .aspectRatio(pitch.width / pitch.length, contentMode: .fit)
        .clipShape(.rect(cornerRadius: 6))
        .accessibilityLabel(sprints.isEmpty || showsHeat
            ? String(localized: "Heatmap: relative Aufenthaltsdichte auf dem Spielfeld \(pitch.name)")
            : String(localized: "\(sprints.count) \(sprints.count == 1 ? String(localized: "Sprint") : String(localized: "Sprints")) auf dem Spielfeld eingezeichnet")
                + (sprints.first { $0.number == selected }.map { String(localized: ", ausgewählt: \($0.summary)") } ?? ""))
    }

    /// Sprintstrecken (E61): nur die GPS-Punkte im Zeitfenster des Sprints, nicht geklemmt – außerhalb schneidet der Rand.
    /// E63: Start = Ring mit Nummer, Richtung + Ende = Pfeilspitze, schnellster Punkt = Raute (gewählter Sprint). Linienstärke
    /// stetig nach Spitzentempo; schnellster mit hellem Saum und ⚡︎; gewählter kräftig, andere gedimmt.
    static func drawSprints(_ sprints: [SprintTrack], selected: Int?, fastest: Int?, in context: inout GraphicsContext, size: CGSize) {
        func point(_ p: PitchPosition) -> CGPoint { CGPoint(x: p.x * size.width, y: (1 - p.y) * size.height) }
        // Gewählter zuletzt (oben).
        for track in sprints.sorted(by: { ($0.number == selected ? 1 : 0) < ($1.number == selected ? 1 : 0) })
        where track.positions.count >= 2 {
            let active = selected == nil || selected == track.number
            let isFastest = track.number == fastest
            let width: CGFloat = selected == track.number ? 5 : 2 + 2 * SprintTrack.emphasis(track, among: sprints)
            let line = track.positions.map(point)
            var path = Path()
            path.addLines(line)
            let round = StrokeStyle(lineWidth: width + 3, lineCap: .round, lineJoin: .round)
            context.stroke(path, with: .color((isFastest && active ? Color.white : .black).opacity(active ? 0.7 : 0.2)), style: round)
            context.stroke(path, with: .color(sprintColor.opacity(active ? 1 : 0.3)),
                           style: StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round))
            guard active, let start = line.first, let end = line.last else { continue }
            // Richtung und Ende: Pfeilspitze entlang des letzten Abschnitts.
            let previous = line[line.count - 2]
            let angle = atan2(end.y - previous.y, end.x - previous.x)
            let tip = CGPoint(x: end.x + cos(angle) * 6, y: end.y + sin(angle) * 6)
            var arrow = Path()
            arrow.move(to: tip)
            arrow.addLine(to: CGPoint(x: tip.x - cos(angle - 0.5) * 12, y: tip.y - sin(angle - 0.5) * 12))
            arrow.addLine(to: CGPoint(x: tip.x - cos(angle + 0.5) * 12, y: tip.y - sin(angle + 0.5) * 12))
            arrow.closeSubpath()
            context.stroke(arrow, with: .color(.black.opacity(0.7)), lineWidth: 3)
            context.fill(arrow, with: .color(.white))
            // Schnellster Punkt (nur beim gewählten oder einzigen Sprint – sonst zu voll).
            if selected == track.number || sprints.count == 1, let index = track.peakIndex {
                let peak = line[index]
                var diamond = Path()
                diamond.addLines([CGPoint(x: peak.x, y: peak.y - 7), CGPoint(x: peak.x + 7, y: peak.y),
                                  CGPoint(x: peak.x, y: peak.y + 7), CGPoint(x: peak.x - 7, y: peak.y)])
                diamond.closeSubpath()
                context.fill(diamond, with: .color(.white))
                context.stroke(diamond, with: .color(sprintColor), lineWidth: 2)
            }
            // Start zuletzt, damit er nie verdeckt wird.
            let ring = Path(ellipseIn: CGRect(x: start.x - 10, y: start.y - 10, width: 20, height: 20))
            context.fill(ring, with: .color(.black.opacity(0.8)))
            context.stroke(ring, with: .color(isFastest ? .white : sprintColor), lineWidth: 2)
            context.draw(Text(isFastest ? "⚡︎\(track.number)" : "\(track.number)").font(.caption2.bold()).foregroundStyle(.white),
                         at: start)
        }
    }

    /// Linien maßstäblich; außer dem Rahmen nur auf Großfeldern (sonst wären sie erfunden).
    private static func markings(pitch: Pitch, size: CGSize) -> Path {
        let scale = size.width / pitch.width // pt je m
        var path = Path(CGRect(origin: .zero, size: size).insetBy(dx: 0.6, dy: 0.6))
        let center = CGPoint(x: size.width / 2, y: size.height / 2)
        if pitch.isFullSize {
            path.move(to: CGPoint(x: 0, y: size.height / 2))
            path.addLine(to: CGPoint(x: size.width, y: size.height / 2))
            path.addEllipse(in: CGRect(x: center.x - 9.15 * scale, y: center.y - 9.15 * scale, width: 18.3 * scale, height: 18.3 * scale))
            for top in [true, false] {
                for (depth, width) in [(16.5, 40.32), (5.5, 18.32)] {
                    let height = depth * scale
                    path.addRect(CGRect(x: (size.width - width * scale) / 2, y: top ? 0 : size.height - height,
                                        width: width * scale, height: height))
                }
                let spot = 11 * scale
                path.addEllipse(in: CGRect(x: center.x - 1.2, y: (top ? spot : size.height - spot) - 1.2, width: 2.4, height: 2.4))
            }
        }
        return path
    }
}

/// 1. HZ vs. 2. HZ (E38) – immer normalisiert, nur mit bestätigter Angriffsrichtung und beiden Halbzeiten.
struct HalfComparisonSection: View {
    let session: ActivitySession
    let points: [RoutePoint]
    let pauses: [DateInterval]
    let recording: DateInterval

    private struct Key: Hashable {
        let pitch: Pitch
        let attack: AttackDirection?
    }

    @State private var comparison: HalfComparison?

    var body: some View {
        let store = PitchStore.shared
        let attack = store.assignments[session.id]?.attack
        if let pitch = store.pitch(for: session.id), let play = PlayIntervals(session: session), play.firstHalf != nil, play.secondHalf != nil {
            Section {
                Group {
                    if play.rotated(attack: attack) == nil {
                        Text("Für den Vergleich oben die Angriffsrichtung der 1. Halbzeit bestätigen – nach dem Seitenwechsel sind die Halbzeiten sonst nicht vergleichbar.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    } else if let comparison {
                        halves(comparison, pitch: pitch)
                    } else {
                        LoadingState(text: String(localized: "Berechne Halbzeitvergleich …"))
                    }
                }
                .task(id: Key(pitch: pitch, attack: attack)) {
                    comparison = await HalfComparison.compute(points: points, pauses: pauses, recording: recording, pitch: pitch,
                                                              play: play, attack: attack)
                }
                if let comparison, play.rotated(attack: attack) != nil {
                    table(comparison, lanes: pitch.isFullSize)
                }
            } header: {
                Text("1. HZ vs. 2. HZ")
            } footer: {
                Text("Beide Halbzeiten mit Angriff nach oben; Farben je Halbzeit relativ. Nur Lage und Zeit – keine Bewertung. ◎ Schwerpunkt der Halbzeit (Mittelwert).")
            }
        }
    }

    private func halves(_ comparison: HalfComparison, pitch: Pitch) -> some View {
        HStack(alignment: .top, spacing: 12) {
            half(String(localized: "1. HZ"), comparison.first, pitch: pitch)
            half(String(localized: "2. HZ"), comparison.second, pitch: pitch)
        }
        .padding(.vertical, 4)
    }

    private func half(_ title: String, _ side: HalfComparison.Side, pitch: Pitch) -> some View {
        VStack(spacing: 4) {
            Text("\(title) · \(Int((side.zones.seconds / 60).rounded())) min").font(.caption.bold())
            if side.quality.rating == .insufficient || side.zones.seconds == 0 {
                Text("GPS reicht nicht").font(.caption).foregroundStyle(.secondary).frame(maxWidth: .infinity, minHeight: 120)
            } else {
                HeatmapCanvas(heatmap: side.heatmap, pitch: pitch, trail: nil,
                              marks: side.zones.center.map { [.init(position: $0, label: nil)] } ?? [])
                if side.quality.rating == .limited {
                    Text("GPS eingeschränkt").font(.caption2).foregroundStyle(StatusLevel.moderate.color)
                }
            }
        }
        .frame(maxWidth: .infinity)
    }

    private func table(_ comparison: HalfComparison, lanes: Bool) -> some View {
        let sides = [comparison.first, comparison.second, comparison.total]
        var rows = FieldZones.Third.allCases.reversed().map { third in
            ZoneTable.Row(title: third.title(oriented: true), values: sides.map { Self.cell($0.zones.thirdPercents[third.rawValue], $0) })
        }
        if lanes {
            rows += FieldZones.Lane.allCases.enumerated().map { index, lane in
                ZoneTable.Row(title: lane.title, values: sides.map { Self.cell($0.zones.lanePercents[lane.rawValue], $0) }, dividerBefore: index == 0)
            }
        }
        return ZoneTable(columns: [String(localized: "1. HZ"), String(localized: "2. HZ"), String(localized: "Gesamt")], rows: rows)
    }

    private static func cell(_ percent: Int, _ side: HalfComparison.Side) -> String {
        side.quality.rating == .insufficient || side.zones.seconds == 0 ? "–" : "≈ \(percent) %"
    }
}

/// Zeitanteile als Tabelle (Halbzeit- und Einheitenvergleich). Passt das Raster nicht (große Schrift), stehen die Werte je
/// Zeile untereinander statt abgeschnitten (Phase 11.3). Nur Darstellung – die Werte kommen fertig berechnet.
struct ZoneTable: View {
    struct Row {
        let title: String
        let values: [String]
        var dividerBefore = false
    }

    let columns: [String]
    let rows: [Row]

    var body: some View {
        ViewThatFits(in: .horizontal) {
            grid
            stacked
        }
    }

    private var grid: some View {
        Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 6) {
            GridRow {
                Text("")
                ForEach(columns.indices, id: \.self) { Text(columns[$0]).font(.caption.bold()).gridColumnAlignment(.trailing) }
            }
            ForEach(rows.indices, id: \.self) { index in
                if rows[index].dividerBefore { Divider().gridCellUnsizedAxes(.horizontal) }
                GridRow {
                    Text(rows[index].title).font(.caption)
                    ForEach(rows[index].values.indices, id: \.self) { Text(rows[index].values[$0]).font(.caption.monospacedDigit()) }
                }
            }
        }
    }

    private var stacked: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(rows.indices, id: \.self) { index in
                if rows[index].dividerBefore { Divider() }
                VStack(alignment: .leading, spacing: 2) {
                    Text(rows[index].title).font(.caption.bold())
                    Text(zip(columns, rows[index].values).map { "\($0) \($1)" }.joined(separator: " · "))
                        .font(.caption.monospacedDigit())
                }
                .accessibilityElement(children: .combine)
            }
        }
    }
}
