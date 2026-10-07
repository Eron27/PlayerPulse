import HealthKit
import SwiftUI
import UIKit
import WatchConnectivity

/// Gerätetest (Phase 7.5): Ist nach dem ersten echten Watch-Training alles angekommen? Workout, Route, GPS-Geschwindigkeit,
/// RPE, Timeline, Sprint-Auswertung – für die letzten PlayerPulse-Einheiten, plus Verbindung zur Watch. Nur Anzeige.
struct DiagnosticsView: View {
    let store: TrainingStore
    @State private var routes: [UUID: DeviceCheck.RouteStats] = [:]
    @State private var speeds: [UUID: SpeedDiagnostics] = [:]
    @State private var positionMax: [UUID: Double] = [:]
    @State private var unreadable: Set<UUID> = []

    private static let count = 3

    var body: some View {
        let checks = store.trainings.prefix(Self.count).map(check)
        List {
            if checks.isEmpty {
                Section {
                    EmptyHint(.noData, title: String(localized: "Noch keine PlayerPulse-Einheit"),
                              message: String(localized: "Starte auf der Watch „Fußball starten“, beende die Einheit und prüfe danach hier."))
                }
            }
            ForEach(checks, id: \.title) { check in
                Section(check.title) {
                    ForEach(check.lines, id: \.label) { line in
                        HStack(alignment: .firstTextBaseline) {
                            Image(systemName: Self.icon(line.status))
                                .foregroundStyle(Self.color(line.status))
                                .accessibilityLabel(Self.label(line.status))
                            VStack(alignment: .leading, spacing: 2) {
                                Text(line.label).font(.subheadline)
                                Text(line.value).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
            Section("Verbindung") {
                ForEach(Self.connection, id: \.label) { line in
                    LabeledContent(line.label, value: line.value)
                }
            }
            Section {
                Button("Bericht kopieren", systemImage: "doc.on.doc") {
                    UIPasteboard.general.string = (checks.map { DeviceCheck.report(title: $0.title, lines: $0.lines) }
                        + [DeviceCheck.report(title: String(localized: "Verbindung"), lines: Self.connection)]).joined(separator: "\n\n")
                }
            } footer: {
                Text("RPE und Timeline kommen per WatchConnectivity – das kann nach dem Training einige Minuten dauern. Nach unten ziehen zum Aktualisieren.")
            }
        }
        .navigationTitle("Gerätetest")
        .navigationBarTitleDisplayMode(.inline)
        .task { await loadRoutes() }
        .refreshable { await loadRoutes() }
    }

    private func check(_ training: Training) -> (title: String, lines: [DeviceCheck.Line]) {
        var session = ActivitySession(training: training, rating: FeedbackStore.shared.feedback[training.id])
        session.timeline = MatchTimelineStore.shared.timelines[training.id]
        let title = "\(training.type.title) · \(training.date.formatted(date: .abbreviated, time: .shortened))"
        return (title, DeviceCheck.lines(session: session, rating: FeedbackStore.shared.feedback[training.id], timeline: session.timeline,
                                         route: routes[training.id], routeUnreadable: unreadable.contains(training.id),
                                         speedEntry: SprintStore.shared.entries[training.id], speed: speeds[training.id],
                                         positionMax: positionMax[training.id]))
    }

    private func loadRoutes() async {
        for training in store.trainings.prefix(Self.count) {
            do {
                let locations = try await RouteReader.locations(workoutID: training.id)
                let samples = locations.map {
                    SpeedSample(date: $0.timestamp, speed: $0.speed, speedAccuracy: $0.speedAccuracy, horizontalAccuracy: $0.horizontalAccuracy)
                }
                routes[training.id] = DeviceCheck.RouteStats(samples: samples)
                speeds[training.id] = SpeedCleaning.diagnose(samples)
                positionMax[training.id] = DeviceCheck.positionMaxSpeed(locations)
                unreadable.remove(training.id)
            } catch {
                unreadable.insert(training.id)
            }
        }
    }

    private static var connection: [DeviceCheck.Line] {
        let session = WCSession.isSupported() ? WCSession.default : nil
        func line(_ label: String, _ value: Bool?) -> DeviceCheck.Line {
            DeviceCheck.Line(label: label, value: value.map { $0 ? "ja" : "nein" } ?? "–", status: value == true ? .ok : .missing)
        }
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "?"
        return [
            line(String(localized: "Apple Health verfügbar"), HKHealthStore.isHealthDataAvailable()),
            line(String(localized: "Watch gekoppelt"), session?.isPaired),
            line(String(localized: "PlayerPulse auf der Watch"), session?.isWatchAppInstalled),
            line(String(localized: "Verbindung aktiv"), session.map { $0.activationState == .activated }),
            line(String(localized: "Watch gerade erreichbar"), session?.isReachable),
            DeviceCheck.Line(label: "App-Version", value: "\(version) (\(build))", status: .ok),
        ]
    }

    private static func icon(_ status: DeviceCheck.Status) -> String {
        switch status {
        case .ok: "checkmark.circle.fill"
        case .missing: "exclamationmark.triangle.fill"
        case .pending: "clock"
        case .notNeeded: "minus.circle"
        }
    }

    private static func color(_ status: DeviceCheck.Status) -> Color {
        switch status {
        case .ok: StatusLevel.good.color
        case .missing: StatusLevel.moderate.color
        case .pending, .notNeeded: Palette.textSecondary
        }
    }

    /// VoiceOver: Status in Worten statt Symbolname (Phase 12.9).
    private static func label(_ status: DeviceCheck.Status) -> String {
        switch status {
        case .ok: String(localized: "in Ordnung")
        case .missing: String(localized: "fehlt")
        case .pending: String(localized: "ausstehend")
        case .notNeeded: String(localized: "nicht nötig")
        }
    }
}
