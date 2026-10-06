import Foundation
import Testing
@testable import PlayerPulse_Watch_App

/// Live-Geschwindigkeit auf der Watch (Phase 7.10): dieselben Regeln wie am iPhone (`Shared/Speed.swift`). Die Watch sieht
/// die Punkte einzeln bzw. in kleinen Paketen, rechnet auf einem 30-s-Ausschnitt und merkt sich den höchsten Wert – am Ende
/// soll dieselbe Höchstgeschwindigkeit stehen, die das iPhone aus der gespeicherten Route rechnet.
private let t0 = Date(timeIntervalSinceReferenceDate: 815_000_000)

private func series(_ speeds: [Double], from start: TimeInterval = 0) -> [SpeedSample] {
    speeds.enumerated().map {
        SpeedSample(date: t0.addingTimeInterval(start + Double($0.offset)), speed: $0.element, speedAccuracy: 0.3, horizontalAccuracy: 5)
    }
}

/// Wie `WorkoutManager.recordSpeeds` (privat): Ausschnitt `liveSpeedWindow`, `SpeedAnalysis.live`, höchster Wert bleibt.
/// ponytail: nachgebaut, weil der Zähler in der HealthKit-Klasse steckt – als eigener reiner Typ wäre er direkt testbar.
private func liveTop(_ route: [SpeedSample], batch: Int = 1) -> Double? {
    var recent: [SpeedSample] = [], top: Double?
    for start in stride(from: 0, to: route.count, by: batch) {
        let new = Array(route[start..<min(start + batch, route.count)])
        guard let newest = new.map(\.date).max() else { continue }
        recent = (recent + new).filter { newest.timeIntervalSince($0.date) <= WorkoutManager.liveSpeedWindow }
        if let value = SpeedAnalysis.live(recent).top { top = max(top ?? 0, value) }
    }
    return top
}

struct LiveSpeedTests {
    /// Feldtest-Muster (kurzer Antritt 5,2 → 7,2 m/s): Watch und iPhone zeigen 7,2 m/s – einzeln und in Paketen geliefert.
    @Test func sameTopSpeedAsPhone() {
        let route = series([3, 3, 3, 5.2, 7.2, 3, 3, 3, 4, 10.5, 4, 4]) + series([6, 6.5, 6], from: 40)
        let phone = SpeedAnalysis(samples: route).maxSpeed
        #expect(phone == 7.2)
        #expect(liveTop(route) == phone)
        #expect(liveTop(route, batch: 5) == phone)
    }

    /// Der neueste Punkt zählt erst mit Nachfolger (sonst stünde eine Einzelspitze kurz als Höchstwert da);
    /// `current` fehlt nach einer GPS-Lücke. Version 5 (E62): Höchstwert erst mit gemessenem Abbremsen danach.
    @Test func newestPointWaitsForSuccessor() {
        #expect(SpeedAnalysis.live([]).top == nil && SpeedAnalysis.live([]).current == nil)
        #expect(SpeedAnalysis.live(series([3, 2, 9.9])).top == 3)
        #expect(SpeedAnalysis.live(series([3, 2, 9.9])).current == 2)
        #expect(SpeedAnalysis.live(series([3, 3, 9.9, 9.9, 8])).top == nil) // noch kein Abbremsen gesichert
        #expect(SpeedAnalysis.live(series([3, 3, 9.9, 9.9, 8, 7])).top == 9.9)
        #expect(SpeedAnalysis.live(series([4, 3, 10.5, 4])).top == 4) // Spitze erkannt, sobald der Nachfolger da ist
        let gap = series([3, 2]) + series([3], from: 5)
        #expect(SpeedAnalysis.live(gap).current == nil)
        #expect(SpeedAnalysis.live(gap).top == 3)
    }

    /// Zufällige Fußball-Routen ohne Fahrten (fester Seed): Live-Höchstwert = iPhone-Höchstwert.
    @Test func randomRoutesMatchPhone() {
        var rng = SplitMix64(seed: 9)
        for number in 0..<150 {
            var time = 0.0, speed = 3.0, route: [SpeedSample] = []
            for _ in 0..<Int.random(in: 0...120, using: &rng) {
                time += [0.5, 1, 1, 1, 1, 2, 3].randomElement(using: &rng)!
                speed = Double.random(in: 0..<1, using: &rng) < 0.05
                    ? Double.random(in: 0...12, using: &rng) : min(max(speed + Double.random(in: -2...2, using: &rng), 0), 6.9)
                route.append(SpeedSample(date: t0.addingTimeInterval(time), speed: speed, speedAccuracy: 0.5,
                                         horizontalAccuracy: Double.random(in: 1...25, using: &rng)))
            }
            let phone = SpeedAnalysis(samples: route).maxSpeed
            // Live zählt der letzte Punkt erst mit Nachfolger: ein Punkt nach einer Lücke (isoliert, ändert am iPhone nichts).
            let settled = route + [SpeedSample(date: t0.addingTimeInterval(time + 5), speed: 0, speedAccuracy: 0.5, horizontalAccuracy: 5)]
            #expect(SpeedAnalysis(samples: settled).maxSpeed == phone, "Reihe \(number)")
            #expect(liveTop(settled) == phone, "Reihe \(number)")
            #expect(liveTop(settled, batch: 4) == phone, "Reihe \(number)")
        }
    }

    /// Vergessener Stopp mit dem Auto (30 km/h). Das iPhone verwirft die Fahrt (> 10 s ab 25,2 km/h). Früher (bekannter
    /// Fehler) übernahm die Watch live ihre ersten Sekunden als Höchstwert; seit E62 zählt ein Wert erst mit gemessenem
    /// Abbremsen – bis dahin hat die Fahrzeugregel die Fahrt schon verworfen.
    @Test func carRideIsNotLiveTopSpeed() {
        let ride = series([3, 3, 4, 5] + Array(repeating: 30 / 3.6, count: 60) + [5, 4, 3, 3])
        #expect(SpeedAnalysis(samples: ride).maxSpeed == 4)
        #expect(liveTop(ride) == SpeedAnalysis(samples: ride).maxSpeed)
    }
}

nonisolated private struct SplitMix64: RandomNumberGenerator {
    var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}
