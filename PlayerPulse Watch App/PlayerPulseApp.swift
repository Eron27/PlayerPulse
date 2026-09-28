//
//  PlayerPulseApp.swift
//  PlayerPulse Watch App
//
//  Created by Eron Alija on 28.09.26.
//

import SwiftUI
import WatchConnectivity
import WatchKit

@main
struct PlayerPulse_Watch_AppApp: App {
    @WKApplicationDelegateAdaptor private var appDelegate: AppDelegate

    var body: some Scene {
        WindowGroup {
            ContentView()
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

    nonisolated func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {}

    /// Sonst gingen gescheiterte RPE-Übertragungen still verloren.
    // ponytail: nur geloggt; erneut senden erst, wenn das auf dem Gerät tatsächlich vorkommt.
    nonisolated func session(_ session: WCSession, didFinish userInfoTransfer: WCSessionUserInfoTransfer, error: Error?) {
        if let error { print("RPE-Übertragung fehlgeschlagen: \(error)") }
    }
}
