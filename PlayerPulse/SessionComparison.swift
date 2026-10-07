import SwiftUI

/// Zweite Einheit für den Vergleich wählen (E38) – GPS-Fußballeinheiten; ohne Spielfeld gibt es keine Heatmap zum Vergleichen.
struct ComparisonPicker: View {
    let session: ActivitySession
    let others: [ActivitySession]
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            // Phase 12.4: Kennzahlen gehen immer; Heatmaps nur, wo beide Einheiten ein Spielfeld haben. Vorschlag oben: die
            // letzte Einheit derselben Art davor.
            let sorted = others.sorted { $0.start > $1.start }
            let suggestion = sorted.first { $0.start < session.start && $0.kind.sessionType == session.kind.sessionType }
            List {
                if others.isEmpty {
                    EmptyHint(.noData, title: String(localized: "Noch keine Vergleichseinheit"),
                              message: String(localized: "Sobald es eine weitere Fußballeinheit gibt, lässt sie sich hier gegenüberstellen."))
                }
                if let suggestion {
                    Section("Vorschlag · vorherige gleiche Art") { row(suggestion) }
                }
                if !sorted.isEmpty {
                    Section("Alle Einheiten") {
                        ForEach(sorted) { row($0) }
                    }
                }
            }
            .navigationTitle("Vergleichen mit …")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Fertig") { dismiss() } }
            }
        }
    }
}

/// Kennzahlen zweier Einheiten nebeneinander (Phase 12.4): nur Zeilen, die BEIDE Einheiten haben – nichts geschätzt.
/// Belastung nur in derselben Messgröße (Session-RPE, sonst HF-Belastung, E28); Unterschied = zweite minus erste.
/// Keine Bewertung „besser/schlechter“.
nonisolated struct SessionMetricComparison: Equatable {
    struct Row: Equatable {
        let title: String
        let first: String
        let second: String
        let difference: String
    }

    let rows: [Row]

    /// `speeds`: gespeicherte Höchstgeschwindigkeit je Workout (m/s, Sprint-Cache) – nil = keine.
    init(_ first: ActivitySession, _ second: ActivitySession, speeds: (ActivitySession) -> Double? = { _ in nil }) {
        var rows: [Row] = []
        func add(_ title: String, _ a: Double?, _ b: Double?, format: (Double) -> String, delta: (Double) -> String) {
            guard let a, let b else { return }
            rows.append(Row(title: title, first: format(a), second: format(b), difference: delta(b - a)))
        }
        func signed(_ value: Double, _ text: String) -> String { (value > 0 ? "+" : value < 0 ? "−" : "±") + text }
        add(String(localized: "Dauer"), first.duration, second.duration, format: Format.minutes) { signed($0, String(localized: "\(Int(abs($0) / 60)) min")) }
        add(String(localized: "Distanz"), first.distance, second.distance, format: Format.km) { signed($0, Format.km(abs($0))) }
        add(String(localized: "Ø HF"), first.heartRate?.average, second.heartRate?.average, format: Format.bpm) { signed($0, Format.bpm(abs($0))) }
        if let a = first.load(.sessionRPE)?.load, let b = second.load(.sessionRPE)?.load {
            add("Session-RPE", a, b, format: Format.load) { signed($0, Format.load(abs($0))) }
        } else {
            add("HF-Belastung", first.heartRate?.load, second.heartRate?.load, format: Format.load) { signed($0, Format.load(abs($0))) }
        }
        add(String(localized: "Höchstgeschwindigkeit"), speeds(first), speeds(second), format: { Format.kmh($0) + " km/h" }) {
            signed($0, Format.kmh(abs($0)) + " km/h")
        }
        self.rows = rows
    }
}

extension ComparisonPicker {
    fileprivate func row(_ other: ActivitySession) -> some View {
        let pitch = PitchStore.shared.pitch(for: other.id)
        return NavigationLink {
            SessionComparisonView(sessions: [session, other])
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text(ComparisonSide.title(other)).font(.ppTitle)
                Text(other.start.formatted(date: .abbreviated, time: .shortened) + " · " + (pitch?.name ?? String(localized: "ohne Spielfeld: nur Kennzahlen")))
                    .font(.ppFootnote)
                    .foregroundStyle(Palette.textSecondary)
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
            // Vergleichseinheit (Phase 12.4): Kennzahlen zuerst, nur was beide haben; danach der Raum (Heatmaps).
            if sessions.count == 2 {
                let metrics = SessionMetricComparison(sessions[0], sessions[1]) { session in
                    session.workoutID.flatMap { SprintStore.shared.current($0)?.maxSpeed }
                }
                Section {
                    ZoneTable(columns: sessions.map { $0.start.formatted(.dateTime.day().month(.twoDigits)) } + ["Δ"],
                              rows: metrics.rows.map { ZoneTable.Row(title: $0.title, values: [$0.first, $0.second, $0.difference]) })
                    if metrics.rows.isEmpty {
                        Text("Keine Kennzahl, die beide Einheiten haben.").font(.ppSecondary).foregroundStyle(Palette.textSecondary)
                    }
                } header: {
                    Text("Vergleichseinheit · \(ComparisonSide.title(sessions[1])), \(sessions[1].start.formatted(date: .abbreviated, time: .shortened))")
                } footer: {
                    Text("Δ = zweite minus erste Einheit. Nur Werte, die beide haben – keine Bewertung.")
                }
            }
            Section {
                HStack(alignment: .top, spacing: 12) {
                    ForEach(sessions) { column($0) }
                }
                .padding(.vertical, 4)
            } header: {
                Text("Raum")
            } footer: {
                Text(orientationNote + String(localized: " Farben je Einheit relativ, nicht zwischen den Einheiten geeicht."))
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
                Text("\(side.pitch.name) · \(side.oriented ? String(localized: "Angriff ↑") : String(localized: "Tor B oben"))")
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
                    .foregroundStyle((side.analysis.quality.rating == .good ? StatusLevel.good : side.analysis.quality.rating == .limited ? .moderate : .attention).color)
            } else if loaded {
                Text("Keine Route oder kein Spielfeld").font(.caption).foregroundStyle(.secondary).frame(minHeight: 120)
            } else {
                LoadingState(text: String(localized: "Lade Vergleichseinheit …")).frame(minHeight: 120)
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
        var rows: [ZoneTable.Row] = []
        if same {
            rows += FieldZones.Third.allCases.reversed().map { third in
                row(third.title(oriented: oriented), zones.map { $0?.thirdPercents[third.rawValue] })
            }
            if lanes {
                rows += FieldZones.Lane.allCases.enumerated().map { index, lane in
                    row(lane.title, zones.map { $0?.lanePercents[lane.rawValue] }, dividerBefore: index == 0)
                }
            }
        } else {
            // Richtungsunabhängige Gruppen, wieder zusammen 100 %.
            let thirds = zones.map { $0.map { ZoneStats.rounded([$0.thirds[0] + $0.thirds[2], $0.thirds[1]]) } }
            rows.append(row(String(localized: "beide Tor-Drittel"), thirds.map { $0?[0] }))
            rows.append(row(String(localized: "mittleres Drittel"), thirds.map { $0?[1] }))
            if lanes {
                let groups = zones.map { $0.map { z in
                    ZoneStats.rounded([z.lanes[0] + z.lanes[4], z.lanes[1] + z.lanes[3], z.lanes[2]], step: ZoneStats.laneStep)
                } }
                rows.append(row(String(localized: "Flügel (beide)"), groups.map { $0?[0] }, dividerBefore: true))
                rows.append(row(String(localized: "Halbräume (beide)"), groups.map { $0?[1] }))
                rows.append(row(String(localized: "Mitte"), groups.map { $0?[2] }))
            }
        }
        return ZoneTable(columns: sessions.map { $0.start.formatted(.dateTime.day().month(.twoDigits)) }, rows: rows)
    }

    private func row(_ title: String, _ percents: [Int?], dividerBefore: Bool = false) -> ZoneTable.Row {
        ZoneTable.Row(title: title, values: percents.map { $0.map { "≈ \($0) %" } ?? "–" }, dividerBefore: dividerBefore)
    }

    /// Unterschiedliche Ausrichtung offen sagen – dann bedeutet oben/unten nicht dasselbe.
    private var orientationNote: String {
        let oriented = sessions.compactMap { sides[$0.id]?.oriented }
        guard oriented.count == sessions.count else { return String(localized: "Spiel: beide Halbzeiten; Training: ganze Einheit.") }
        if oriented.allSatisfy({ $0 }) { return String(localized: "Beide mit Angriff nach oben (Seitenwechsel gedreht). ◎ Aufenthaltszentrum.") }
        if oriented.allSatisfy({ !$0 }) { return String(localized: "Beide wie kalibriert: Tor B oben, links/rechts mit Blick auf Tor B. ◎ Aufenthaltszentrum.") }
        return String(localized: "Achtung: Eine Einheit ist nach Angriffsrichtung ausgerichtet, die andere wie kalibriert – oben/unten und links/rechts bedeuten nicht dasselbe. Die Tabelle zeigt deshalb nur richtungsunabhängige Zonen.")
    }
}
