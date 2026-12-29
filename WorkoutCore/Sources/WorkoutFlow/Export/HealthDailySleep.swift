import Foundation

/// One calendar day's sleep: all sleep that ended that day, plus when the
/// main sleep started and ended.
public struct HealthDailySleep: Equatable, Sendable {
    public var asleepMinutes: Int
    public var bedtime: Date
    public var wakeTime: Date

    /// Awake gaps shorter than this do not split a night in two.
    static let longestGap: TimeInterval = 60 * 60

    /// Summaries by the day each sleep ended. `asleep` holds only asleep
    /// stretches (never "in bed" or "awake"), from any number of sources:
    /// overlaps are merged first, so two devices recording the same night
    /// count it once.
    static func byWakeDay(asleep: [DateInterval], calendar: HealthDailyCalendar) -> [String: HealthDailySleep] {
        var sleeps: [(span: DateInterval, asleep: TimeInterval)] = []
        for stretch in merged(asleep) {
            if let last = sleeps.last, stretch.start.timeIntervalSince(last.span.end) < longestGap {
                sleeps[sleeps.count - 1] = (
                    DateInterval(start: last.span.start, end: stretch.end), last.asleep + stretch.duration
                )
            } else {
                sleeps.append((stretch, stretch.duration))
            }
        }
        return Dictionary(grouping: sleeps) { calendar.day(of: $0.span.end) }.compactMapValues { ended in
            guard let main = ended.max(by: { $0.span.duration < $1.span.duration }) else { return nil }
            let minutes = (ended.reduce(0) { $0 + $1.asleep } / 60).rounded()
            return HealthDailySleep(asleepMinutes: max(Int(minutes), 1), bedtime: main.span.start, wakeTime: main.span.end)
        }
    }

    private static func merged(_ intervals: [DateInterval]) -> [DateInterval] {
        var result: [DateInterval] = []
        for interval in intervals.filter({ $0.duration > 0 }).sorted(by: { $0.start < $1.start }) {
            if let last = result.last, interval.start <= last.end {
                result[result.count - 1] = DateInterval(start: last.start, end: max(last.end, interval.end))
            } else {
                result.append(interval)
            }
        }
        return result
    }
}
