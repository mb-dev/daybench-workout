import Foundation
import WorkoutCore

public struct TrainingRhythmSummary: Equatable, Sendable {
    public var category: WorkoutCategory
    public var completedThisWeek: Int
    public var plannedThisWeek: Int
    public var rollingFourWeekCompletionRate: Double
    public var successfulWeekStreak: Int
    /// Finished weeks since the first program began, this one not counted.
    public var fullWeeks: Int

    /// The share of the last four weeks as a percentage. A new athlete has
    /// no four weeks to take a share of, so there is none before that.
    public var fourWeekPercent: Int? {
        guard fullWeeks >= 4 else { return nil }
        return Int((rollingFourWeekCompletionRate * 100).rounded())
    }

    public var completedPlannedWeek: Bool {
        plannedThisWeek > 0 && completedThisWeek >= plannedThisWeek
    }

    public var headline: String {
        "\(completedThisWeek) of \(plannedThisWeek) planned \(category.rawValue.lowercased()) sessions"
    }

    public var rhythmText: String? {
        successfulWeekStreak > 0 ? "\(successfulWeekStreak)-week training rhythm" : nil
    }

    public init(
        category: WorkoutCategory,
        completedThisWeek: Int,
        plannedThisWeek: Int,
        rollingFourWeekCompletionRate: Double,
        successfulWeekStreak: Int,
        fullWeeks: Int = 0
    ) {
        self.fullWeeks = fullWeeks
        self.category = category
        self.completedThisWeek = completedThisWeek
        self.plannedThisWeek = plannedThisWeek
        self.rollingFourWeekCompletionRate = rollingFourWeekCompletionRate
        self.successfulWeekStreak = successfulWeekStreak
    }
}

public struct TrainingRhythmWeek: Equatable, Sendable {
    public var weekStart: Date
    public var completed: Int
    public var planned: Int
    public var isCurrentWeek: Bool

    public var successful: Bool { planned > 0 && completed >= planned }

    public init(weekStart: Date, completed: Int, planned: Int, isCurrentWeek: Bool) {
        self.weekStart = weekStart
        self.completed = completed
        self.planned = planned
        self.isCurrentWeek = isCurrentWeek
    }
}

public enum TrainingRhythmEngine {
    /// Pure reducer. An unfinished current week does not destroy an existing
    /// rhythm; it becomes part of the streak only after its plan is complete.
    public static func summarize(
        category: WorkoutCategory,
        weeks: [TrainingRhythmWeek]
    ) -> TrainingRhythmSummary {
        let ordered = weeks.sorted { $0.weekStart > $1.weekStart }
        let current = ordered.first(where: \.isCurrentWeek)
            ?? TrainingRhythmWeek(weekStart: .distantPast, completed: 0, planned: 0, isCurrentWeek: true)
        let rolling = Array(ordered.prefix(4))
        let rollingPlanned = rolling.reduce(0) { $0 + $1.planned }
        let rollingCompleted = rolling.reduce(0) { $0 + min($1.completed, $1.planned) }
        let rate = rollingPlanned > 0 ? Double(rollingCompleted) / Double(rollingPlanned) : 0

        let streakCandidates = current.successful ? ordered : ordered.filter { !$0.isCurrentWeek }
        var streak = 0
        for week in streakCandidates {
            guard week.planned > 0, week.successful else { break }
            streak += 1
        }
        return TrainingRhythmSummary(
            category: category,
            completedThisWeek: min(current.completed, current.planned),
            plannedThisWeek: current.planned,
            rollingFourWeekCompletionRate: rate,
            successfulWeekStreak: streak,
            fullWeeks: ordered.filter { !$0.isCurrentWeek }.count
        )
    }

    @MainActor
    public static func summary(
        category: WorkoutCategory,
        asOf date: Date,
        sessions: [WorkoutSession],
        programStore: ProgramProgressStore = .shared,
        calendar: Calendar = .mondayFirst
    ) -> TrainingRhythmSummary {
        let currentWeek = date.mondayWeekStart(using: calendar)
        // The rhythm starts with the first program this device ran, not
        // the active one's start: an earlier program's weeks stay judged
        // against what THAT program scheduled.
        let firstStart = programStore.recordedStartDates.values.min()
            ?? ProgramLibrary.anchorDate(store: programStore)
        let anchor = firstStart.mondayWeekStart(using: calendar)
        let log = TrainingLog(sessions: sessions, calendar: calendar)
        let weekCount = max(4, min(104, ((calendar.dateComponents([.day], from: anchor, to: currentWeek).day ?? 0) / 7) + 1))
        let weeks = (0..<weekCount).compactMap { offset -> TrainingRhythmWeek? in
            guard let weekStart = calendar.date(byAdding: .weekOfYear, value: -offset, to: currentWeek),
                  weekStart >= anchor,
                  let weekEnd = calendar.date(byAdding: .day, value: 6, to: weekStart) else { return nil }
            return TrainingRhythmWeek(
                weekStart: weekStart,
                completed: log.trainedDayCount(inWeekOf: weekEnd, category: category),
                planned: ProgramLibrary.scheduledDayCount(
                    of: category,
                    inWeekStarting: weekStart,
                    calendar: calendar,
                    store: programStore
                ),
                isCurrentWeek: offset == 0
            )
        }
        return summarize(category: category, weeks: weeks)
    }
}
