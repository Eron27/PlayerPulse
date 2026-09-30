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

/// Seiten und Werte der Watch-Anzeige wählen und ordnen. Änderungen gelten sofort – auch im laufenden Training, sobald
/// die Watch erreichbar ist.
struct WorkoutDisplayView: View {
    @State private var display = WorkoutDisplayStore.shared.display

    var body: some View {
        List {
            ForEach(display.pages.indices, id: \.self) { page in
                Section {
                    ForEach(display.pages[page], id: \.self) { field in
                        Label(field.title, systemImage: field.symbol)
                    }
                    .onMove { source, destination in update { $0.pages[page].move(fromOffsets: source, toOffset: destination) } }
                    .onDelete { offsets in update { display in display.pages[page].remove(atOffsets: offsets) } }
                    if display.pages[page].count < WorkoutDisplay.maxFieldsPerPage, !display.unused.isEmpty {
                        Menu {
                            ForEach(display.unused, id: \.self) { field in
                                Button(field.title, systemImage: field.symbol) { update { $0.pages[page].append(field) } }
                            }
                        } label: {
                            Label("Wert hinzufügen", systemImage: "plus.circle")
                        }
                    }
                } header: {
                    Text("Seite \(page + 1)")
                } footer: {
                    if page == 0 {
                        Text("Startseite im Training. Im Spiel liegt davor die Spielseite (Phase, Spieluhr, Anpfiff/Halbzeit), links immer die Steuerung.")
                    }
                }
            }
            Section {
                if display.pages.count < WorkoutDisplay.maxPages, let field = display.unused.first {
                    Button("Seite hinzufügen", systemImage: "plus.rectangle.on.rectangle") { update { $0.pages.append([field]) } }
                }
                Button("Standard wiederherstellen", systemImage: "arrow.counterclockwise") { update { $0 = .standard } }
                    .disabled(display == .standard)
            } footer: {
                Text("Höchstens \(WorkoutDisplay.maxFieldsPerPage) Werte pro Seite – auf der Watch ohne Scrollen lesbar. Sprintwerte live sind vorläufig; die endgültige Auswertung rechnet das iPhone nach dem Training aus der GPS-Route.")
            }
        }
        .navigationTitle("Workout-Anzeige")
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
