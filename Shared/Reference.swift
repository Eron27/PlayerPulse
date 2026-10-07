import Foundation

/// Ein Referenzwert mit Herkunft und Stand (E35) – damit jede Anzeige sagen kann, woher ein Wert kommt und wie alt er ist.
nonisolated struct Reference<Value: Equatable & Sendable>: Equatable, Sendable {
    enum Source: String, Sendable {
        case health, profile, measured, formula

        var title: String {
            switch self {
            case .health: String(localized: "Apple Health")
            case .profile: String(localized: "Profil")
            case .measured: String(localized: "gemessen")
            case .formula: String(localized: "220 − Alter")
            }
        }
    }

    let value: Value
    let source: Source
    /// Stand: Messzeitpunkt (Health, Workout) bzw. Profil-Speicherung; nil = abgeleitet oder unbekannt.
    let date: Date?

    /// Erster vorhandener Wert in Prioritätsreihenfolge.
    static func first(_ candidates: Reference?...) -> Reference? {
        candidates.lazy.compactMap { $0 }.first
    }
}

/// HFmax – die EINE Quelle für alles, was davon abhängt: HF-Zonen (iPhone, Watch live) und HF-Belastung (Watch, E16).
/// Reihenfolge: 1. Testwert aus dem Profil, 2. gemessener Höchstwert aus geeigneten Workouts, wenn er über 220 − Alter
/// liegt, 3. 220 − Alter.
/// Ohne alles nil – Zonen fallen dann weg (nichts geschätzt). Das iPhone löst auf und schickt das Ergebnis an die Watch.
nonisolated enum MaxHeartRate {
    static let range = 120.0...230
    /// Gemessen zählt nur, was höchstens ein Jahr alt ist.
    static let measuredWindow: TimeInterval = 365 * 24 * 3600

    static func resolve(test: Int?, testDate: Date?, workoutMaxima: [(date: Date, bpm: Double)], age: Int?, now: Date = .now) -> Reference<Double>? {
        let tested = test.map(Double.init).flatMap { range.contains($0) ? Reference(value: $0, source: .profile, date: testDate) : nil }
        let formula = age.map { Double(220 - $0) }.flatMap { range.contains($0) ? Reference(value: $0, source: .formula, date: nil) : nil }
        // Gemessen korrigiert nur nach oben: Trainings-Maxima sind meist submaximal (Pflichtspiele laufen oft ohne Watch) –
        // ein zu niedriger Wert machte Zonen und die unveränderliche HF-Belastung zu hoch.
        let measured = measured(workoutMaxima, now: now).flatMap { value in formula.map { value.value > $0.value } ?? true ? value : nil }
        return .first(tested, measured, formula)
    }

    /// Zweithöchstes Workout-Maximum der letzten 12 Monate (mind. 2 Workouts): Eine einzelne Spitze des optischen Sensors
    /// wird so nie HFmax. ponytail: robuster wäre ein Perzentil über HF-Samples – erst, wenn das auf dem Gerät nicht reicht.
    static func measured(_ maxima: [(date: Date, bpm: Double)], now: Date = .now) -> Reference<Double>? {
        let recent = maxima.filter { $0.date <= now && now.timeIntervalSince($0.date) <= measuredWindow && range.contains($0.bpm) }
            .sorted { $0.bpm > $1.bpm }
        guard recent.count >= 2 else { return nil }
        return Reference(value: recent[1].bpm, source: .measured, date: recent[1].date)
    }

    // MARK: iPhone → Watch (Application Context: nur der letzte Stand zählt, übersteht Neustarts)

    private static let valueKey = "maxHR"
    private static let sourceKey = "maxHRSource"
    private static let dateKey = "maxHRDate"

    static func context(_ reference: Reference<Double>?) -> [String: Any] {
        guard let reference else { return [:] }
        var context: [String: Any] = [valueKey: reference.value, sourceKey: reference.source.rawValue]
        if let date = reference.date { context[dateKey] = date.timeIntervalSince1970 }
        return context
    }

    /// Tolerant: fehlend, unbekannte Quelle oder unplausibel → nil.
    static func reference(context: [String: Any]) -> Reference<Double>? {
        guard let value = context[valueKey] as? Double, range.contains(value),
              let source = (context[sourceKey] as? String).flatMap(Reference<Double>.Source.init(rawValue:)) else { return nil }
        return Reference(value: value, source: source, date: (context[dateKey] as? Double).map(Date.init(timeIntervalSince1970:)))
    }
}
