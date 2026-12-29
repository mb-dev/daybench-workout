import Foundation

/// How a gap since an exercise was last logged changes today's target.
/// Strength is not lost in a week, but after a few weeks away the last
/// logged number is a poor basis for "beat it", and after a couple of
/// months it is not a basis at all. One rule shared by the slot engine and
/// by the targets that bypass it (relative-strength, rest-pause).
public enum LayoffRule {
    /// Whole days away at which progression pauses: hold the last load and
    /// rebuild from the bottom of the range.
    public static let holdAfterDays = 21
    /// Whole days away at which the last numbers stop being a prescription:
    /// no target is computed and the athlete picks (the "Last: …" reference
    /// still shows).
    public static let resetAfterDays = 56

    public enum Stage: Equatable, Sendable {
        /// Recent enough to progress normally.
        case none
        /// `holdAfterDays ..< resetAfterDays` away: same load, bottom of range.
        case hold
        /// `resetAfterDays`+ away: no computed target.
        case reset
    }

    /// Calendar days between the day of the last exposure and `asOf`.
    /// Calendar-day (not elapsed-seconds) math so a DST change inside the
    /// gap cannot shave a day off.
    public static func days(from last: Date, to asOf: Date, calendar: Calendar) -> Int {
        let from = calendar.startOfDay(for: last)
        let to = calendar.startOfDay(for: asOf)
        return calendar.dateComponents([.day], from: from, to: to).day ?? 0
    }

    /// `asOf == nil` switches the rule off.
    public static func stage(lastExposure last: Date, asOf: Date?, calendar: Calendar = .current) -> Stage {
        guard let asOf else { return .none }
        let days = days(from: last, to: asOf, calendar: calendar)
        if days >= resetAfterDays { return .reset }
        if days >= holdAfterDays { return .hold }
        return .none
    }
}
