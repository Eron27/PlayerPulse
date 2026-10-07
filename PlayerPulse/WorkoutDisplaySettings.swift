import Observation
import SwiftUI

/// Watch-Workout-Anzeige (`workoutDisplay.json` über JSONFile, E36): fehlt → Standard, unlesbar → nie überschreiben,
/// kaputt → beiseitelegen. Nur das iPhone schreibt; die Watch bekommt sie über `WatchSync` und sichert sie lokal.
@Observable
final class WorkoutDisplayStore {
    static let shared = WorkoutDisplayStore()

    private(set) var display = WorkoutDisplay.standard
    @ObservationIgnored private let file: JSONFile
    @ObservationIgnored private var canPersist = true
    @ObservationIgnored private var unsaved = false

    init(fileURL: URL = .applicationSupportDirectory.appending(path: "workoutDisplay.json")) {
        file = JSONFile(url: fileURL)
        load()
    }

    func save(_ display: WorkoutDisplay) {
        if !canPersist { load() }
        self.display = display.sanitized()
        persist()
        WatchSync.display = self.display
    }

    /// Beim Aktivieren: gesperrte Datei nachladen, ungesicherte Änderung schreiben.
    func flush() {
        guard unsaved || !canPersist else { return }
        load()
        if unsaved { persist() }
    }

    private func persist() {
        unsaved = !(canPersist && file.write(display))
    }

    /// Eine ungesicherte Änderung (Datei war gesperrt) gewinnt gegen die Datei – sie ist der letzte Wille des Nutzers.
    private func load() {
        switch file.read(WorkoutDisplay.self) {
        case .unreadable:
            canPersist = false
        case .loaded(let stored):
            canPersist = true
            if !unsaved { display = stored }
        case .missing, .corrupt:
            canPersist = true
        }
    }
}

/// Seiten und Werte der Watch-Anzeige wählen und ordnen (E36, Phase 9.9): Vorschau als kleine Watch-Seiten, Werte direkt
/// zwischen Seiten verschieben, Seiten ordnen. Änderungen gelten sofort – auch im laufenden Training, sobald die Watch erreichbar ist.
struct WorkoutDisplayView: View {
    @State private var display = WorkoutDisplayStore.shared.display

    var body: some View {
        List {
            Section {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 12) {
                        ForEach(display.pages.indices, id: \.self) { WatchPagePreview(fields: display.pages[$0], index: $0) }
                    }
                    .padding(.vertical, 4)
                }
                .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
            } header: {
                Text("Vorschau")
            } footer: {
                Text("Links von Seite 1 liegt immer die Steuerung, im Spiel davor die Spielseite (Phase, Spieluhr, Anpfiff/Halbzeit).")
            }
            ForEach(display.pages.indices, id: \.self) { page in
                Section {
                    ForEach(display.pages[page], id: \.self) { field in
                        HStack {
                            FieldLabel(field: field)
                            Spacer()
                            Menu {
                                ForEach(display.pages.indices.filter { $0 != page }, id: \.self) { target in
                                    Button(display.isFull(target) ? String(localized: "Seite \(target + 1) (voll)") : String(localized: "Auf Seite \(target + 1) verschieben"),
                                           systemImage: "arrow.right.doc.on.clipboard") {
                                        update { $0 = $0.moving(field, toPage: target) }
                                    }
                                    .disabled(display.isFull(target))
                                }
                                Button("Entfernen", systemImage: "minus.circle", role: .destructive) {
                                    update { $0.pages[page].removeAll { $0 == field } }
                                }
                            } label: {
                                Image(systemName: "ellipsis.circle").frame(minWidth: 44, minHeight: 44)
                            }
                            .accessibilityLabel("\(field.title): verschieben oder entfernen")
                        }
                    }
                    .onMove { source, destination in update { $0.pages[page].move(fromOffsets: source, toOffset: destination) } }
                    .onDelete { offsets in update { display in display.pages[page].remove(atOffsets: offsets) } }
                    if !display.isFull(page), !display.unused.isEmpty {
                        Menu {
                            ForEach(display.unused, id: \.self) { field in
                                Button(field.isSprint ? String(localized: "\(field.title) – vorläufig") : field.title, systemImage: field.symbol) {
                                    update { $0.pages[page].append(field) }
                                }
                            }
                        } label: {
                            Label("Wert hinzufügen", systemImage: "plus.circle")
                        }
                    }
                } header: {
                    HStack {
                        Text(page == 0 ? String(localized: "Seite 1 · Startseite") : "Seite \(page + 1)")
                        Spacer()
                        Menu {
                            if page > 0 {
                                Button("Als Startseite", systemImage: "star") { update { $0 = $0.movingPage(from: page, to: 0) } }
                                Button("Nach vorne", systemImage: "arrow.left") { update { $0 = $0.movingPage(from: page, to: page - 1) } }
                            }
                            if page < display.pages.count - 1 {
                                Button("Nach hinten", systemImage: "arrow.right") { update { $0 = $0.movingPage(from: page, to: page + 1) } }
                            }
                            if display.pages.count > 1 {
                                Button("Seite löschen", systemImage: "trash", role: .destructive) { update { $0 = $0.removingPage(page) } }
                            }
                        } label: {
                            Image(systemName: "ellipsis.circle").frame(minWidth: 44, minHeight: 44)
                        }
                        .accessibilityLabel("Seite \(page + 1) ordnen oder löschen")
                    }
                } footer: {
                    Text(String(localized: "\(display.pages[page].count) von \(WorkoutDisplay.maxFieldsPerPage) Werten") + (display.isFull(page) ? String(localized: " – Seite voll") : ""))
                }
            }
            Section {
                if display.pages.count < WorkoutDisplay.maxPages, !display.unused.isEmpty {
                    Button("Seite hinzufügen", systemImage: "plus.rectangle.on.rectangle") { update { $0 = $0.addingPage() } }
                }
                Button("Standard wiederherstellen", systemImage: "arrow.counterclockwise") { update { $0 = .standard } }
                    .disabled(display == .standard)
            } footer: {
                Text("Höchstens \(WorkoutDisplay.maxPages) Seiten mit je \(WorkoutDisplay.maxFieldsPerPage) Werten – auf der Watch ohne Scrollen lesbar. „Vorläufig“: Sprintwerte live sind eine erste Schätzung; die endgültige Auswertung rechnet das iPhone nach dem Training aus der GPS-Route.")
            }
        }
        .navigationTitle("Workout-Anzeige")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { EditButton() }
    }

    /// Ändern → bereinigt speichern (leere Seiten fallen weg) → gespeicherten Stand zeigen.
    private func update(_ change: (inout WorkoutDisplay) -> Void) {
        var changed = display
        change(&changed)
        WorkoutDisplayStore.shared.save(changed)
        display = WorkoutDisplayStore.shared.display
    }
}

/// Wert mit Symbol; Live-Sprintwerte als „vorläufig“ gekennzeichnet.
private struct FieldLabel: View {
    let field: WorkoutField

    var body: some View {
        HStack(spacing: 8) {
            Label(field.title, systemImage: field.symbol)
            if field.isSprint { StatusChip(status: .moderate, title: String(localized: "vorläufig"), symbol: "hourglass") }
        }
    }
}

/// Grobe Watch-Seite (keine pixelgenaue Vorschau): schwarz, abgerundet, Werte untereinander, erster groß.
private struct WatchPagePreview: View {
    let fields: [WorkoutField]
    let index: Int

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(index == 0 ? String(localized: "1 · START") : "\(index + 1)")
                .font(.caption2.weight(.bold))
                .foregroundStyle(index == 0 ? .green : .gray)
            ForEach(Array(fields.enumerated()), id: \.element) { position, field in
                HStack(spacing: 4) {
                    Image(systemName: field.symbol).font(position == 0 ? .caption : .caption2)
                    Text(field.title).font(position == 0 ? .caption.weight(.semibold) : .caption2).lineLimit(1)
                    if field.isSprint { Text("*").font(.caption2).foregroundStyle(StatusLevel.moderate.color) }
                }
                .foregroundStyle(.white)
            }
            Spacer(minLength: 0)
        }
        .padding(10)
        .frame(width: 130, height: 150, alignment: .topLeading)
        .background(.black, in: .rect(cornerRadius: 28))
        .overlay(RoundedRectangle(cornerRadius: 28).stroke(.gray.opacity(0.5), lineWidth: 2))
        .environment(\.colorScheme, .dark)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Seite \(index + 1)\(index == 0 ? String(localized: ", Startseite") : ""): \(fields.map(\.title).joined(separator: ", "))")
    }
}
