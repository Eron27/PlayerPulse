//
//  PlayerPulseApp.swift
//  PlayerPulse
//
//  Created by Eron Alija on 28.09.26.
//

import HealthKit
import SwiftUI
import UIKit

@main
struct PlayerPulseApp: App {
    @UIApplicationDelegateAdaptor private var appDelegate: AppDelegate

    var body: some Scene {
        WindowGroup {
            ContentView()
        }
    }
}

final class AppDelegate: NSObject, UIApplicationDelegate {
    private let healthStore = HKHealthStore()

    /// Leitet watchOS eine Health-Anfrage der Watch-App ans iPhone weiter, muss die iPhone-App sie abschließen –
    /// sonst bleibt sie offen und die Watch fragt bei jedem Trainingsstart erneut.
    func applicationShouldRequestHealthAuthorization(_ application: UIApplication) {
        healthStore.handleAuthorizationForExtension { _, _ in }
    }
}
