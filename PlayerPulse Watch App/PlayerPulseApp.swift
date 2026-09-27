//
//  PlayerPulseApp.swift
//  PlayerPulse Watch App
//
//  Created by Eron Alija on 28.09.26.
//

import SwiftUI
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

final class AppDelegate: NSObject, WKApplicationDelegate {
    func handleActiveWorkoutRecovery() {
        Task { await WorkoutManager.shared.recover() }
    }
}
