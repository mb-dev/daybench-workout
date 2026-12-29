import Foundation
import WorkoutCore

/// One day of a "showing up" week strip — plan-vs-done, skips visible:
/// `done` (a session logged with no exercise skipped; a rest cut short
/// never counts), `skipped` (a session
/// logged but with at least one skipped exercise — partial credit, never
/// silently rendered as a full "done"), `missed` (a past plan day with no
/// session at all), `rest` (a past day the plan left free: nothing was
/// planned, so nothing was missed), `today`, `upcoming`, or `beforeStart` (a date before
/// the program's own start date — the plan didn't exist yet, so it's
/// neither "missed" nor "upcoming," just not applicable at all).
///
/// Lives in `WorkoutFlow` (not the `WorkoutApp` target) so both the app's
/// Progress tab (`ShowingUpCard`/`ShowingUpDetailView`) and the
/// `WorkoutWidgets` home-screen widget compute the exact same
/// adherence judgment from the exact same `WorkoutSession` rows — one
/// judgment function, not two that could drift.
public enum ShowingUpDayState: Sendable, Equatable { case done, skipped, missed, rest, today, upcoming, beforeStart }

public struct ShowingUpDay: Identifiable {
    public var id: Date { date }
    public var date: Date
    public var state: ShowingUpDayState
    public var sessionsThatDay: [WorkoutSession]

    public init(date: Date, state: ShowingUpDayState, sessionsThatDay: [WorkoutSession]) {
        self.date = date
        self.state = state
        self.sessionsThatDay = sessionsThatDay
    }
}

/// - Parameter anchorDate: the program's own start date
///   (`ProgramProgressStore`) — days strictly before it are `.beforeStart`
///   ("not applicable," never judged as missed) since the plan didn't
///   exist yet. Defaults to the shared store's real anchor; tests pass an
///   explicit one so a manually edited later anchor is exercised
///   deterministically.
public func showingUpDays(
    for weekStart: Date,
    sessions: [WorkoutSession],
    anchorDate: Date = ProgramLibrary.anchorDate(),
    now: Date = .now,
    isRestDay: (Date) -> Bool = { ProgramLibrary.isRestDay(on: $0) }
) -> [ShowingUpDay] {
    let calendar = Calendar.mondayFirst
    let log = TrainingLog(sessions: sessions, calendar: calendar)
    let today = calendar.startOfDay(for: now)
    let anchorDayStart = calendar.startOfDay(for: anchorDate)
    return (0..<7).compactMap { offset -> ShowingUpDay? in
        guard let date = calendar.date(byAdding: .day, value: offset, to: weekStart) else { return nil }
        let dayStart = calendar.startOfDay(for: date)
        let sessionsThatDay = log.workouts(on: dayStart)
        let state: ShowingUpDayState
        if dayStart < anchorDayStart {
            state = .beforeStart
        } else if dayStart == today {
            state = .today
        } else if dayStart > today {
            state = .upcoming
        } else if sessionsThatDay.isEmpty {
            state = isRestDay(dayStart) ? .rest : .missed
        } else if sessionsThatDay.contains(where: { session in session.activityTimings.contains(where: \.isSkippedExercise) }) {
            state = .skipped
        } else {
            state = .done
        }
        return ShowingUpDay(date: dayStart, state: state, sessionsThatDay: sessionsThatDay)
    }
}

/// How many days in a week are actually judgeable — excludes
/// `.beforeStart` days and days the plan leaves free from any "N of D"
/// denominator, so a week straddling the program's start date reads e.g.
/// "2 of 3," not "2 of 7."
public func applicableDayCount(
    _ days: [ShowingUpDay],
    isRestDay: (Date) -> Bool = { ProgramLibrary.isRestDay(on: $0) }
) -> Int {
    days.filter { day in
        switch day.state {
        case .beforeStart, .rest: false
        case .done, .skipped, .missed: true
        case .today, .upcoming: !day.sessionsThatDay.isEmpty || !isRestDay(day.date)
        }
    }.count
}
