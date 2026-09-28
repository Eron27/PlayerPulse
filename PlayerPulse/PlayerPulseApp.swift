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

    /// RPE-Bewertung oder Match-Timeline von der Watch – zugestellt, sobald die App läuft, auch wenn sie beim Senden
    /// geschlossen war. Synchron gespeichert: Nach der Rückkehr gilt sie als zugestellt, dann liegt sie schon auf der Platte.
    nonisolated func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any]) {
        let save: () -> (String, Bool)
        if let feedback = TrainingFeedback(userInfo: userInfo) {
            save = { MainActor.assumeIsolated { ("Bewertung \(feedback.workoutID.uuidString)", FeedbackStore.shared.save(feedback)) } }
        } else if let timeline = MatchTimeline(userInfo: userInfo) {
            save = { MainActor.assumeIsolated { ("Timeline \(timeline.activitySessionID.uuidString)", MatchTimelineStore.shared.save(timeline)) } }
        } else {
            Log.sync.error("Unlesbarer Eintrag von der Watch verworfen")
            return
        }
        let (what, changed) = Thread.isMainThread ? save() : DispatchQueue.main.sync(execute: save)
        Log.sync.info("Empfangen: \(what, privacy: .public)\(changed ? "" : " (unverändert)", privacy: .public)")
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
