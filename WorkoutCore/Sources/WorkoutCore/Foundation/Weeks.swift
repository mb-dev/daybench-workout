import Foundation

/// One week's reduced value — the shared shape every weekly chart/summary
/// series uses instead of a private `(weekStart, value)` struct per view.
public struct WeekPoint: Identifiable, Sendable, Equatable {
    public var id: Date { weekStart }
    public let weekStart: Date
    public let value: Double

    public init(weekStart: Date, value: Double) {
        self.weekStart = weekStart
        self.value = value
    }
}

public extension Sequence {
    /// Buckets elements into Monday-first weeks and reduces each bucket
    /// to one value; a bucket whose reducer returns `nil` is omitted.
    /// Result is sorted ascending by week.
    func weeklyPoints(
        date: (Element) -> Date,
        calendar: Calendar = .mondayFirst,
        reduce: ([Element]) -> Double?
    ) -> [WeekPoint] {
        Dictionary(grouping: self) { date($0).mondayWeekStart(using: calendar) }
            .compactMap { weekStart, elements in
                reduce(elements).map { WeekPoint(weekStart: weekStart, value: $0) }
            }
            .sorted { $0.weekStart < $1.weekStart }
    }
}
