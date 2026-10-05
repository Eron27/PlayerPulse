//
//  PlayerPulseApp.swift
//  PlayerPulse Watch App
//
//  Created by Eron Alija on 28.09.26.
//

import OSLog
import SwiftUI
import WatchConnectivity
import WatchKit

@main
struct PlayerPulse_Watch_AppApp: App {
    @WKApplicationDelegateAdaptor private var appDelegate: AppDelegate
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            ContentView()
        }
        // Gescheiterte Übertragungen beim nächsten Öffnen erneut versuchen – ohne Endlosschleife bei Dauerfehlern.
        .onChange(of: scenePhase) {
            if scenePhase == .active {
                Outboxes.resendPending()
                MotionOutbox.resendPending()
            }
        }
    }
}

final class AppDelegate: NSObject, WKApplicationDelegate, WCSessionDelegate {
    /// Früh aktivieren: WatchConnectivity sendet erst mit gesetztem Delegate (weak – der AppDelegate hält ihn am Leben).
    func applicationDidFinishLaunching() {
        WCSession.default.delegate = self
        WCSession.default.activate()
    }

    func handleActiveWorkoutRecovery() {
        Task { await WorkoutManager.shared.recover() }
    }

    nonisolated func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {
        if let error {
            Log.sync.error("WatchConnectivity-Aktivierung fehlgeschlagen: \(error.localizedDescription, privacy: .public)")
        }
        guard activationState == .activated else { return }
        let context = session.receivedApplicationContext
        Task { @MainActor in
            Outboxes.resendPending()
            MotionOutbox.resendPending()
            WorkoutManager.shared.apply(context)
        }
    }

    /// Neuer Stand vom iPhone (HFmax, Bestgeschwindigkeit, Anzeige) – auch mitten im Training.
    nonisolated func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) {
        Task { @MainActor in WorkoutManager.shared.apply(applicationContext) }
    }

    /// Sensor-Prototyp: übertragene Messdatei aus dem Temp-Ordner entfernen (bei Fehler bleibt sie, System versucht erneut).
    nonisolated func session(_ session: WCSession, didFinish fileTransfer: WCSessionFileTransfer, error: Error?) {
        guard fileTransfer.file.metadata?[MotionRecording.transferKey] as? Bool == true else { return }
        // Über den Dateinamen – der Pfad im Transfer kann vom eigenen abweichen (Kopie des Systems).
        let name = fileTransfer.file.fileURL.lastPathComponent, success = error == nil
        Task { @MainActor in MotionOutbox.finished(name, success: success) }
    }

    nonisolated func session(_ session: WCSession, didFinish userInfoTransfer: WCSessionUserInfoTransfer, error: Error?) {
        // Als Sendable-Wert über die Actor-Grenze, dann wieder als userInfo an den passenden Ausgang.
        if let feedback = TrainingFeedback(userInfo: userInfoTransfer.userInfo) {
            Task { @MainActor in Outboxes.confirm(feedback.userInfo, error: error) }
        } else if let timeline = MatchTimeline(userInfo: userInfoTransfer.userInfo) {
            Task { @MainActor in Outboxes.confirm(timeline.userInfo, error: error) }
        }
    }
}
