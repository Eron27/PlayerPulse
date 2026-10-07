import MapKit
import SwiftUI

extension GeoPoint {
    var coordinate: CLLocationCoordinate2D { CLLocationCoordinate2D(latitude: latitude, longitude: longitude) }

    init(_ coordinate: CLLocationCoordinate2D) {
        self.init(latitude: coordinate.latitude, longitude: coordinate.longitude)
    }
}

/// Gespeicherte GPS-Route auf dem Satellitenbild – auch ohne Platz und unabhängig davon, ob Apple Fitness eine Karte zeigt.
struct RouteMap: View {
    let segments: [[GeoPoint]]
    let pitch: Pitch?
    /// E61 – Ebenen über der Karte: Spielfeldlinien → Heatmap → Sprints. Alle über die bestehende Kalibrierung
    /// (`PitchGeometry`), nie frei platziert; Sprints aus den rohen GPS-Punkten ihres Zeitfensters.
    var heat: (heatmap: Heatmap, runs: [HeatRun])? = nil
    var sprints: [SprintTrack] = []
    var selected: Int? = nil
    var fastest: Int? = nil
    /// E63 – Position beim Abspielen: der aufgezeichnete GPS-Punkt (nil = Lücke, dann kein Marker).
    var current: GeoPoint? = nil
    /// E63 – Laufspur der Wiedergabe: einmal erzeugte Kartenobjekte, gedämpft gezeichnet (der Marker steht im Vordergrund).
    var trail: [MKPolyline] = []
    /// E63 – fester Ausschnitt ohne gewählten Sprint (statt automatisch – die Kamera soll dem Marker nicht folgen).
    var frame: MKMapRect? = nil

    @State private var camera = MapCameraPosition.automatic

    var body: some View {
        // Ohne Drehen (Phase 12.11): Richtungspfeile und Spielfeld bleiben lesbar ausgerichtet.
        Map(position: $camera, interactionModes: [.pan, .zoom]) {
            if let pitch {
                PitchOverlay(pitch: pitch)
                ForEach(Array(PitchGeometry.markings(pitch).dropFirst().enumerated()), id: \.offset) { _, line in
                    MapPolyline(coordinates: line.map { PitchGeometry.geo($0, pitch: pitch).coordinate })
                        .stroke(.white.opacity(0.85), lineWidth: 1)
                }
                if let heat {
                    ForEach(heat.runs.indices, id: \.self) { index in
                        let run = heat.runs[index]
                        MapPolygon(coordinates: run.positions(in: heat.heatmap).map { PitchGeometry.geo($0, pitch: pitch).coordinate })
                            .foregroundStyle(HeatmapCanvas.color(run.level).opacity(0.7))
                    }
                }
            }
            ForEach(segments.indices, id: \.self) { index in
                MapPolyline(coordinates: segments[index].map(\.coordinate))
                    .stroke(.yellow, lineWidth: 2.5)
            }
            ForEach(trail.indices, id: \.self) { index in
                MapPolyline(trail[index])
                    .stroke(.white.opacity(0.45), lineWidth: 1.5)
            }
            ForEach(sprints.filter(\.isDrawable).sorted { ($0.number == selected ? 1 : 0) < ($1.number == selected ? 1 : 0) },
                    id: \.number) { track in
                let active = selected == nil || selected == track.number
                let width = selected == track.number ? 6 : 3 + 2.5 * SprintTrack.emphasis(track, among: sprints)
                if track.number == fastest, active {
                    MapPolyline(coordinates: track.points.map(\.position.coordinate))
                        .stroke(.white, style: StrokeStyle(lineWidth: width + 3, lineCap: .round, lineJoin: .round))
                }
                MapPolyline(coordinates: track.points.map(\.position.coordinate))
                    .stroke(HeatmapCanvas.sprintColor.opacity(active ? 1 : 0.3),
                            style: StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round))
                if active, let start = track.points.first, let end = track.points.last {
                    // Ende = Pfeilspitze in Laufrichtung – wie auf dem Spielfeld, nicht mit dem Positionsmarker zu verwechseln.
                    Annotation("", coordinate: end.position.coordinate) {
                        Image(systemName: "arrowtriangle.up.fill")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(.white)
                            .shadow(color: .black.opacity(0.8), radius: 1.5)
                            .rotationEffect(Self.heading(track))
                            .accessibilityLabel(Text("Ende Sprint \(track.number)"))
                    }
                    if selected == track.number || sprints.count == 1, let index = track.peakIndex {
                        Annotation("", coordinate: track.points[index].position.coordinate) {
                            Image(systemName: "diamond.fill")
                                .font(.caption)
                                .foregroundStyle(.white)
                                .padding(3)
                                .background(.black.opacity(0.75), in: .circle)
                                .overlay(Circle().stroke(HeatmapCanvas.sprintColor, lineWidth: 1.5))
                                .dynamicTypeSize(...DynamicTypeSize.xLarge)
                                .accessibilityLabel("Schnellster Punkt, \(Format.kmh(track.effort.peakSpeed)) km/h")
                        }
                    }
                    Annotation("", coordinate: start.position.coordinate) {
                        Text(track.number == fastest ? "⚡︎\(track.number)" : "\(track.number)")
                            .font(.caption2.bold())
                            .foregroundStyle(.white)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 2)
                            .background(.black.opacity(0.8), in: .capsule)
                            .overlay(Capsule().stroke(track.number == fastest ? .white : HeatmapCanvas.sprintColor, lineWidth: 1.5))
                            .fixedSize()
                            .dynamicTypeSize(...DynamicTypeSize.xLarge)
                            .accessibilityLabel("Start " + track.summary)
                    }
                }
            }
            if let current {
                Annotation(String(localized: "Position"), coordinate: current.coordinate) {
                    ReplayMarker()
                }
                .annotationTitles(.hidden)
            }
        }
        .mapStyle(.imagery)
        .mapControls {
            MapCompass()
            MapScaleView()
        }
        // E63: Auswahl → auf diesen Sprint zoomen; „Alle“ → wieder alles.
        .task(id: selected) {
            let track = sprints.first { $0.number == selected }
            withAnimation(.smooth) {
                camera = track?.isDrawable == true ? Self.camera(for: track) : frame.map { .rect($0) } ?? .automatic
            }
        }
    }

    /// Laufrichtung am Ende (letzte zwei Punkte, Norden = oben) – die Karte ist nicht drehbar, Norden bleibt oben.
    static func heading(_ track: SprintTrack) -> Angle {
        guard track.points.count >= 2 else { return .zero }
        let a = MKMapPoint(track.points[track.points.count - 2].position.coordinate)
        let b = MKMapPoint(track.points[track.points.count - 1].position.coordinate)
        return .radians(atan2(b.x - a.x, a.y - b.y))
    }

    /// Ausschnitt um die Sprint-Strecke (mit Rand, mindestens ~60 m); ohne Sprint automatisch.
    static func camera(for track: SprintTrack?) -> MapCameraPosition {
        guard let track, track.isDrawable else { return .automatic }
        let points = track.points.map { MKMapPoint($0.position.coordinate) }
        let minX = points.map(\.x).min()!, maxX = points.map(\.x).max()!
        let minY = points.map(\.y).min()!, maxY = points.map(\.y).max()!
        let minimum = 60 * MKMapPointsPerMeterAtLatitude(track.points[0].position.latitude)
        let width = max(maxX - minX, minimum) * 2, height = max(maxY - minY, minimum) * 2
        return .rect(MKMapRect(x: (minX + maxX - width) / 2, y: (minY + maxY - height) / 2, width: width, height: height))
    }
}

/// Aktuelle Position beim Abspielen – weißer Punkt mit dunklem Saum (neutral: weder Marke noch Messgröße), auf Karte und
/// Spielfeld gleich.
struct ReplayMarker: View {
    var body: some View {
        Circle()
            .fill(.white)
            .stroke(.black.opacity(0.85), lineWidth: 4)
            .frame(width: 20, height: 20)
            .shadow(color: .black.opacity(0.4), radius: 3)
            .accessibilityHidden(true)
    }
}

/// Rahmen, Mittellinie und Tor-Beschriftung eines Platzes auf der Karte.
struct PitchOverlay: MapContent {
    let pitch: Pitch

    var body: some MapContent {
        MapPolygon(coordinates: PitchGeometry.corners(pitch).map(\.coordinate))
            .foregroundStyle(.white.opacity(0.1))
            .stroke(.white, lineWidth: 2)
        MapPolyline(coordinates: [PitchGeometry.geo(along: 0, across: -pitch.width / 2, pitch: pitch),
                                  PitchGeometry.geo(along: 0, across: pitch.width / 2, pitch: pitch)].map(\.coordinate))
            .stroke(.white, lineWidth: 1)
        Annotation("", coordinate: PitchGeometry.geo(along: pitch.length / 2, across: 0, pitch: pitch).coordinate) {
            GoalLabel(text: String(localized: "Tor B"))
        }
        Annotation("", coordinate: PitchGeometry.geo(along: -pitch.length / 2, across: 0, pitch: pitch).coordinate) {
            GoalLabel(text: String(localized: "Tor A"))
        }
    }
}

private struct GoalLabel: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.caption2.bold())
            .padding(.horizontal, 5)
            .padding(.vertical, 2)
            .background(.black.opacity(0.6), in: .capsule)
            .foregroundStyle(.white)
            // Kartenbeschriftung: begrenzt und nie abgeschnitten (E63) – sie sitzt auf der Karte, nicht im Textfluss.
            .fixedSize()
            .dynamicTypeSize(...DynamicTypeSize.xLarge)
    }
}

/// Spielfeld für eine Einheit wählen, neu anlegen, bearbeiten oder die Zuordnung lösen (E37). Gespeicherte Plätze stehen
/// nach Entfernung zur Route – keine automatische Zuordnung.
struct PitchPickerView: View {
    let sessionID: UUID
    let segments: [[GeoPoint]]
    let routeCenter: GeoPoint?
    @Environment(\.dismiss) private var dismiss
    @State private var editing: Pitch?
    @State private var deleting: Pitch?

    /// Bis hierhin gilt ein Platz als „in der Nähe“ der Route.
    private static let nearby = 300.0

    var body: some View {
        let store = PitchStore.shared
        NavigationStack {
            List {
                if let routeCenter {
                    Section {
                        Button("Neues Spielfeld anlegen", systemImage: "plus.rectangle") {
                            editing = Pitch(name: "", center: routeCenter, length: 105, width: 68, bearing: 0)
                        }
                    } footer: {
                        Text("Einmal pro Platz: Rahmen auf die Linien legen. Danach nur noch auswählen.")
                    }
                }
                if !store.pitches.isEmpty {
                    Section("Gespeicherte Spielfelder") {
                        ForEach(sorted(store.pitches)) { candidate in
                            Button { assign(candidate.pitch) } label: {
                                row(candidate.pitch, distance: candidate.distance, selected: store.pitch(for: sessionID)?.id == candidate.pitch.id)
                            }
                            .swipeActions {
                                Button("Löschen", role: .destructive) { deleting = candidate.pitch }
                                Button("Bearbeiten") { editing = candidate.pitch }.tint(Palette.brand)
                            }
                        }
                    }
                }
                if store.pitch(for: sessionID) != nil {
                    Section {
                        Button("Zuordnung für diese Einheit lösen", role: .destructive) {
                            store.assign(sessionID, to: nil)
                            dismiss()
                        }
                    }
                }
            }
            .navigationTitle("Spielfeld")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Fertig") { dismiss() } }
            }
            .navigationDestination(item: $editing) { pitch in
                PitchEditorView(pitch: pitch, segments: segments) { saved in
                    store.save(saved)
                    assign(saved)
                }
            }
            .confirmationDialog("„\(deleting?.name ?? "")“ löschen?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                                titleVisibility: .visible, presenting: deleting) { pitch in
                Button("Löschen", role: .destructive) { store.delete(pitch.id) }
            } message: { _ in
                Text("Alle Einheiten auf diesem Platz verlieren ihre Zuordnung. Die GPS-Routen bleiben unverändert.")
            }
        }
    }

    private struct Candidate: Identifiable {
        let pitch: Pitch
        /// m von der Routenmitte zur Platzmitte.
        let distance: Double?
        var id: UUID { pitch.id }
    }

    private func sorted(_ pitches: [Pitch]) -> [Candidate] {
        pitches.map { pitch in
            Candidate(pitch: pitch, distance: routeCenter.map { center in
                let local = PitchGeometry.local(center, pitch: pitch)
                return (local.along * local.along + local.across * local.across).squareRoot()
            })
        }
        .sorted { ($0.distance ?? .infinity) < ($1.distance ?? .infinity) }
    }

    private func row(_ pitch: Pitch, distance: Double?, selected: Bool) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(pitch.name).font(.headline)
                Text([pitch.place, String(localized: "\(Int(pitch.length.rounded())) × \(Int(pitch.width.rounded())) m"),
                      distance.map { $0 <= Self.nearby ? String(localized: "in der Nähe") : String(localized: "\(($0 / 1000).formatted(.number.precision(.fractionLength(1)))) km entfernt") }]
                    .compactMap { $0 }.joined(separator: " · "))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if selected { Image(systemName: "checkmark").foregroundStyle(Palette.brand) }
        }
        .contentShape(.rect)
    }

    /// Angriffsrichtung der Einheit: beim selben Platz die bisherige behalten, sonst offen – die Seitenwahl ist jedes Spiel
    /// neu, der Vorschlag des Platzes wird nie still übernommen (bestätigen in der Detailansicht).
    private func assign(_ pitch: Pitch) {
        let store = PitchStore.shared
        let current = store.assignments[sessionID]
        store.assign(sessionID, to: pitch.id, attack: current?.pitchID == pitch.id ? current?.attack : nil)
        dismiss()
    }
}

/// Platz kalibrieren: Der weiße Rahmen steht fest in der Bildschirmmitte (Tor B oben), die Karte wird darunter verschoben,
/// gezoomt und gedreht, bis er auf den Linien liegt. Mittelpunkt und Ausrichtung ergeben sich aus der Karte, die Maße
/// aus den Feldern darunter.
struct PitchEditorView: View {
    let segments: [[GeoPoint]]
    let onSave: (Pitch) -> Void
    @State private var draft: Pitch
    @State private var position: MapCameraPosition
    @State private var distance: Double

    private static let presets: [(title: String, length: Double, width: Double)] = [
        (String(localized: "Großfeld 105 × 68 m"), 105, 68), (String(localized: "Großfeld 100 × 64 m"), 100, 64), (String(localized: "Halbes Feld quer 68 × 52 m"), 68, 52),
        (String(localized: "Kleinfeld 50 × 30 m"), 50, 30), (String(localized: "Trainingsfeld 40 × 25 m"), 40, 25),
    ]

    init(pitch: Pitch, segments: [[GeoPoint]], onSave: @escaping (Pitch) -> Void) {
        self.segments = segments
        self.onSave = onSave
        let distance = max(pitch.length, pitch.width) * 3.2
        _draft = State(initialValue: pitch)
        _distance = State(initialValue: distance)
        _position = State(initialValue: .camera(MapCamera(centerCoordinate: pitch.center.coordinate, distance: distance,
                                                           heading: pitch.bearing, pitch: 0)))
    }

    var body: some View {
        VStack(spacing: 0) {
            Map(position: $position, interactionModes: [.pan, .zoom, .rotate]) {
                ForEach(segments.indices, id: \.self) { index in
                    MapPolyline(coordinates: segments[index].map(\.coordinate)).stroke(.yellow.opacity(0.8), lineWidth: 2)
                }
                PitchOverlay(pitch: draft)
            }
            .mapStyle(.imagery)
            .mapControls { MapScaleView() }
            // Der Rahmen folgt der Kamera: Mitte = Platzmitte, Blickrichtung nach oben = Richtung Tor B.
            .onMapCameraChange(frequency: .continuous) { context in
                draft.center = GeoPoint(context.camera.centerCoordinate)
                draft.bearing = context.camera.heading
                distance = context.camera.distance
            }
            .frame(maxHeight: .infinity)
            Form {
                Section {
                    TextField("Name (z. B. Sportpark Nord, Platz 2)", text: $draft.name)
                    TextField("Verein/Ort (optional)", text: Binding(get: { draft.place ?? "" }, set: { draft.place = $0 }))
                } footer: {
                    Text("Karte verschieben und drehen, bis der Rahmen auf den Linien liegt. Die Größe stellst du über Länge und Breite ein – Zoomen ändert nur die Ansicht. Tor B ist oben: merk dir, welches Tor das ist.")
                }
                Section {
                    Stepper("Länge \(Int(draft.length)) m", value: $draft.length, in: Pitch.lengthRange, step: 1)
                    Stepper("Breite \(Int(draft.width)) m", value: $draft.width, in: Pitch.widthRange, step: 1)
                    Menu("Standardmaße") {
                        ForEach(Self.presets, id: \.title) { preset in
                            Button(preset.title) {
                                draft.length = preset.length
                                draft.width = preset.width
                            }
                        }
                    }
                    // Einhändig drehen: Tippen = 1°, Gedrückthalten wiederholt.
                    Stepper("Ausrichtung \(Int(draft.bearing.rounded()))°", onIncrement: { rotate(by: 1) }, onDecrement: { rotate(by: -1) })
                    Picker("Angriff 1. Halbzeit", selection: $draft.attack) {
                        Text(String(localized: "offen")).tag(AttackDirection?.none)
                        Text("nach oben (Tor B)").tag(AttackDirection?.some(.towardB))
                        Text("nach unten (Tor A)").tag(AttackDirection?.some(.towardA))
                    }
                } footer: {
                    Text("Die Angriffsrichtung ist nur ein Vorschlag: Sie gilt erst, wenn du sie pro Spiel bestätigst – die Seitenwahl ist jedes Mal neu.")
                }
            }
            .frame(maxHeight: 340)
        }
        .navigationTitle(draft.name.isEmpty ? String(localized: "Neues Spielfeld") : draft.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Sichern") { onSave(draft) }
            }
        }
    }

    /// Feinjustierung ohne Zwei-Finger-Geste: Karte um 1° drehen (der Rahmen dreht dann mit).
    private func rotate(by degrees: Double) {
        position = .camera(MapCamera(centerCoordinate: draft.center.coordinate, distance: distance,
                                     heading: draft.bearing + degrees, pitch: 0))
    }
}
