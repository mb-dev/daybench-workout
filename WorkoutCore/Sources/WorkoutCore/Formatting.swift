import Foundation

public extension Int {
    /// Formats seconds as "M:SS" (e.g. 90 → "1:30"), clamping negatives
    /// to 0:00 — a countdown that overshoots renders as done, never as
    /// "-1:-30".
    var mmss: String {
        let clamped = Swift.max(0, self)
        return String(format: "%d:%02d", clamped / 60, clamped % 60)
    }

    /// Formats a hold's seconds: "45s" under a minute, then minutes and
    /// seconds ("1m 30s", "2m"). Negatives clamp to "0s".
    var holdText: String {
        let clamped = Swift.max(0, self)
        guard clamped >= 60 else { return "\(clamped)s" }
        let seconds = clamped % 60
        return seconds == 0 ? "\(clamped / 60)m" : "\(clamped / 60)m \(seconds)s"
    }

    /// Formats seconds as a short human-readable duration (e.g. 240 → "4 min").
    var durationText: String {
        let mins = self / 60
        return mins < 1 ? "\(self)s" : "\(mins) min"
    }

    /// Formats seconds as whole minutes for weekly totals and goals.
    var minutesText: String {
        "\(Swift.max(self, 0) / 60) min"
    }

    /// Reorders a `Calendar.Component.weekday` raw value (1 = Sunday ...
    /// 7 = Saturday) so Monday sorts first — for display ordering only,
    /// e.g. sorting a week's schedule rows Mon-first regardless of locale.
    var mondayFirstWeekdayOrder: Int { (self + 5) % 7 }
}

public extension Double {
    func clamped(to range: ClosedRange<Double>) -> Double {
        min(max(self, range.lowerBound), range.upperBound)
    }
}

public extension Calendar {
    /// `.current`, but Monday-first regardless of locale — every "this
    /// week" grid, chart bucket, or streak in the app is Mon-Sun, so this
    /// is the one calendar those computations should share.
    static var mondayFirst: Calendar {
        var calendar = Calendar.current
        calendar.firstWeekday = 2
        return calendar
    }
}

public extension Date {
    /// Start of the Monday-first week containing this date.
    func mondayWeekStart(using calendar: Calendar = .mondayFirst) -> Date {
        calendar.dateInterval(of: .weekOfYear, for: self)?.start ?? self
    }
}
