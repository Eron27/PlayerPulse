import Foundation

nonisolated enum Format {
    static func km(_ meters: Double) -> String {
        (meters / 1000).formatted(.number.precision(.fractionLength(2))) + " km"
    }

    static func minutes(_ seconds: TimeInterval) -> String {
        String(localized: "\(Int(seconds / 60)) min")
    }

    /// m/s → „23,4“ (km/h, eine Nachkommastelle).
    static func kmh(_ metersPerSecond: Double) -> String {
        (metersPerSecond * 3.6).formatted(.number.precision(.fractionLength(1)))
    }

    static func bpm(_ value: Double?) -> String {
        value.map { String(localized: "\(Int($0)) bpm") } ?? "–"
    }

    /// nil = nicht gemessen (z. B. ohne HF-Daten) → „–“, nicht 0.
    static func load(_ value: Double?) -> String {
        value.map { "\(Int($0.rounded()))" } ?? "–"
    }
}
