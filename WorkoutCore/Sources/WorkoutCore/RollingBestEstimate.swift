import Collections
import Foundation

/// A single (date, value) sample — the shared shape `RollingBestEstimate`
/// and the Progress tab's e1RM charts both read.
public struct DatedEstimate: Equatable, Sendable {
    public var date: Date
    public var value: Double

    public init(date: Date, value: Double) {
        self.date = date
        self.value = value
    }
}

/// The "best 8 wks" headline (calculating-1rep-max.md): a rolling best of
/// per-session e1RM estimates over an ~8-week trailing window, computed
/// once here so the Progress tab's headline number and its dots+line
/// chart can never disagree about what the current verdict is.
///
/// Two series tell one story: the raw per-session estimates are the
/// **dots** (a bad day is visible, unsmoothed), the rolling best is
/// **the line** (the verdict — never lowered by a single lazy/deload/
/// technique day, but honestly drifts down as strong sessions age out of
/// the window on a sustained decline or after a long layoff).
public enum RollingBestEstimate {
    /// ~8 weeks, in days.
    public static let windowDays = 56

    /// One rolling-best point per input sample's own date — the best
    /// value among every sample whose date falls within `windowDays`
    /// before (inclusive) that sample's date. Samples need not be
    /// pre-sorted; the result is returned in date order.
    ///
    /// A classic sliding-window maximum: `deque` holds indices into
    /// `sorted` in strictly decreasing order of value, so its front is
    /// always the current window's max. Each sample pops any
    /// now-dominated values off the back, appends itself, then drops
    /// anything that's aged out of the window off the front — one
    /// amortized O(1) step per sample instead of rescanning the whole
    /// trailing window every time.
    public static func rollingBest(_ samples: [DatedEstimate]) -> [DatedEstimate] {
        let sorted = samples.sorted { $0.date < $1.date }
        var result: [DatedEstimate] = []
        result.reserveCapacity(sorted.count)
        var deque: Deque<Int> = []
        for (index, sample) in sorted.enumerated() {
            let windowStart = sample.date.addingTimeInterval(-Double(windowDays) * 86_400)
            while let lastIndex = deque.last, sorted[lastIndex].value <= sample.value {
                deque.removeLast()
            }
            deque.append(index)
            while let firstIndex = deque.first, sorted[firstIndex].date < windowStart {
                deque.removeFirst()
            }
            result.append(DatedEstimate(date: sample.date, value: sorted[deque.first!].value))
        }
        return result
    }

    /// The headline value as of `asOf` (defaults to the latest sample's
    /// own date) — the rolling-best line's current reading. `nil` when
    /// there's nothing in the window (no samples at all, or `asOf` is
    /// before every sample).
    public static func headline(_ samples: [DatedEstimate], asOf: Date? = nil) -> Double? {
        let sorted = samples.sorted { $0.date < $1.date }
        guard let referenceDate = asOf ?? sorted.last?.date else { return nil }
        let windowStart = referenceDate.addingTimeInterval(-Double(windowDays) * 86_400)
        return sorted
            .filter { $0.date >= windowStart && $0.date <= referenceDate }
            .map(\.value)
            .max()
    }
}
