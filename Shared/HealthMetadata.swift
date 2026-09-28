import HealthKit

/// Vertrag Watch → Apple Health → iPhone: die Watch schreibt diese Metadaten ans HKWorkout, das iPhone liest sie.
nonisolated enum PlayerPulseMetadata {
    static let title = "PlayerPulseTitle"
    static let load = "PlayerPulseLoad"
}

extension HKUnit {
    nonisolated static let bpm = HKUnit.count().unitDivided(by: .minute())
}
