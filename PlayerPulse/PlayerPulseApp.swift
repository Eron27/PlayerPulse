//
//  PlayerPulseApp.swift
//  PlayerPulse
//
//  Created by Eron Alija on 28.09.26.
//

import HealthKit
import OSLog
import SwiftUI
import UIKit
import WatchConnectivity

@main
struct PlayerPulseApp: App {
    @UIApplicationDelegateAdaptor private var appDelegate: AppDelegate

    var body: some Scene {
        WindowGroup {
            ContentView()
        }
    }
}

final class AppDelegate: NSObject, UIApplicationDelegate, WCSessionDelegate {
    private let healthStore = HKHealthStore()

    func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        // Früh aktivieren: Erst dann liefert das System wartende Bewertungen von der Watch aus.
        if WCSession.isSupported() {
            WCSession.default.delegate = self
            WCSession.default.activate()
        }
        return true
    }

    /// Leitet watchOS eine Health-Anfrage der Watch-App ans iPhone weiter, muss die iPhone-App sie abschließen –
    /// sonst bleibt sie offen und die Watch fragt bei jedem Trainingsstart erneut.
    func applicationShouldRequestHealthAuthorization(_ application: UIApplication) {
        healthStore.handleAuthorizationForExtension { _, _ in }
    }

    /// RPE-Bewertung von der Watch – zugestellt, sobald die App läuft, auch wenn sie beim Senden geschlossen war.
    /// Synchron gespeichert: Nach der Rückkehr gilt sie als zugestellt, dann liegt sie schon auf der Platte.
    nonisolated func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any]) {
        guard let feedback = TrainingFeedback(userInfo: userInfo) else {
            Log.sync.error("Unlesbare Bewertung von der Watch verworfen")
            return
        }
        let save = { MainActor.assumeIsolated { FeedbackStore.shared.save(feedback) } }
        let changed = Thread.isMainThread ? save() : DispatchQueue.main.sync(execute: save)
        Log.sync.info("Bewertung empfangen: \(feedback.workoutID.uuidString, privacy: .public)\(changed ? "" : " (unverändert)", privacy: .public)")
    }

    nonisolated func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {
        if let error {
            Log.sync.error("WatchConnectivity-Aktivierung fehlgeschlagen: \(error.localizedDescription, privacy: .public)")
        }
    }
    nonisolated func sessionDidBecomeInactive(_ session: WCSession) {}
    /// Wechsel auf eine andere Uhr: neu aktivieren, damit deren Übertragungen ankommen.
    nonisolated func sessionDidDeactivate(_ session: WCSession) {
        session.activate()
    }
}
