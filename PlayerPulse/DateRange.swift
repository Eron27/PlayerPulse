import SwiftUI

/// Zeitraum für Verläufe (Phase 9.9, E43): die bekannten Fenster oder ein freier Zeitraum Start…Ende (Kalendertage,
/// beide inklusive), immer begrenzt auf die tatsächlich vorhandenen Daten.
nonisolated enum HistoryRange: Hashable, Sendable {
    case window(BaselineWindow)
    case custom(start: Date, end: Date)

    var title: String {
        switch self {
        case .window(let window): window.title
        case .custom(let start, let end):
            "\(start.formatted(date: .abbreviated, time: .omitted)) – \(end.formatted(date: .abbreviated, time: .omitted))"
        }
    }

    /// Kalendertage als Intervall [Beginn erster Tag, Beginn des Tags nach dem letzten); nil = alles.
    func interval(now: Date = .now, calendar: Calendar = Calendar(identifier: .iso8601)) -> DateInterval? {
        switch self {
        case .window(let window):
            guard let days = window.days,
                  let start = calendar.date(byAdding: .day, value: -(days - 1), to: calendar.startOfDay(for: now)),
                  let end = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now)) else { return nil }
            return DateInterval(start: start, end: end)
        case .custom(let start, let end):
            let first = calendar.startOfDay(for: min(start, end))
            guard let last = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: max(start, end))) else { return nil }
            return DateInterval(start: first, end: last)
        }
    }

    func contains(_ date: Date, now: Date = .now, calendar: Calendar = Calendar(identifier: .iso8601)) -> Bool {
        guard let interval = interval(now: now, calendar: calendar) else { return date <= now }
        return date >= interval.start && date < interval.end
    }

    /// Freier Zeitraum auf vorhandene Daten begrenzt: nie vor dem ersten Datenpunkt, nie nach heute, Start ≤ Ende.
    static func clamped(start: Date, end: Date, available: ClosedRange<Date>) -> HistoryRange {
        let clamp = { (date: Date) in min(max(date, available.lowerBound), available.upperBound) }
        let a = clamp(start), b = clamp(end)
        return .custom(start: min(a, b), end: max(a, b))
    }
}

/// Fenster wählen; „Eigener“ zeigt zwei Datumsfelder, begrenzt auf die vorhandenen Daten (robuster als ein Zwei-Griff-Slider).
struct RangePicker: View {
    @Binding var range: HistoryRange
    /// Erster Tag mit Daten … heute.
    let available: ClosedRange<Date>

    private enum Choice: Hashable { case window(BaselineWindow), custom }

    var body: some View {
        Picker("Zeitraum", selection: Binding(
            get: { if case .window(let window) = range { Choice.window(window) } else { Choice.custom } },
            set: { choice in
                switch choice {
                case .window(let window): range = .window(window)
                case .custom:
                    // Start: 30 Tage vor heute, aber nie vor den ersten Daten.
                    let start = Calendar.current.date(byAdding: .day, value: -29, to: available.upperBound) ?? available.lowerBound
                    range = HistoryRange.clamped(start: start, end: available.upperBound, available: available)
                }
            }
        )) {
            ForEach(BaselineWindow.allCases, id: \.self) { Text($0.title).tag(Choice.window($0)) }
            Text("Eigener").tag(Choice.custom)
        }
        .pickerStyle(.segmented)
        if case .custom(let start, let end) = range {
            DatePicker("Von", selection: Binding(get: { start }, set: { range = HistoryRange.clamped(start: $0, end: end, available: available) }),
                       in: available, displayedComponents: .date)
            DatePicker("Bis", selection: Binding(get: { end }, set: { range = HistoryRange.clamped(start: start, end: $0, available: available) }),
                       in: available, displayedComponents: .date)
        }
    }

    /// Erster Tag mit Daten bis heute; ohne Daten nur heute.
    static func available(sessions: [ActivitySession], health: HealthHistory, now: Date = .now) -> ClosedRange<Date> {
        let first = (sessions.map(\.start) + [health.sleepHours, health.restingHR, health.hrv, health.vo2max].flatMap { $0.map(\.date) })
            .filter { $0 <= now }.min() ?? now
        return Calendar.current.startOfDay(for: first)...now
    }
}
