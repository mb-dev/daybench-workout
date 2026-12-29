import Foundation

public extension ExposureLedger {
    /// Performed sessions (at least one slot earned an exposure) of one
    /// program, oldest first. An opened-and-abandoned session is absent.
    func performedSessions(programID: String) -> [PerformedSession] {
        performed.filter { $0.programID == programID }
    }

    /// Start of the Monday-first week containing `date`.
    func weekStart(containing date: Date) -> Date {
        date.mondayWeekStart(using: calendar)
    }

    /// Performed sessions in the Monday-first week containing `date` whose
    /// plan satisfies `predicate` (e.g. strength category and primary
    /// purpose), oldest first. `programID == nil` means any program.
    func performedSessions(
        inWeekOf date: Date,
        programID: String? = nil,
        where predicate: (SessionPlan) -> Bool = { _ in true }
    ) -> [PerformedSession] {
        let start = weekStart(containing: date)
        let end = calendar.date(byAdding: .weekOfYear, value: 1, to: start) ?? start
        return performed.filter {
            $0.date >= start && $0.date < end
                && (programID == nil || $0.programID == programID)
                && predicate($0.plan)
        }
    }

    /// Whether a strength session was performed this week under a program
    /// other than `programID` (including sessions logged before sessions
    /// carried a program stamp). `nil` means there is no "other" program.
    func hasStrengthVisit(
        inWeekOf date: Date,
        outside programID: String?,
        where predicate: (SessionPlan) -> Bool
    ) -> Bool {
        guard let programID else { return false }
        return performedSessions(inWeekOf: date, where: predicate).contains { $0.programID != programID }
    }

    /// Whole calendar days from the day was last performed (on or before
    /// `asOf`) to `asOf`; `nil` if never. A planned substitute counts as
    /// the day it stood in for (`PerformedSession.countsAsDayID`). `programID == nil` means any
    /// program.
    func daysSinceLastPerformed(dayID: String, asOf: Date, programID: String? = nil) -> Int? {
        performed.last {
            $0.countsAsDayID == dayID && $0.date <= asOf && (programID == nil || $0.programID == programID)
        }.map { wholeDays(from: $0.date, to: asOf) }
    }

    /// Days since each of `dayIDs` was last performed; never-performed
    /// days are absent from the result.
    func daysSinceLastPerformed(dayIDs: [String], asOf: Date, programID: String? = nil) -> [String: Int] {
        var result: [String: Int] = [:]
        for dayID in dayIDs {
            if let days = daysSinceLastPerformed(dayID: dayID, asOf: asOf, programID: programID) {
                result[dayID] = days
            }
        }
        return result
    }
}
