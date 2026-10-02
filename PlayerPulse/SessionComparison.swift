import SwiftUI

/// Zweite Einheit für den Vergleich wählen (E38) – GPS-Fußballeinheiten; ohne Spielfeld gibt es keine Heatmap zum Vergleichen.
struct ComparisonPicker: View {
    let session: ActivitySession
    let others: [ActivitySession]
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                if others.isEmpty {
                    Text("Noch keine weitere Fußballeinheit mit GPS.").foregroundStyle(.secondary)
                }
                ForEach(others.sorted { $0.start > $1.start }) { other in
                    let pitch = PitchStore.shared.pitch(for: other.id)
                    NavigationLink {
                        SessionComparisonView(sessions: [session, other])
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(ComparisonSide.title(other)).font(.headline)
                            Text(other.start.formatted(date: .abbreviated, time: .shortened) + " · " + (pitch?.name ?? "kein Spielfeld festgelegt"))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .disabled(pitch == nil)
                }
            }
            .navigationTitle("Vergleichen mit …")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Fertig") { dismiss() } }
            }
        }
    }
}

/// Eine Seite des Vergleichs: dieselbe Analyse wie in der Detailansicht – Spielzeit (beide Halbzeiten) bzw. ganze Einheit;
/// normalisiert nur mit bestätigter Angriffsrichtung und beiden Halbzeiten.
struct ComparisonSide {
    let pitch: Pitch
    let analysis: RouteAnalysis
    let oriented: Bool
    /// Schwerpunkt nur mit Aussage: ausgerichtet, Training oder nur eine Halbzeit – ungedreht über beide Halbzeiten nicht.
    let showsCenter: Bool

    static func title(_ session: ActivitySession) -> String {
        session.kind.isFootball ? session.kind.sessionType.title : session.title
    }

    static func load(_ session: ActivitySession) async -> ComparisonSide? {
        let store = PitchStore.shared
        guard let id = session.workoutID, let pitch = store.pitch(for: session.id),
              let route = try? await RouteReader.route(workoutID: id) else { return nil }
        let recording = route.recording
        let play = PlayIntervals(session: session)
        let rotated = play?.rotated(attack: store.assignments[session.id]?.attack) ?? []
        let intervals = (play?.halves ?? [recording]).compactMap { $0.intersection(with: recording) }.filter { $0.duration > 0 }
        let analysis = await RouteAnalysis.compute(points: route.points, intervals: intervals, pauses: route.pauses, pitch: pitch,
                                                   rotated: rotated)
        return ComparisonSide(pitch: pitch, analysis: analysis, oriented: !rotated.isEmpty,
                              showsCenter: !rotated.isEmpty || play?.secondHalf == nil)
    }

    /// Nur bei brauchbarem GPS gibt es Werte – sonst „–“ statt einer Scheinzahl.
    var zones: ZoneStats? {
        guard analysis.quality.rating != .insufficient, let zones = analysis.zones, zones.seconds > 0 else { return nil }
        return zones
    }
}

/// Zwei Einheiten nebeneinander: Heatmap, Aufenthaltszentrum, Zeitanteile, GPS-Qualität – nur Unterschiede, keine Bewertung.
/// Verschiedene Plätze sind über die relativen Platzkoordinaten (0…1) vergleichbar.
struct SessionComparisonView: View {
    let sessions: [ActivitySession]
    @State private var sides: [UUID: ComparisonSide] = [:]
    @State private var loaded = false

    var body: some View {
        List {
            Section {
                HStack(alignment: .top, spacing: 12) {
                    ForEach(sessions) { column($0) }
                }
                .padding(.vertical, 4)
            } footer: {
                Text(orientationNote + " Farben je Einheit relativ, nicht zwischen den Einheiten geeicht.")
            }
            if loaded, sessions.allSatisfy({ sides[$0.id]?.zones != nil }) {
                Section {
                    table
                } header: {
                    Text("Zeitanteile")
                } footer: {
                    Text("Unterschiede bis ~10 %-Punkte liegen im GPS-Rauschen. Keine Bewertung – nur Lage und Zeit aus 1-Hz-GPS.")
                }
            }
        }
        .navigationTitle("Vergleich")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            for session in sessions where sides[session.id] == nil {
                if let side = await ComparisonSide.load(session) { sides[session.id] = side }
            }
            loaded = true
        }
    }

    private func column(_ session: ActivitySession) -> some View {
        VStack(spacing: 4) {
            Text(ComparisonSide.title(session)).font(.subheadline.bold())
            Text(session.start.formatted(date: .abbreviated, time: .shortened)).font(.caption).foregroundStyle(.secondary)
            if let side = sides[session.id] {
                Text("\(side.pitch.name) · \(side.oriented ? "Angriff ↑" : "Tor B oben")")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
                if let heatmap = side.analysis.heatmap, let zones = side.zones {
                    HeatmapCanvas(heatmap: heatmap, pitch: side.pitch, trail: nil,
                                  marks: side.showsCenter ? zones.center.map { [.init(position: $0, label: nil)] } ?? [] : [])
                    Text("\(Int((zones.seconds / 60).rounded())) min im Platzrahmen").font(.caption2).foregroundStyle(.secondary)
                } else {
                    Text("GPS reicht nicht für eine Heatmap").font(.caption).foregroundStyle(.secondary).frame(minHeight: 120)
                }
                Text("GPS \(side.analysis.quality.rating.title)")
                    .font(.caption2.bold())
                    .foregroundStyle(side.analysis.quality.rating == .good ? .green : side.analysis.quality.rating == .limited ? .orange : .red)
            } else if loaded {
                Text("Keine Route oder kein Spielfeld").font(.caption).foregroundStyle(.secondary).frame(minHeight: 120)
            } else {
                LoadingState(text: "Lade Vergleichseinheit …").frame(minHeight: 120)
            }
        }
        .frame(maxWidth: .infinity)
    }

    /// Gleiche Ausrichtung: alle Zonen. Gemischt: nur Zeilen, die sich bei der 180°-Drehung nicht ändern (Mitte bleibt Mitte,
    /// beide Tor-Drittel bzw. Halbräume bzw. Flügel zusammen) – sonst stünden gedrehte und ungedrehte Werte unter einem Namen.
    private var table: some View {
        let zones = sessions.map { sides[$0.id]?.zones }
        let orientations = sessions.compactMap { sides[$0.id]?.oriented }
        let same = Set(orientations).count <= 1
        let oriented = orientations.allSatisfy { $0 }
        let lanes = sessions.allSatisfy { sides[$0.id]?.pitch.isFullSize == true }
        return Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 6) {
            GridRow {
                Text("")
                ForEach(sessions) { Text($0.start.formatted(.dateTime.day().month(.twoDigits))).font(.caption.bold()).gridColumnAlignment(.trailing) }
            }
            if same {
                ForEach(FieldZones.Third.allCases.reversed(), id: \.self) { third in
                    row(third.title(oriented: oriented), zones.map { $0?.thirdPercents[third.rawValue] })
                }
                if lanes {
                    Divider().gridCellUnsizedAxes(.horizontal)
                    ForEach(FieldZones.Lane.allCases, id: \.self) { lane in
                        row(lane.title, zones.map { $0?.lanePercents[lane.rawValue] })
                    }
                }
            } else {
                // Richtungsunabhängige Gruppen, wieder zusammen 100 %.
                let thirds = zones.map { $0.map { ZoneStats.rounded([$0.thirds[0] + $0.thirds[2], $0.thirds[1]]) } }
                row("beide Tor-Drittel", thirds.map { $0?[0] })
                row("mittleres Drittel", thirds.map { $0?[1] })
                if lanes {
                    let groups = zones.map { $0.map { z in
                        ZoneStats.rounded([z.lanes[0] + z.lanes[4], z.lanes[1] + z.lanes[3], z.lanes[2]], step: ZoneStats.laneStep)
                    } }
                    Divider().gridCellUnsizedAxes(.horizontal)
                    row("Flügel (beide)", groups.map { $0?[0] })
                    row("Halbräume (beide)", groups.map { $0?[1] })
                    row("Mitte", groups.map { $0?[2] })
                }
            }
        }
    }

    private func row(_ title: String, _ percents: [Int?]) -> some View {
        GridRow {
            Text(title).font(.caption)
            ForEach(percents.indices, id: \.self) { index in
                Text(percents[index].map { "≈ \($0) %" } ?? "–").font(.caption.monospacedDigit())
            }
        }
    }

    /// Unterschiedliche Ausrichtung offen sagen – dann bedeutet oben/unten nicht dasselbe.
    private var orientationNote: String {
        let oriented = sessions.compactMap { sides[$0.id]?.oriented }
        guard oriented.count == sessions.count else { return "Spiel: beide Halbzeiten; Training: ganze Einheit." }
        if oriented.allSatisfy({ $0 }) { return "Beide mit Angriff nach oben (Seitenwechsel gedreht). ◎ Aufenthaltszentrum." }
        if oriented.allSatisfy({ !$0 }) { return "Beide wie kalibriert: Tor B oben, links/rechts mit Blick auf Tor B. ◎ Aufenthaltszentrum." }
        return "Achtung: Eine Einheit ist nach Angriffsrichtung ausgerichtet, die andere wie kalibriert – oben/unten und links/rechts bedeuten nicht dasselbe. Die Tabelle zeigt deshalb nur richtungsunabhängige Zonen."
    }
}
