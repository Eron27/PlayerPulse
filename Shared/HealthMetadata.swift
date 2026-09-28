import HealthKit

/// Vertrag Watch → Apple Health → iPhone: die Watch schreibt diese Metadaten ans HKWorkout, das iPhone liest sie.
/// Lesen und Schreiben nur über SessionMetadata. Der alte Schlüssel „PlayerPulseTitle“ (Phase 1–3) wird ignoriert.
nonisolated enum PlayerPulseMetadata {
    static let load = "PlayerPulseLoad"
    static let sessionType = "PlayerPulseSessionType"
    static let opponent = "PlayerPulseOpponent"
    static let position = "PlayerPulsePosition"
    static let notes = "PlayerPulseNotes"
    static let rpe = "PlayerPulseRPE"
}

/// Ein gemeinsamer Satz Health-Rechte für Watch und iPhone: Wer zuerst fragt, deckt beide Geräte ab.
nonisolated enum HealthAccess {
    static let share: Set<HKSampleType> = [
        HKObjectType.workoutType(),
        HKQuantityType(.heartRate),
        HKQuantityType(.activeEnergyBurned),
        HKQuantityType(.distanceWalkingRunning),
    ]
    static let read: Set<HKObjectType> = Set<HKObjectType>(share).union([HKCharacteristicType(.dateOfBirth)])

    /// Fragt nur, solange HealthKit noch Typen ohne Entscheidung kennt – sonst kein Request, kein Dialog.
    static func requestIfNeeded(_ store: HKHealthStore) async throws {
        guard try await store.statusForAuthorizationRequest(toShare: share, read: read) != .unnecessary else { return }
        try await store.requestAuthorization(toShare: share, read: read)
    }
}

extension HKUnit {
    nonisolated static let bpm = HKUnit.count().unitDivided(by: .minute())
}
