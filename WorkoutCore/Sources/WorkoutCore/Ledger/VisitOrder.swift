import Foundation

/// Which strength session the app offers for the NEXT visit of a week
/// (the "visit order" rule).
///
/// The rule, computed from what was PERFORMED this week, not from a visit
/// counter:
/// 1. If the priority day has not been performed this week, offer it
///    (visit 1; also the answer when a bonus day was done by hand first).
/// 2. Otherwise offer the bonus day, among those not yet performed this
///    week, that has gone longest without being performed. A bonus day
///    that was never performed beats any date; equal days-since, or two
///    never-performed days, resolve by config order. (Visit 2 picks the
///    longest-unperformed bonus; visit 3 therefore gets the other one.)
/// 3. Once the priority day and every bonus day have been performed this
///    week, offer the priority day again.
///
/// A logged planned date substitute counts as the day it stood in for
/// (`PerformedSession.countsAsDayID`): a home session recorded as
/// standing in for Wednesday makes Wednesday done this week. A substitute
/// that was only planned, never logged, counts for nothing.
///
/// A strength session logged this week under a different program (the
/// week a program is switched) is a visit too: it stands in for the
/// priority day, so the next visit is offered a bonus day.
///
/// The offer is a default, never a lock; callers may let the athlete pick
/// any day.
public struct VisitOrder: Sendable, Equatable {
    public var priorityDayID: String
    public var bonusDayIDs: [String]

    public init(priorityDayID: String, bonusDayIDs: [String]) {
        self.priorityDayID = priorityDayID
        self.bonusDayIDs = bonusDayIDs
    }

    /// - Parameters:
    ///   - performedThisWeek: the performed strength sessions of the
    ///     current Monday-first week; days outside this config are ignored.
    ///   - ledger: supplies how long each bonus day has gone unperformed.
    ///   - asOf: the reference date for "days since".
    public func nextDayID(
        performedThisWeek: [PerformedSession],
        ledger: ExposureLedger,
        asOf: Date,
        priorityCoveredElsewhere: Bool = false
    ) -> String {
        var done = Set(performedThisWeek.map(\.countsAsDayID))
        if priorityCoveredElsewhere { done.insert(priorityDayID) }
        guard done.contains(priorityDayID) else { return priorityDayID }

        var best: (dayID: String, days: Int?)?
        for dayID in bonusDayIDs where !done.contains(dayID) {
            let days = ledger.daysSinceLastPerformed(dayID: dayID, asOf: asOf)
            guard let current = best else { best = (dayID, days); continue }
            if Self.isLongerUnperformed(days, than: current.days) { best = (dayID, days) }
        }
        return best?.dayID ?? priorityDayID
    }

    /// Convenience: derives this week's performed sessions from the ledger.
    /// `isStrength` selects the plans that count as strength visits.
    public func nextDayID(
        ledger: ExposureLedger,
        asOf: Date,
        programID: String? = nil,
        isStrength: (SessionPlan) -> Bool
    ) -> String {
        nextDayID(
            performedThisWeek: ledger.performedSessions(inWeekOf: asOf, programID: programID, where: isStrength),
            ledger: ledger,
            asOf: asOf,
            priorityCoveredElsewhere: ledger.hasStrengthVisit(inWeekOf: asOf, outside: programID, where: isStrength)
        )
    }

    /// `nil` days means never performed, which outranks every date. Strict,
    /// so earlier config entries win ties.
    private static func isLongerUnperformed(_ candidate: Int?, than incumbent: Int?) -> Bool {
        switch (candidate, incumbent) {
        case (nil, .some): return true
        case (.some, nil), (nil, nil): return false
        case let (.some(a), .some(b)): return a > b
        }
    }
}
