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
            if scenePhase == .active { FeedbackOutbox.shared.resendPending() }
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
        Task { @MainActor in FeedbackOutbox.shared.resendPending() }
    }

    nonisolated func session(_ session: WCSession, didFinish userInfoTransfer: WCSessionUserInfoTransfer, error: Error?) {
        // Als Sendable-Wert über die Actor-Grenze, dann wieder als userInfo bestätigen.
        guard let sent = TrainingFeedback(userInfo: userInfoTransfer.userInfo) else { return }
        Task { @MainActor in FeedbackOutbox.shared.confirm(sent.userInfo, error: error) }
    }
}
