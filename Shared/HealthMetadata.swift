import HealthKit

/// Vertrag Watch → Apple Health → iPhone: die Watch schreibt diese Metadaten ans HKWorkout, das iPhone liest sie.
/// Lesen und Schreiben nur über SessionMetadata. Ignoriert werden „PlayerPulseTitle“ (Phase 1–3) und die nie
/// geschriebenen „PlayerPulseOpponent/Position/Notes“ (Phase 3.5 vorbereitet, in 3.8 in den eigenen Speicher verlegt).
nonisolated enum PlayerPulseMetadata {
    static let load = "PlayerPulseLoad"
    static let sessionType = "PlayerPulseSessionType"
    /// Standardisierter Leistungstest (Phase 9, E40), z. B. „submax.v1“ – nur angehängt, alte Workouts haben ihn nicht.
    static let testProtocol = "PlayerPulseTestProtocol"

    /// Von PlayerPulse erstellt: seit Phase 3.5 immer mit Art, davor immer mit Belastung. Einzige Stelle für diese Regel –
    /// sie entscheidet über Quelle „PlayerPulse“ und darüber, ob PlayerPulse ein Workout aus Health löschen darf.
    static func isPlayerPulse(_ metadata: [String: Any]?) -> Bool {
        metadata?[sessionType] != nil || metadata?[load] != nil
    }
}

/// Health-Rechte nach Bereichen. Angefragt wird ein Bereich erst, wenn eine Funktion seine Daten wirklich nutzt.
nonisolated enum HealthAccess {
    struct Scope {
        let share: Set<HKSampleType>
        let read: Set<HKObjectType>
    }

    /// Heute genutzt – Watch und iPhone fragen genau das an (wer zuerst fragt, deckt beide Geräte ab).
    /// Workouts lesen umfasst auch historische Workouts und Läufe aus Apple Fitness, die Route auch deren GPS.
    static let training: Scope = {
        let share: Set<HKSampleType> = [
            HKObjectType.workoutType(),
            HKQuantityType(.heartRate),
            HKQuantityType(.activeEnergyBurned),
            HKQuantityType(.distanceWalkingRunning),
            HKSeriesType.workoutRoute(),
        ]
        return Scope(share: share, read: Set<HKObjectType>(share).union([HKCharacteristicType(.dateOfBirth)]))
    }()

    /// Erholung und Profil – nur am iPhone angefragt, als Teil von `phone`. Nur was eine Anzeige oder Berechnung nutzt
    /// (App-Store-Begründung je Typ in ARCHITECTURE.md, E35): Schlaf, Ruhepuls, HRV → Bereitschaft; VO₂max, Trainingsminuten
    /// → Verlauf; Größe, Gewicht → Profil ohne Doppelpflege. HF-Erholung und Geschlecht werden nicht genutzt, also nicht angefragt.
    static let recovery = Scope(share: [], read: [
        HKCategoryType(.sleepAnalysis),
        HKQuantityType(.restingHeartRate),
        HKQuantityType(.heartRateVariabilitySDNN),
        HKQuantityType(.vo2Max),
        HKQuantityType(.appleExerciseTime),
        HKQuantityType(.height),
        HKQuantityType(.bodyMass),
    ])

    /// Alles, was das iPhone nutzt (Training + Erholung/Profil) – in einem einzigen Dialog.
    static let phone = Scope(share: training.share, read: training.read.union(recovery.read))

    /// Fragt nur, solange HealthKit noch Typen ohne Entscheidung kennt – sonst kein Request, kein Dialog.
    static func requestIfNeeded(_ store: HKHealthStore, scope: Scope = training) async throws {
        guard try await store.statusForAuthorizationRequest(toShare: scope.share, read: scope.read) != .unnecessary else { return }
        try await store.requestAuthorization(toShare: scope.share, read: scope.read)
    }
}

extension HKUnit {
    nonisolated static let bpm = HKUnit.count().unitDivided(by: .minute())
}
