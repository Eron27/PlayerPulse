import SwiftUI

/// Alles, was „Laufwege & Heatmap“ für einen Zeitraum braucht – abseits des Main Threads berechnet (bis ~7000 Punkte).
nonisolated struct RouteAnalysis: Sendable {
    let track: PositionTrack
    /// nil ohne Spielfeld.
    let heatmap: Heatmap?
    let trail: [[PitchPosition]]
    let quality: RouteQuality
    /// Laufweg auf der Karte, getrennt an Lücken.
    let segments: [[GeoPoint]]

    @concurrent static func compute(points: [RoutePoint], intervals: [DateInterval], pauses: [DateInterval], pitch: Pitch?,
                                    rotated: [DateInterval]) async -> RouteAnalysis {
        let track = PositionTrack(points: points, intervals: intervals, pauses: pauses)
        let heatmap = pitch.map { Heatmap(track: track, pitch: $0, rotated: rotated) }
        return RouteAnalysis(track: track, heatmap: heatmap,
                             trail: pitch.map { Heatmap.trail(track: track, pitch: $0, rotated: rotated) } ?? [],
                             quality: RouteQuality(track: track),
                             segments: segments(track))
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

/// „Laufwege & Heatmap“ in der Detailansicht einer GPS-Einheit (E37). Zeigt nur, wo und wie lange – keine taktische
/// Bewertung. Ohne Spielfeld die gespeicherte Route auf der Karte.
struct RouteHeatmapSection: View {
    let session: ActivitySession
    /// Pausen schon entfernt (`RouteReader.route`).
    let points: [RoutePoint]
    let pauses: [DateInterval]
    /// Tatsächlicher Beginn…Ende des Workouts.
    let recording: DateInterval

    private enum Mode: Hashable { case heatmap, map }
    private enum Period: Hashable { case play, firstHalf, secondHalf, warmup }

    private struct Key: Hashable {
        let pitch: Pitch?
        let intervals: [DateInterval]
        let rotated: [DateInterval]
    }

    @State private var mode: Mode?
    @State private var period = Period.play
    /// nil = Standard: im Spiel normalisiert, sobald das geht (bestätigte Angriffsrichtung, beide Halbzeiten).
    @State private var normalized: Bool?
    @State private var showTrail = false
    @State private var picking = false
    @State private var analysis: RouteAnalysis?

    var body: some View {
        let store = PitchStore.shared
        let pitch = store.pitch(for: session.id)
        let attack = store.assignments[session.id]?.attack
        let play = PlayIntervals(session: session)
        let normalizedOn = Self.canNormalize(play: play, attack: attack) && (normalized ?? true) && period != .warmup
        let rotated = normalizedOn ? Self.rotatedHalf(play: play, attack: attack) : []
        let shown = pitch == nil ? Mode.map : mode ?? .heatmap
        Section {
            anchor(pitch: pitch)
                .task(id: Key(pitch: pitch, intervals: intervals(play), rotated: rotated)) {
                    analysis = await RouteAnalysis.compute(points: points, intervals: intervals(play), pauses: pauses, pitch: pitch,
                                                           rotated: rotated)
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
                if shown == .heatmap, let pitch, let heatmap = analysis.heatmap {
                    heatmapView(heatmap, pitch: pitch, analysis: analysis, attack: attack, play: play, normalized: normalizedOn)
                    Toggle("Laufweg anzeigen", isOn: $showTrail)
                    if Self.canNormalize(play: play, attack: attack) {
                        Toggle("Angriff immer nach oben (Seitenwechsel gedreht)", isOn: Binding(get: { normalized ?? true }, set: { normalized = $0 }))
                    }
                } else {
                    RouteMap(segments: analysis.segments, pitch: pitch)
                        .frame(height: 320)
                        .listRowInsets(EdgeInsets())
                }
                pitchRows(pitch: pitch, attack: attack, play: play)
                qualityRows(analysis.quality, onPitchShare: analysis.heatmap?.onPitchShare)
                // Nur die für DIESES Spiel eingetragene Position – nie der Profil-Standard (E32), und nur als Kontext.
                if let position = session.football?.position?.trimmingCharacters(in: .whitespaces), !position.isEmpty {
                    LabeledContent("Eingetragene Position", value: PlayerProfile.positionTitles[position].map { "\(position) · \($0)" } ?? position)
                }
            } else {
                ProgressView()
            }
        } header: {
            Text("Laufwege & Heatmap")
        } footer: {
            Text(footer(play: play, hasPitch: pitch != nil))
        }
    }

    /// Erste Zeile – trägt die Berechnung (läuft erst, wenn der Bereich sichtbar ist) und die Platzauswahl.
    @ViewBuilder
    private func anchor(pitch: Pitch?) -> some View {
        if pitch != nil {
            Picker("Ansicht", selection: Binding(get: { mode ?? .heatmap }, set: { mode = $0 })) {
                Text("Heatmap").tag(Mode.heatmap)
                Text("Karte").tag(Mode.map)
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
                             play: PlayIntervals?, normalized: Bool) -> some View {
        let quality = analysis.quality
        let drawn = quality.rating != .insufficient && heatmap.onPitchSeconds > 0
        VStack(spacing: 6) {
            Text(goalLabel("Tor B", up: true, attack: attack, play: play, normalized: normalized))
                .font(.caption.bold())
                .foregroundStyle(.secondary)
            if drawn {
                HeatmapCanvas(heatmap: heatmap, pitch: pitch, trail: showTrail ? analysis.trail : nil)
                    .frame(maxHeight: 440)
            } else {
                Text(quality.rating == .insufficient
                     ? "Für eine Heatmap reichen die GPS-Daten in diesem Zeitraum nicht: \(quality.issues.joined(separator: ", "))."
                     : "In diesem Zeitraum keine gültigen GPS-Punkte im Platzrahmen.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity, minHeight: 120)
            }
            Text(goalLabel("Tor A", up: false, attack: attack, play: play, normalized: normalized))
                .font(.caption.bold())
                .foregroundStyle(.secondary)
            if drawn {
                HStack(spacing: 6) {
                    Text("wenig")
                    LinearGradient(colors: [0.1, 0.4, 0.7, 1].map(HeatmapCanvas.color), startPoint: .leading, endPoint: .trailing)
                        .frame(height: 6)
                        .clipShape(.capsule)
                    Text("viel Zeit")
                }
                .font(.caption2)
                .foregroundStyle(.secondary)
                Text("Farben relativ zu dieser Ansicht · \(Int((heatmap.onPitchSeconds / 60).rounded())) min im Platzrahmen")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                if quality.rating == .limited {
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        Image(systemName: "exclamationmark.circle.fill")
                        Text("GPS eingeschränkt: \(quality.issues.joined(separator: " · "))")
                    }
                    .font(.caption)
                    .foregroundStyle(.orange)
                }
            }
        }
        .padding(.vertical, 4)
    }

    /// Beschriftung oben/unten – Angriffsrichtung nur bestätigt und im Spiel, nie geraten. Normalisiert ist eine Halbzeit
    /// gedreht, dann gibt es kein festes „Tor A/B“ mehr, nur Angriff oben und das eigene Tor unten.
    private func goalLabel(_ goal: String, up: Bool, attack: AttackDirection?, play: PlayIntervals?, normalized: Bool) -> String {
        guard let attack, let play, period != .warmup else { return goal }
        if normalized { return up ? (period == .play ? "Angriff ↑ (beide Halbzeiten)" : "Angriff ↑") : "eigenes Tor" }
        let firstHalfUp = attack == .towardB
        let note: String? = switch period {
        case .firstHalf: up == firstHalfUp ? "Angriff" : nil
        case .secondHalf: up != firstHalfUp ? "Angriff" : nil
        case .play, .warmup: up == firstHalfUp ? "Angriff 1. HZ" : play.secondHalf != nil ? "Angriff 2. HZ" : nil
        }
        return note.map { "\(goal) · \($0) \(up ? "↑" : "↓")" } ?? goal
    }

    @ViewBuilder
    private func pitchRows(pitch: Pitch?, attack: AttackDirection?, play: PlayIntervals?) -> some View {
        LabeledContent("Spielfeld") {
            Button(pitch.map { $0.name } ?? "festlegen") { picking = true }
                .buttonStyle(.borderless)
        }
        if let pitch, play?.firstHalf != nil {
            Picker("Angriff 1. Halbzeit", selection: Binding(
                get: { attack },
                set: { PitchStore.shared.assign(session.id, to: pitch.id, attack: $0) }
            )) {
                Text("unbekannt").tag(AttackDirection?.none)
                Text("Richtung Tor B").tag(AttackDirection?.some(.towardB))
                Text("Richtung Tor A").tag(AttackDirection?.some(.towardA))
            }
            // Der Platz-Vorschlag gilt erst nach einem bewussten Tipp – die Seitenwahl ist jedes Spiel neu.
            if attack == nil, let suggestion = pitch.attack {
                Button("Vorschlag übernehmen: Richtung \(suggestion == .towardB ? "Tor B" : "Tor A")") {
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
        case .good: ("checkmark.circle.fill", .green)
        case .limited: ("exclamationmark.circle.fill", .orange)
        case .insufficient: ("xmark.circle.fill", .red)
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
        LabeledContent("Gültige GPS-Punkte", value: "\(quality.validPoints)" + (quality.coverage.map { " · \(Self.percent($0)) der Zeit" } ?? ""))
        LabeledContent("Genauigkeit laut Uhr", value: quality.medianAccuracy.map { "~\(Int($0.rounded())) m (Median)" } ?? "–")
        // Kein Teil der GPS-Note: Bank oder Aufwärmen neben dem Platz sind kein GPS-Fehler.
        if let onPitchShare {
            LabeledContent("Im Platzrahmen (±5 m)", value: "\(Self.percent(onPitchShare)) der GPS-Zeit")
            if onPitchShare < 0.5, period != .warmup {
                Text("Bank oder Aufwärmen neben dem Platz? Sonst Spielfeld oder Kalibrierung prüfen.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private static func percent(_ share: Double) -> String { "\(Int((share * 100).rounded())) %" }

    private func footer(play: PlayIntervals?, hasPitch: Bool) -> String {
        var parts = ["Räumlicher Trend aus 1-Hz-GPS (meist ±3–10 m, 4 m geglättet) – keine exakte Position und keine taktische Bewertung.",
                     "Pausen zählen nie."]
        if play != nil {
            parts.append("„Spiel“ = beide Halbzeiten ohne Aufwärmen, Halbzeitpause und Zeit nach dem Abpfiff. Bankzeiten lassen sich aus den Daten nicht ableiten.")
        } else if session.kind.isMatch {
            parts.append("Ohne Anpfiff-Zeitpunkt: ganze Aufzeichnung inkl. Aufwärmen.")
        }
        if hasPitch { parts.append("Punkte bis 5 m außerhalb der Linien zählen am Rand, weiter draußen nicht.") }
        return parts.joined(separator: " ")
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

    /// Seitenwechsel darstellbar nur mit bestätigter Angriffsrichtung und beiden Halbzeiten – fehlt die Halbzeit-Markierung,
    /// wäre sonst das ganze Spiel „1. Halbzeit“ und würde falsch gedreht.
    private static func canNormalize(play: PlayIntervals?, attack: AttackDirection?) -> Bool {
        attack != nil && play?.firstHalf != nil && play?.secondHalf != nil
    }

    /// Die Halbzeit, in der Richtung Tor A angegriffen wird – sie wird um 180° gedreht, damit der Angriff immer oben ist.
    private static func rotatedHalf(play: PlayIntervals?, attack: AttackDirection?) -> [DateInterval] {
        guard let play, let attack else { return [] }
        return [attack == .towardB ? play.secondHalf : play.firstHalf].compactMap { $0 }
    }
}

/// Spielfeld senkrecht (Tor A unten, Tor B oben), Aufenthaltsdichte als Farbfläche, optional der Laufweg.
struct HeatmapCanvas: View {
    let heatmap: Heatmap
    let pitch: Pitch
    let trail: [[PitchPosition]]?

    private static let grass = Color(red: 0.15, green: 0.42, blue: 0.21)

    /// Wenig → viel: Gelb → Rot, zunehmend deckend.
    static func color(_ value: Double) -> Color {
        Color(hue: 0.15 * (1 - value), saturation: 0.95, brightness: 1).opacity(0.35 + 0.55 * value)
    }

    var body: some View {
        Canvas { context, size in
            context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(Self.grass))
            let cellWidth = size.width / CGFloat(heatmap.columns), cellHeight = size.height / CGFloat(heatmap.rows)
            context.drawLayer { layer in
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
            }
            context.stroke(Self.markings(pitch: pitch, size: size), with: .color(.white.opacity(0.85)), lineWidth: 1.2)
            if !Self.isFullSize(pitch) {
                // Kleinfeld: nur eine gestrichelte Orientierungslinie – echte Markierungen wären erfunden.
                var half = Path()
                half.move(to: CGPoint(x: 0, y: size.height / 2))
                half.addLine(to: CGPoint(x: size.width, y: size.height / 2))
                context.stroke(half, with: .color(.white.opacity(0.4)), style: StrokeStyle(lineWidth: 1, dash: [4, 4]))
            }
            if let trail {
                for segment in trail {
                    var path = Path()
                    path.addLines(segment.map { CGPoint(x: $0.x * size.width, y: (1 - $0.y) * size.height) })
                    context.stroke(path, with: .color(.white.opacity(0.7)), lineWidth: 1)
                }
            }
        }
        .aspectRatio(pitch.width / pitch.length, contentMode: .fit)
        .clipShape(.rect(cornerRadius: 6))
        .accessibilityLabel("Heatmap: Aufenthaltsdichte auf dem Spielfeld \(pitch.name)")
    }

    /// Großfeld: nur dort gibt es Mittellinie, Mittelkreis und Strafräume in Normmaßen.
    private static func isFullSize(_ pitch: Pitch) -> Bool { pitch.length >= 90 && pitch.width >= 45 }

    /// Linien maßstäblich; außer dem Rahmen nur auf Großfeldern (sonst wären sie erfunden).
    private static func markings(pitch: Pitch, size: CGSize) -> Path {
        let scale = size.width / pitch.width // pt je m
        var path = Path(CGRect(origin: .zero, size: size).insetBy(dx: 0.6, dy: 0.6))
        let center = CGPoint(x: size.width / 2, y: size.height / 2)
        if isFullSize(pitch) {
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
