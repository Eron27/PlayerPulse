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
        Log.sync.info("Empfangen: \(what, privacy: .public)\(changed ? "" : String(localized: " (unverändert)"), privacy: .public)")
    }

    /// Sensor-Prototyp (E41): Messdatei der Watch in den Gerätetest-Ordner – synchron, danach löscht WatchConnectivity sie.
    nonisolated func session(_ session: WCSession, didReceive file: WCSessionFile) {
        guard file.metadata?[MotionRecording.transferKey] as? Bool == true else { return }
        MotionPrototypeFiles.receive(file.fileURL)
    }

    nonisolated func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {
        if let error {
            Log.sync.error("WatchConnectivity-Aktivierung fehlgeschlagen: \(error.localizedDescription, privacy: .public)")
        }
        guard activationState == .activated else { return }
        Task { @MainActor in WatchSync.send() }
    }
    nonisolated func sessionDidBecomeInactive(_ session: WCSession) {}
    /// Wechsel auf eine andere Uhr: neu aktivieren, damit deren Übertragungen ankommen.
    nonisolated func sessionDidDeactivate(_ session: WCSession) {
        session.activate()
    }
}

/// iPhone → Watch: zentrale HFmax (E35), Bestgeschwindigkeit für Live-Sprints und Workout-Anzeige (E36) – immer
/// gemeinsam als ein Application Context (er ersetzt jeweils den ganzen vorigen). Nur der letzte Stand zählt, die Watch
/// sichert ihn lokal. Vor der Aktivierung gesetzt → nachgereicht, sobald WatchConnectivity bereit ist.
enum WatchSync {
    static var maxHR: Reference<Double>? {
        didSet { if maxHR != oldValue { send() } }
    }
    /// m/s, persönliche Sprintbasis (`SprintStore.Best.sprintBase`, E62) – die Watch leitet daraus dieselbe Sprintschwelle ab.
    static var sprintBest: Double? {
        didSet { if sprintBest != oldValue { send() } }
    }
    static var display = WorkoutDisplayStore.shared.display {
        didSet { if display != oldValue { send() } }
    }

    static var context: [String: Any] {
        MaxHeartRate.context(maxHR).merging(LiveSprints.context(best: sprintBest)) { $1 }.merging(display.context) { $1 }
    }

    static func send() {
        guard WCSession.isSupported(), WCSession.default.activationState == .activated, WCSession.default.isWatchAppInstalled else { return }
        do {
            try WCSession.default.updateApplicationContext(context)
        } catch {
            Log.sync.error("Stand nicht an die Watch übergeben: \(error.localizedDescription, privacy: .public)")
        }
    }
}
