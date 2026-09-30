import Foundation
import Testing
@testable import PlayerPulse_Watch_App

// Phase 7.11 (E35/E36): Der letzte Stand vom iPhone (HFmax, Bestgeschwindigkeit, Anzeige) wird auf der Watch lokal
// gesichert (`PhoneContext`, UserDefaults) – WatchConnectivity liefert ihn erst nach der Aktivierung, das iPhone ist beim
// Training oft weg. `apply`: leer → ignorieren, sonst sichern; die Anzeige gilt sofort, aber nur wenn sie mitkommt.

/// Seriell: alle Tests teilen den UserDefaults-Schlüssel "phoneContext"; der Stand davor wird danach wiederhergestellt.
@MainActor
@Suite(.serialized)
struct PhoneContextTests {
    private let reference = Reference(value: 196.0, source: .profile, date: Date(timeIntervalSince1970: 1_790_000_000))
    private let display = WorkoutDisplay(pages: [[.sprintCount, .lastSprint], [.heartRate]])

    private func withCleanDefaults(_ body: () throws -> Void) rethrows {
        let before = UserDefaults.standard.object(forKey: "phoneContext")
        UserDefaults.standard.removeObject(forKey: "phoneContext")
        defer { UserDefaults.standard.set(before, forKey: "phoneContext") } // nil entfernt den Schlüssel
        try body()
    }

    private var fullContext: [String: Any] {
        MaxHeartRate.context(reference).merging(LiveSprints.context(best: 8.6)) { $1 }.merging(display.context) { $1 }
    }

    /// Nichts gesichert → leer; ohne gesicherte Anzeige zeigt eine neue Watch-Sitzung den Standard.
    @Test func nothingStoredMeansStandard() {
        withCleanDefaults {
            #expect(PhoneContext.stored.isEmpty)
            #expect(WorkoutManager().display == .standard)
        }
    }

    /// Gesichert und zurückgelesen (durch UserDefaults als Property List): alle drei Teile lesbar.
    @Test func storedContextKeepsAllParts() {
        withCleanDefaults {
            PhoneContext.store(fullContext)
            let stored = PhoneContext.stored
            #expect(MaxHeartRate.reference(context: stored) == reference)
            #expect(LiveSprints.best(context: stored) == 8.6)
            #expect(WorkoutDisplay(context: stored) == display)
            #expect(WorkoutManager().display == display) // Neustart der Watch-App
        }
    }

    /// Neuer Stand: gesichert und die Anzeige gilt sofort.
    @Test func applyStoresAndShowsDisplay() {
        withCleanDefaults {
            let manager = WorkoutManager()
            manager.apply(fullContext)
            #expect(manager.display == display)
            #expect(LiveSprints.best(context: PhoneContext.stored) == 8.6)
            #expect(MaxHeartRate.reference(context: PhoneContext.stored) == reference)
        }
    }

    /// Leerer Context (z. B. vor der ersten Übertragung) löscht nie den gesicherten Stand.
    @Test func emptyContextIsIgnored() {
        withCleanDefaults {
            let manager = WorkoutManager()
            manager.apply(fullContext)
            manager.apply([:])
            #expect(manager.display == display)
            #expect(WorkoutDisplay(context: PhoneContext.stored) == display)
            #expect(LiveSprints.best(context: PhoneContext.stored) == 8.6)
        }
    }

    /// Context ohne Anzeige (ältere iPhone-Version, nur HFmax): wird gesichert, die aktuelle Anzeige bleibt.
    @Test func contextWithoutDisplayKeepsCurrentDisplay() {
        withCleanDefaults {
            let manager = WorkoutManager()
            manager.apply(fullContext)
            manager.apply(MaxHeartRate.context(reference))
            #expect(manager.display == display)
            #expect(MaxHeartRate.reference(context: PhoneContext.stored) == reference)
            #expect(LiveSprints.best(context: PhoneContext.stored) == nil) // der ganze Stand wird ersetzt
        }
    }

    /// Unbrauchbare Anzeige im gesicherten Stand → Standard, nie leer; unbekannte Felder fallen weg.
    @Test func damagedStoredDisplayFallsBack() {
        withCleanDefaults {
            PhoneContext.store(["workoutDisplay": "kaputt"])
            #expect(WorkoutManager().display == .standard)
            PhoneContext.store(["workoutDisplay": [["zukunft"]]])
            #expect(WorkoutManager().display == .standard)
            PhoneContext.store(["workoutDisplay": [["zukunft", "load"]]])
            #expect(WorkoutManager().display.pages == [[.load]])
        }
    }
}

@MainActor
struct AverageSpeedTests {
    /// m/s aus Distanz und Dauer (beide ohne Pausen); ohne Distanz oder Dauer nil – nie 0 km/h.
    @Test func averageSpeed() {
        #expect(WorkoutManager.averageSpeed(distance: 1000, duration: 250) == 4)
        #expect(WorkoutManager.averageSpeed(distance: 0, duration: 250) == nil)
        #expect(WorkoutManager.averageSpeed(distance: 1000, duration: 0) == nil)
        #expect(WorkoutManager.averageSpeed(distance: -5, duration: 250) == nil)
        #expect(WorkoutManager.averageSpeed(distance: 1000, duration: -1) == nil)
    }
}
