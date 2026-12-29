import Foundation
import WorkoutCore

/// THE reading of "what happened" for every day- and week-level question
/// the app asks: is this day done, how many workouts this week, what did
/// the athlete last perform. Built from logged sessions and nothing else —
/// the schedule is a goal, never evidence.
///
/// One definition of "a workout", used everywhere: a CLOSED session
/// (finished or reaped) of one of the program's own primary days.
/// Movement breaks and other support sessions are logged and count
/// toward their own dose, but a two-minute break is not "trained today".
public struct TrainingLog {
    /// Every closed primary session, newest first.
    public let workouts: [WorkoutSession]
    public let calendar: Calendar
    private let allSessions: [WorkoutSession]

    public init(sessions: [WorkoutSession], calendar: Calendar = .mondayFirst) {
        self.calendar = calendar
        self.allSessions = sessions
        self.workouts = sessions
            .filter { $0.isComplete && $0.isPrimaryProgramSession }
            .sorted { ($0.date, $0.id) > ($1.date, $1.id) }
    }

    // MARK: - Days

    /// Workouts logged on `day`, newest first.
    public func workouts(on day: Date) -> [WorkoutSession] {
        workouts.filter { calendar.isDate($0.date, inSameDayAs: day) }
    }

    /// Whether a workout was logged on `day` — optionally one of a given
    /// category, which is how a scheduled row is judged: a strength day
    /// is done when strength was trained that day, whichever strength
    /// session the athlete actually ran.
    public func trained(on day: Date, category: WorkoutCategory? = nil) -> Bool {
        workouts(on: day).contains { session in
            category.map { session.workoutCategoryRawValue == $0.rawValue } ?? true
        }
    }

    // MARK: - Weeks

    /// Workouts in the Monday-first week containing `date`, newest first.
    public func workouts(inWeekOf date: Date) -> [WorkoutSession] {
        let start = date.mondayWeekStart(using: calendar)
        guard let end = calendar.date(byAdding: .day, value: 7, to: start) else { return [] }
        return workouts.filter { $0.date >= start && $0.date < end }
    }

    /// Distinct days with a workout in the week containing `date`, up to
    /// and including `date`'s own day.
    public func trainedDayCount(inWeekOf date: Date, category: WorkoutCategory? = nil) -> Int {
        let endOfDay = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: date)) ?? date
        let days = workouts(inWeekOf: date)
            .filter { $0.date < endOfDay }
            .filter { session in category.map { session.workoutCategoryRawValue == $0.rawValue } ?? true }
            .map { calendar.startOfDay(for: $0.date) }
        return Set(days).count
    }

    // MARK: - Ledger

    /// The same log in the pure form the exposure ledger, the visit-order
    /// rule and the weekly planner read. Every session is included (open
    /// ones are marked, and the ledger ignores them for exposures).
    public var ledgerSessions: [LedgerSession] {
        allSessions.map { session in
            LedgerSession(
                id: session.id,
                date: session.date,
                programID: session.programID,
                dayID: session.planID,
                isClosed: session.isComplete,
                plan: session.planData == nil ? nil : session.plan,
                sets: session.loggedSets.map { set in
                    LedgerSet(
                        plannedItemID: set.plannedItemID,
                        exerciseID: set.exerciseID,
                        date: set.date,
                        heldSeconds: set.heldSeconds,
                        regionID: set.regionID,
                        side: set.side
                    )
                }
            )
        }
    }

    /// Logged hold time per body region for the Monday-first week
    /// containing `date`, goal regions first. Logged sets only: sessions,
    /// between-round stretches and breaks all count, a set with no
    /// measurement counts nothing.
    public func regionDoses(inWeekOf date: Date) -> [RegionDose] {
        ledger.regionDoses(inWeekOf: date)
    }

    public var ledger: ExposureLedger {
        ExposureLedger(sessions: ledgerSessions, calendar: calendar)
    }
}
