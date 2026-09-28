import Foundation

nonisolated enum Format {
    static func km(_ meters: Double) -> String {
        (meters / 1000).formatted(.number.precision(.fractionLength(2))) + " km"
    }

    static func minutes(_ seconds: TimeInterval) -> String {
        "\(Int(seconds / 60)) min"
    }

    static func bpm(_ value: Double?) -> String {
        value.map { "\(Int($0)) bpm" } ?? "–"
    }

    static func load(_ value: Double) -> String {
        "\(Int(value.rounded()))"
    }
}
