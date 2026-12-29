import Foundation

/// The one answer to "what about today", shared by Home, the Session tab
/// and the widget: whether the plan has a workout, a rest day or a day off
/// today, what a Start button would run, and which workout comes next.
///
/// The plan says what is offered. Only the log says what happened: a
/// session counts as done here because it was logged, never because its
/// date has passed.
public struct TodayOffer: Sendable {
    public enum Kind: Sendable, Equatable {
        /// The plan has a workout for today.
        case workout
        /// A rest day, and nothing was trained in this program yet:
        /// `start` is the program's first workout.
        case firstWorkout
        /// The program's own rest day, or today's workout was already
        /// logged earlier this week (`doneEarlier`).
        case rest(doneEarlier: DoneEarlier?)
        /// Somebody decided today is free: a day off or a rest day in the
        /// coach's plan, or a rest day the athlete moved here.
        case chosenRest(reason: String?)
    }

    public struct DoneEarlier: Sendable, Equatable {
        public var workout: String
        public var date: Date
    }

    public var kind: Kind
    /// What the plan holds for today: the workout, or the rest day with its
    /// optional walk.
    public var today: SessionPlan
    /// What a Start button runs today; `nil` when nothing is planned.
    public var start: SessionPlan?
    /// The next workout after today.
    public var next: ScheduledWorkoutOccurrence?

    public var isRestDay: Bool {
        switch kind {
        case .workout, .firstWorkout: false
        case .rest, .chosenRest: true
        }
    }

    /// The optional walk of a rest day, when the program has one.
    public var restDayWork: SessionPlan? {
        guard kind != .workout, today.items.contains(where: { $0.role == .work }) else { return nil }
        if case .rest(let done?) = kind, done.workout == today.dayTitle { return nil }
        return today
    }
}

public extension ProgramDefinition {
    /// Whether `day` is a rest day: nothing to do, or one easy extra that
    /// no part of the program names (a walk). Such a day is never planned
    /// work, so it cannot be missed.
    func isRestDay(_ day: DayPlan) -> Bool {
        guard day.purpose == DayPlan.primaryPurpose else { return false }
        if day.items.isEmpty { return true }
        guard day.category != .strength, day.slots.isEmpty, day.referencedExerciseIDs.count <= 1,
              !pillars.isEmpty else { return false }
        return !pillars.contains { $0.dayIds.contains(day.id) }
    }
}

public extension ProgramLibrary {
    /// Whether the program that ran on `date` had a rest day or a day off
    /// there. Reads the plan only.
    static func isRestDay(
        on date: Date,
        calendar: Calendar = .mondayFirst,
        store: ProgramProgressStore = .shared,
        weekPlans: WeekPlanStore? = .shared,
        moves: WeekScheduleStore? = .shared,
        coach: CoachWorkoutStore? = .shared
    ) -> Bool {
        guard let active = activeProgram(store: store) else { return false }
        if let running = program(runningOn: date, calendar: calendar, store: store), running.program.id != active.id {
            let anchor = running.start.mondayWeekStart(using: calendar)
            let days = calendar.dateComponents([.day], from: anchor, to: date.mondayWeekStart(using: calendar)).day ?? 0
            return running.program.day(
                forWeekday: calendar.component(.weekday, from: date), weekIndex: max(days, 0) / 7
            ).map(running.program.isRestDay) ?? true
        }
        if coachWorkout(on: date, calendar: calendar, store: store, moves: moves, coach: coach) != nil { return false }
        if dayOffReason(on: date, calendar: calendar, store: store, weekPlans: weekPlans, moves: moves, coach: coach) != nil {
            return true
        }
        return scheduledDay(on: date, calendar: calendar, store: store, weekPlans: weekPlans, moves: moves, coach: coach)
            .map(active.isRestDay) ?? true
    }

    /// `plan`, which belongs to another date, as it runs when started on
    /// `date`: today's week, with the exercises picked for its own next date.
    static func plan(
        starting plan: SessionPlan,
        on date: Date,
        calendar: Calendar = .mondayFirst,
        store: ProgramProgressStore = .shared,
        weekPlans: WeekPlanStore? = .shared,
        overrides: WorkoutOccurrenceOverrideStore? = nil,
        moves: WeekScheduleStore? = .shared,
        coach: CoachWorkoutStore? = .shared
    ) -> SessionPlan {
        // A coach workout can be started early, as itself.
        if let id = plan.workoutID, let workout = coach?.workout(id: id),
           let early = self.plan(for: workout, on: date, calendar: calendar, store: store, weekPlans: weekPlans, overrides: overrides) {
            return early
        }
        guard let today = self.plan(
            dayID: plan.dayID, on: date, calendar: calendar, store: store,
            weekPlans: weekPlans, overrides: overrides, moves: moves, coach: coach
        ) else { return plan }
        func isScheduled(_ day: Date) -> Bool {
            scheduledDay(
                on: day, calendar: calendar, store: store, weekPlans: weekPlans, moves: moves, coach: coach
            )?.id == plan.dayID
        }
        guard let overrides, !isScheduled(date),
              let own = (1...28).lazy.compactMap({ calendar.date(byAdding: .day, value: $0, to: date) }).first(where: isScheduled),
              let picks = overrides.occurrence(for: own) else { return today }
        return today.applying(picks, day: activeProgram(store: store)?.day(id: plan.dayID))
    }

    /// What today offers. `ledger` holds what was logged; `hasTrained` is
    /// whether any workout of this program was ever logged, for a caller
    /// that read only part of the log.
    static func todayOffer(
        on date: Date,
        ledger: ExposureLedger,
        hasTrained: Bool? = nil,
        calendar: Calendar = .mondayFirst,
        store: ProgramProgressStore = .shared,
        weekPlans: WeekPlanStore? = .shared,
        overrides: WorkoutOccurrenceOverrideStore? = nil,
        moves: WeekScheduleStore? = .shared,
        coach: CoachWorkoutStore? = .shared
    ) -> TodayOffer? {
        guard let program = activeProgram(store: store) else { return nil }
        let logged = LoggedDays(program: program, ledger: ledger, calendar: calendar)
        let workout = coachWorkout(on: date, calendar: calendar, store: store, moves: moves, coach: coach)
        let today = todayPlans(
            on: date, ledger: ledger, calendar: calendar, store: store,
            weekPlans: weekPlans, overrides: overrides, moves: moves, coach: coach
        ).primary

        func scheduled(_ day: Date) -> DayPlan? {
            scheduledDay(on: day, calendar: calendar, store: store, weekPlans: weekPlans, moves: moves, coach: coach)
        }
        func isDone(_ day: DayPlan, on occurrence: Date, countingUpTo end: Date) -> Bool {
            // A program that offers its days by visit keeps its own count.
            guard program.visitOrder == nil else { return false }
            let start = occurrence.mondayWeekStart(using: calendar)
            let planned = (0..<7)
                .compactMap { calendar.date(byAdding: .day, value: $0, to: start) }
                .filter { calendar.startOfDay(for: $0) <= calendar.startOfDay(for: occurrence) && scheduled($0)?.id == day.id }
                .count
            return planned > 0 && logged.count(of: day.id, from: start, before: end) >= planned
        }

        let startOfToday = calendar.startOfDay(for: date)
        let endOfToday = calendar.date(byAdding: .day, value: 1, to: startOfToday) ?? date
        let next = (1...14).lazy
            .compactMap { calendar.date(byAdding: .day, value: $0, to: startOfToday) }
            .first { day in
                if coachWorkout(on: day, calendar: calendar, store: store, moves: moves, coach: coach) != nil { return true }
                guard !isRestDay(on: day, calendar: calendar, store: store, weekPlans: weekPlans, moves: moves, coach: coach),
                      let planned = scheduled(day) else { return false }
                return !isDone(planned, on: day, countingUpTo: endOfToday)
            }
            .map { day in
                ScheduledWorkoutOccurrence(
                    date: day,
                    plan: plan(on: day, calendar: calendar, store: store, weekPlans: weekPlans, overrides: overrides, moves: moves, coach: coach)
                )
            }
        func startable(_ plan: SessionPlan) -> SessionPlan {
            self.plan(
                starting: plan, on: date, calendar: calendar, store: store,
                weekPlans: weekPlans, overrides: overrides, moves: moves, coach: coach
            )
        }

        if workout == nil {
            if let reason = dayOffReason(on: date, calendar: calendar, store: store, weekPlans: weekPlans, moves: moves, coach: coach) {
                let restful = program.day(id: today.dayID).map(program.isRestDay) ?? false
                return TodayOffer(
                    kind: .chosenRest(reason: reason), today: today,
                    start: restful ? next.map { startable($0.plan) } : today, next: next
                )
            }
            let isPlanned = program.dateOverride(on: date, calendar: calendar) != nil
            if !isPlanned, let day = scheduled(date) {
                if program.isRestDay(day) {
                    // A rest day put here on purpose is a decision; the
                    // program's own is only the schedule.
                    let dateKey = WorkoutOccurrenceOverrideStore.dateKey(for: date, calendar: calendar)
                    if moves?.dayID(for: program.id, dateKey: dateKey) == day.id
                        || weekPlans?.scheduledDayID(for: program.id, on: date, calendar: calendar) == day.id {
                        return TodayOffer(kind: .chosenRest(reason: nil), today: today, start: next.map { startable($0.plan) }, next: next)
                    }
                    if !(hasTrained ?? logged.hasAny), let first = firstWorkout(of: program, on: date, calendar: calendar, store: store),
                       let plan = plan(
                           dayID: first.id, on: date, calendar: calendar, store: store,
                           weekPlans: weekPlans, moves: moves, coach: coach
                       ) {
                        return TodayOffer(kind: .firstWorkout, today: today, start: startable(plan), next: next)
                    }
                    return TodayOffer(kind: .rest(doneEarlier: nil), today: today, start: next.map { startable($0.plan) }, next: next)
                }
                if isDone(day, on: date, countingUpTo: startOfToday),
                   let last = logged.last(of: day.id, before: startOfToday) {
                    return TodayOffer(
                        kind: .rest(doneEarlier: .init(workout: today.dayTitle, date: last)),
                        today: today, start: next.map { startable($0.plan) }, next: next
                    )
                }
            }
        }
        return TodayOffer(kind: .workout, today: today, start: today, next: next)
    }

    /// The first workout of the program's week.
    private static func firstWorkout(
        of program: ProgramDefinition, on date: Date, calendar: Calendar, store: ProgramProgressStore
    ) -> DayPlan? {
        if let priority = program.visitOrder.flatMap({ program.day(id: $0.priorityDayID) }) { return priority }
        let anchor = anchorDate(store: store).mondayWeekStart(using: calendar)
        let days = calendar.dateComponents([.day], from: anchor, to: date.mondayWeekStart(using: calendar)).day ?? 0
        return [2, 3, 4, 5, 6, 7, 1].lazy
            .compactMap { program.day(forWeekday: $0, weekIndex: max(days, 0) / 7) }
            .first { !program.isRestDay($0) }
    }

    /// What was logged of one program's own workouts, rest days left out.
    private struct LoggedDays {
        let sessions: [LedgerSession]

        init(program: ProgramDefinition, ledger: ExposureLedger, calendar: Calendar) {
            sessions = ledger.loggedSessions.filter { session in
                guard session.isClosed, session.programID == nil || session.programID == program.id else { return false }
                if let plan = session.plan, !plan.isPrimaryPurpose { return false }
                return program.day(id: session.dayID).map { !program.isRestDay($0) } ?? false
            }
        }

        var hasAny: Bool { !sessions.isEmpty }

        func count(of dayID: String, from start: Date, before end: Date) -> Int {
            sessions.filter { $0.dayID == dayID && $0.date >= start && $0.date < end }.count
        }

        func last(of dayID: String, before end: Date) -> Date? {
            sessions.last { $0.dayID == dayID && $0.date < end }?.date
        }
    }
}

public extension TodayOffer {
    /// "Next: Legs, Friday", for the line under a rest day or a finished
    /// workout; `nil` when nothing is planned in the next two weeks.
    func nextText(from today: Date, calendar: Calendar = .mondayFirst) -> String? {
        next.map { "Next: \($0.plan.dayTitle), \(Self.dayWord($0.date, from: today, calendar: calendar))" }
    }

    /// "tomorrow", "Friday", or "Mon, Jan 12" once a weekday alone would
    /// name two days.
    static func dayWord(_ date: Date, from today: Date, calendar: Calendar = .mondayFirst) -> String {
        let days = calendar.dateComponents(
            [.day], from: calendar.startOfDay(for: today), to: calendar.startOfDay(for: date)
        ).day ?? 0
        switch days {
        case 0: return "today"
        case 1: return "tomorrow"
        case -1: return "yesterday"
        case -6...6: return date.formatted(.dateTime.weekday(.wide))
        default: return date.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())
        }
    }
}

public extension ProgramLibrary {
    /// Two days can trade places when at least one of them has a workout:
    /// a rest day for a rest day changes nothing.
    static func swapChangesAnything(
        _ first: Date, _ second: Date, calendar: Calendar = .mondayFirst, store: ProgramProgressStore = .shared
    ) -> Bool {
        !isRestDay(on: first, calendar: calendar, store: store) || !isRestDay(on: second, calendar: calendar, store: store)
    }

    /// What stands in the calendar of a program that is the same every week.
    static func steadyText(store: ProgramProgressStore = .shared) -> String {
        guard let program = activeProgram(store: store) else { return "" }
        guard let progression = program.progression else { return "Same exercises every week." }
        let rule = progression.name.localizedCaseInsensitiveContains("double progression")
            ? "Add weight when every set reaches the top of its range." : progression.summary
        return ["Same exercises every week.", rule].filter { !$0.isEmpty }.joined(separator: " ")
    }
}

public extension WeightUnit {
    var spokenName: String {
        switch self {
        case .lbs: "pounds"
        case .kg: "kilograms"
        }
    }
}
