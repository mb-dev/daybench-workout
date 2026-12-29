import Foundation

/// The active program wired into its calendar: the content snapshot
/// supplies the days, `ProgramClock` says which wave/week a date is, the
/// installed `WeekPlan` (if any) sets the week's exercises and rep ranges,
/// and this type ties them together.
///
/// Two separate questions are answered here and must stay separate:
/// - WHICH day: `scheduledDay(on:)` (the weekday goal) — or the caller
///   names a day outright (`plan(dayID:on:)`), which is how a session
///   chosen by visit order, or picked by hand, is resolved.
/// - WHAT that day contains on a date: `resolve`, the single path every
///   public function goes through.
public struct ProgramLibrary {
    /// The program a device runs before its first-run picker (or the
    /// athlete file) has chosen one: the starter. Never a stand-in for "the
    /// active program": use `activePlanID(store:)`.
    public static var planID: String {
        #if DEBUG
        // With `WORKOUT_CONTENT_DIR`, for tests written against a program
        // in that folder.
        if let id = ProcessInfo.processInfo.environment["WORKOUT_DEFAULT_PROGRAM"], !id.isEmpty { return id }
        #endif
        return "bodybuilding-starter"
    }

    public static let strengthProgression = ProgramProgression(
        name: "Double Progression + Pattern Continuity",
        summary: "Keep the weekly strength templates stable during the block, earn reps first, then add load while progress rolls up by movement pattern.",
        rules: [
            "Primary strength slots use the programmed rep range before load jumps.",
            "When all work rounds reach the top of the range with clean reps, increase load next exposure.",
            "Exercise swaps stay inside the same movement pattern so rotations still build one progress line.",
            "Technique, mobility, and cardio work stay out of strength e1RM scoring.",
        ]
    )

    /// The anchor every `ProgramClock` position in the app is computed
    /// from — a single stored date so the Program tab's start-date editor
    /// and Home's upcoming list can never drift apart. `store` defaults to
    /// the shared, real-`UserDefaults`-backed instance; pass an isolated
    /// one (e.g. `ScenarioDriver`'s) to keep a scenario/test run from
    /// touching real persisted state.
    /// The running program — the picker's or the athlete file's choice.
    public static func activePlanID(store: ProgramProgressStore = .shared) -> String {
        store.activePlanID ?? planID
    }

    /// The active program's definition, or `nil` while the app does not
    /// hold it: another program is never run in its place.
    public static func activeProgram(store: ProgramProgressStore = .shared) -> ProgramDefinition? {
        ContentRegistry.shared.snapshot.program(id: activePlanID(store: store))
    }

    /// Whether the athlete's training still has to come from their computer:
    /// nothing is planned or offered until it has.
    public static func isWaitingForTraining(
        store: ProgramProgressStore = .shared,
        athlete: AthleteStore = .shared
    ) -> Bool {
        athlete.awaitingTraining || activeProgram(store: store) == nil
    }

    public static func anchorDate(store: ProgramProgressStore = .shared) -> Date { store.startDate(for: activePlanID(store: store)) }

    public static func clock(store: ProgramProgressStore = .shared) -> ProgramClock {
        ProgramClock(anchorDate: anchorDate(store: store), structure: periodization(store: store))
    }

    /// The active program's cycle shape (classic when the file is
    /// silent) — every "week N of M / wave X of Y" display reads this.
    public static func periodization(store: ProgramProgressStore = .shared) -> PeriodizationStructure {
        activeProgram(store: store)?.periodization ?? .classic
    }

    /// "Week 3 of 12", or "Week 3" for a program without a length.
    public static func weekText(
        on date: Date? = nil,
        calendar: Calendar = .mondayFirst,
        store: ProgramProgressStore = .shared
    ) -> String {
        let position = clock(store: store).position(on: date, calendar: calendar)
        guard activeProgram(store: store)?.hasCycle == true else { return "Week \(position.programWeek)" }
        return "Week \(position.weekInCycle) of \(periodization(store: store).weeksPerCycle)"
    }

    /// Manual per-rotation advances (early-rotate accepts) — same store
    /// `RotationTimeline.trackedTimelines` reads by default, so a
    /// resolved workout and the rotation table can never disagree about
    /// which variant is due.
    public static func rotationOffsets(store: ProgramProgressStore = .shared) -> [String: Int] { store.rotationOffsets }

    /// Zero-based calendar week index of `date` since the program
    /// anchor's Monday-start week — the counter week-cycled schedules
    /// and exposure rotation advance on.
    private static func weekIndex(of date: Date, calendar: Calendar, store: ProgramProgressStore) -> Int {
        let anchor = anchorDate(store: store).mondayWeekStart(using: calendar)
        let days = calendar.dateComponents([.day], from: anchor, to: date.mondayWeekStart(using: calendar)).day ?? 0
        return max(days, 0) / 7
    }

    /// The program that was running on `date`, with its start date: of
    /// the programs this device has a recorded start for, the one that
    /// started most recently on or before `date`. `nil` before the first
    /// recorded start. Past weeks are judged against THIS, so switching
    /// programs never rewrites what an earlier week had planned.
    public static func program(
        runningOn date: Date,
        calendar: Calendar = .mondayFirst,
        store: ProgramProgressStore = .shared
    ) -> (program: ProgramDefinition, start: Date)? {
        let snapshot = ContentRegistry.shared.snapshot
        let day = calendar.startOfDay(for: date)
        return store.recordedStartDates
            .compactMap { id, start in snapshot.program(id: id).map { (program: $0, start: start) } }
            .filter { calendar.startOfDay(for: $0.start) <= day }
            .max { ($0.start, $0.program.id) < ($1.start, $1.program.id) }
    }

    /// How many days of `category` the program running that week had
    /// scheduled in the Monday-first week starting `weekStart`. Days
    /// before the device's first recorded program start plan nothing, and
    /// neither does a rest day with its optional walk.
    public static func scheduledDayCount(
        of category: WorkoutCategory,
        inWeekStarting weekStart: Date,
        calendar: Calendar = .mondayFirst,
        store: ProgramProgressStore = .shared
    ) -> Int {
        (0..<7).filter { offset in
            guard let day = calendar.date(byAdding: .day, value: offset, to: weekStart),
                  let running = program(runningOn: day, calendar: calendar, store: store)
            else { return false }
            let anchor = running.start.mondayWeekStart(using: calendar)
            let days = calendar.dateComponents([.day], from: anchor, to: day.mondayWeekStart(using: calendar)).day ?? 0
            guard let planned = running.program.day(
                forWeekday: calendar.component(.weekday, from: day),
                weekIndex: max(days, 0) / 7
            ), !running.program.isRestDay(planned) else { return false }
            return planned.category == category
        }.count
    }

    // MARK: - The coach layer

    /// The coach workout in force on `date`. A session the athlete moved
    /// onto the date wins over it, unless it is the very day it adjusts.
    public static func coachWorkout(
        on date: Date,
        calendar: Calendar = .mondayFirst,
        store: ProgramProgressStore = .shared,
        moves: WeekScheduleStore? = .shared,
        coach: CoachWorkoutStore? = .shared
    ) -> CoachWorkout? {
        guard let program = activeProgram(store: store),
              let workout = coach?.workout(on: date, calendar: calendar) else { return nil }
        let dateKey = WorkoutOccurrenceOverrideStore.dateKey(for: date, calendar: calendar)
        if let movedID = moves?.dayID(for: program.id, dateKey: dateKey), movedID != workout.adjusts {
            return nil
        }
        return workout
    }

    /// `workout` as it would run if started on `date`: how an upcoming one
    /// is started early. Swaps saved for its own date come with it.
    public static func plan(
        for workout: CoachWorkout,
        on date: Date,
        calendar: Calendar = .mondayFirst,
        store: ProgramProgressStore = .shared,
        weekPlans: WeekPlanStore? = .shared,
        overrides: WorkoutOccurrenceOverrideStore? = nil,
        gyms: GymStore = .shared
    ) -> SessionPlan? {
        guard let program = activeProgram(store: store) else { return nil }
        let resolved: SessionPlan
        let day: DayPlan?
        if workout.isReplacement {
            day = nil
            resolved = workout.sessionPlan(program: program, position: clock(store: store).position(on: date, calendar: calendar))
        } else {
            guard let adjusted = workout.adjusts.flatMap(program.day(id:)) else { return nil }
            day = adjusted
            resolved = resolve(adjusted, in: program, on: date, calendar: calendar, store: store, weekPlans: weekPlans, coach: workout, gyms: gyms)
        }
        guard let own = workout.day(calendar: calendar), let occurrence = overrides?.occurrence(for: own) else { return resolved }
        return resolved.applying(occurrence, day: day)
    }

    // MARK: - Which day

    /// The day the weekly schedule names for `date` — the program's goal
    /// for that weekday, not a record that anything happened.
    ///
    /// A session moved onto the date wins over the weekday: the athlete's
    /// own move first (`WeekScheduleStore`), then the day a coach workout
    /// adjusts, then the week plan's move (`WeekPlan.schedule`).
    public static func scheduledDay(
        on date: Date,
        calendar: Calendar = .mondayFirst,
        store: ProgramProgressStore = .shared,
        weekPlans: WeekPlanStore? = .shared,
        moves: WeekScheduleStore? = .shared,
        coach: CoachWorkoutStore? = .shared
    ) -> DayPlan? {
        guard let program = activeProgram(store: store) else { return nil }
        let dateKey = WorkoutOccurrenceOverrideStore.dateKey(for: date, calendar: calendar)
        let movedID = moves?.dayID(for: program.id, dateKey: dateKey)
            ?? coach?.workout(on: date, calendar: calendar)?.adjusts
            ?? weekPlans?.scheduledDayID(for: program.id, on: date, calendar: calendar)
        if let movedID, let moved = program.day(id: movedID) { return moved }
        return program.day(
            forWeekday: calendar.component(.weekday, from: date),
            weekIndex: weekIndex(of: date, calendar: calendar, store: store)
        )
    }

    /// Whether the sessions of `date` and `other` can trade places: two
    /// different dates of the same Monday-first week.
    public static func canSwapScheduledDays(_ date: Date, _ other: Date, calendar: Calendar = .mondayFirst) -> Bool {
        !calendar.isDate(date, inSameDayAs: other)
            && date.mondayWeekStart(using: calendar) == other.mondayWeekStart(using: calendar)
    }

    /// Trades the sessions of two dates of one week ("do Friday's today,
    /// today's on Friday"). Swapping back restores the program's own week.
    /// A plan only: nothing is logged or counted because of it.
    @discardableResult
    public static func swapScheduledDays(
        _ date: Date,
        _ other: Date,
        calendar: Calendar = .mondayFirst,
        store: ProgramProgressStore = .shared,
        weekPlans: WeekPlanStore? = .shared,
        moves: WeekScheduleStore = .shared
    ) -> Bool {
        guard canSwapScheduledDays(date, other, calendar: calendar),
              let program = activeProgram(store: store),
              let first = scheduledDay(on: date, calendar: calendar, store: store, weekPlans: weekPlans, moves: moves, coach: nil),
              let second = scheduledDay(on: other, calendar: calendar, store: store, weekPlans: weekPlans, moves: moves, coach: nil)
        else { return false }
        // A move that lands a date back on what it would offer anyway is
        // cleared, not stored.
        func change(_ target: Date, to dayID: String) -> String? {
            scheduledDay(on: target, calendar: calendar, store: store, weekPlans: weekPlans, moves: nil, coach: nil)?.id == dayID
                ? nil : dayID
        }
        let key: (Date) -> String = { WorkoutOccurrenceOverrideStore.dateKey(for: $0, calendar: calendar) }
        moves.set(
            [key(date): change(date, to: second.id), key(other): change(other, to: first.id)],
            for: program.id,
            oldestKeptDateKey: key(date.mondayWeekStart(using: calendar))
        )
        return true
    }

    /// The day to OFFER for a visit on `date`. For a program with a
    /// visit order, a scheduled strength day is replaced by the day the
    /// visit-order rule picks from what was performed this week; every
    /// other scheduled day (mobility, the ride) is offered as scheduled.
    /// A date the program plans a substitute for offers that substitute
    /// (`ProgramDefinition.dateOverrides`) whatever the weekday's goal.
    public static func offeredDay(
        on date: Date,
        ledger: ExposureLedger,
        calendar: Calendar = .mondayFirst,
        store: ProgramProgressStore = .shared,
        weekPlans: WeekPlanStore? = .shared,
        moves: WeekScheduleStore? = .shared,
        coach: CoachWorkoutStore? = .shared
    ) -> DayPlan? {
        guard let program = activeProgram(store: store),
              let scheduled = scheduledDay(on: date, calendar: calendar, store: store, weekPlans: weekPlans, moves: moves, coach: coach)
        else { return nil }
        // A day the coach adjusts is that date's session, whatever the
        // visit order would pick.
        if coachWorkout(on: date, calendar: calendar, store: store, moves: moves, coach: coach)?.adjusts != nil {
            return scheduled
        }
        return program.offeredDay(scheduled: scheduled, ledger: ledger, asOf: date, calendar: calendar)
    }

    /// The visit-order offer and pick list for a visit on `date`; `nil`
    /// when the active program has no visit order or the weekday's goal
    /// is not one of its strength days — and no substitute is planned for
    /// the date, which always makes an offer (the substitute first, the
    /// regular sessions still listed).
    public static func visitOffer(
        on date: Date,
        ledger: ExposureLedger,
        calendar: Calendar = .mondayFirst,
        store: ProgramProgressStore = .shared,
        weekPlans: WeekPlanStore? = .shared,
        moves: WeekScheduleStore? = .shared,
        coach: CoachWorkoutStore? = .shared
    ) -> VisitOffer? {
        guard let program = activeProgram(store: store),
              let scheduled = scheduledDay(on: date, calendar: calendar, store: store, weekPlans: weekPlans, moves: moves, coach: coach)
        else { return nil }
        // Like a planned substitute, a coach workout is the plan for its
        // date, not one choice among several.
        if let workout = coachWorkout(on: date, calendar: calendar, store: store, moves: moves, coach: coach),
           let dayID = workout.adjusts ?? (workout.isReplacement ? workout.dayID : nil) {
            let performed = ledger.performedSessions(inWeekOf: date, programID: program.id)
            return VisitOffer.coach(dayID: dayID, performedThisWeek: performed)
        }
        return program.visitOffer(scheduled: scheduled, ledger: ledger, asOf: date, calendar: calendar)
    }

    /// Why `date` is a day off in the active program's plan for that
    /// week ("Flying"), or `nil` on an ordinary day. A plan, not a record:
    /// it only changes what the app offers.
    public static func dayOffReason(
        on date: Date,
        calendar: Calendar = .mondayFirst,
        store: ProgramProgressStore = .shared,
        weekPlans: WeekPlanStore? = .shared,
        moves: WeekScheduleStore? = .shared,
        coach: CoachWorkoutStore? = .shared
    ) -> String? {
        guard let program = activeProgram(store: store),
              // A coach workout for the date wins over a day off.
              coachWorkout(on: date, calendar: calendar, store: store, moves: moves, coach: coach) == nil
        else { return nil }
        return weekPlans?.dayOffReason(for: program.id, on: date, calendar: calendar)
    }

    // MARK: - What the day contains

    /// THE resolution path: one day of `program`, as it runs on `date`.
    /// Program rotation first, then the week plan covering that date, then
    /// the coach workout if it adjusts this day. The athlete's dated
    /// override is applied by the callers that take one, on top of this.
    private static func resolve(
        _ day: DayPlan,
        in program: ProgramDefinition,
        on date: Date,
        calendar: Calendar,
        store: ProgramProgressStore,
        weekPlans: WeekPlanStore?,
        coach: CoachWorkout?,
        gyms: GymStore = .shared
    ) -> SessionPlan {
        let weekPlan = weekPlans?.plan(for: program.id, on: date, calendar: calendar)
        var position = clock(store: store).position(on: date, calendar: calendar)
        if weekPlan?.isCheckpoint(dayID: day.id) == true {
            position.isTestWeek = true
        }
        var plan = day.plan(
            at: position,
            rotationOffsets: rotationOffsets(store: store),
            scheduledOccurrenceIndex: program.scheduledOccurrenceIndex(
                ofDay: day.id,
                beforeWeek: weekIndex(of: date, calendar: calendar, store: store),
                weekday: calendar.component(.weekday, from: date)
            )
        )
        plan.programID = program.id
        plan.programContentVersion = program.contentHash
        plan.programVersion = program.version.description
        // A planned date substitute resolves already labelled with the day
        // it stands in for, so every path that starts it (Home's offer,
        // the visit picker) records the same fact.
        if let override = program.dateOverride(on: date, calendar: calendar), override.dayID == day.id {
            plan.standsInForDayID = override.replacesDayID
            plan.standsInForDayName = program.day(id: override.replacesDayID)?.name
        }
        if let weekPlan {
            plan = plan.applying(
                weekPlan,
                day: day,
                includingNotes: weekPlan.weekStart == WeekPlan.weekStartText(containing: date, calendar: calendar)
            )
        }
        if let coach, coach.adjusts == day.id {
            // Somewhere else: the slots the coach left alone move to what
            // can be done there.
            if let gym = coach.gym.flatMap({ gyms.gym(id: $0) }) {
                plan = plan.adapted(to: gym, day: day)
            }
            plan = coach.apply(to: plan)
        }
        return plan
    }

    /// Any day of the active program, resolved as it would run on `date`
    /// — the entry point for a session that is not the weekday's
    /// scheduled one (chosen by visit order, or picked by hand). `nil`
    /// when the active program has no such day.
    public static func plan(
        dayID: String,
        on date: Date,
        calendar: Calendar = .mondayFirst,
        store: ProgramProgressStore = .shared,
        weekPlans: WeekPlanStore? = .shared,
        overrides: WorkoutOccurrenceOverrideStore? = nil,
        moves: WeekScheduleStore? = .shared,
        coach: CoachWorkoutStore? = .shared
    ) -> SessionPlan? {
        guard let program = activeProgram(store: store) else { return nil }
        let workout = coachWorkout(on: date, calendar: calendar, store: store, moves: moves, coach: coach)
        // A replacement's own day ID names it on any date.
        if dayID.hasPrefix(CoachWorkout.dayIDPrefix),
           let replacement = coach?.workout(id: String(dayID.dropFirst(CoachWorkout.dayIDPrefix.count))),
           replacement.isReplacement {
            return plan(for: replacement, on: date, calendar: calendar, store: store, weekPlans: weekPlans, overrides: overrides)
        }
        guard let day = program.day(id: dayID) else { return nil }
        let resolved = resolve(day, in: program, on: date, calendar: calendar, store: store, weekPlans: weekPlans, coach: workout)
        guard let occurrence = overrides?.occurrence(for: date) else { return resolved }
        return resolved.applying(occurrence, day: day)
    }

    /// The scheduled day's resolved `SessionPlan` for `date`, at that
    /// date's own `ProgramClock` position — so a lifter checking Tuesday
    /// on a Monday still sees Tuesday's own wave-appropriate variant, not
    /// today's. Every weekday maps to a day of the weekly plan (content
    /// import requires it), so this never comes back empty.
    public static func plan(
        on date: Date,
        calendar: Calendar = .mondayFirst,
        store: ProgramProgressStore = .shared,
        weekPlans: WeekPlanStore? = .shared,
        overrides: WorkoutOccurrenceOverrideStore? = nil,
        moves: WeekScheduleStore? = .shared,
        coach: CoachWorkoutStore? = .shared
    ) -> SessionPlan {
        let resolved = rotationPlan(on: date, calendar: calendar, store: store, weekPlans: weekPlans, moves: moves, coach: coach)
        guard let occurrence = overrides?.occurrence(for: date) else { return resolved }
        let day = activeProgram(store: store)?.day(id: resolved.dayID)
        return resolved.applying(occurrence, day: day)
    }

    /// Today's primary workout plus every unscheduled support template
    /// from the same program, grouped by that template's data-authored
    /// purpose. Adding a new support section is a program JSON edit, not
    /// a new API.
    ///
    /// The primary is the weekday's scheduled day — or, when `ledger` is
    /// supplied and the program has a visit order, the day that rule
    /// offers for this visit (`offeredDay`).
    public static func todayPlans(
        on date: Date,
        ledger: ExposureLedger? = nil,
        calendar: Calendar = .mondayFirst,
        store: ProgramProgressStore = .shared,
        weekPlans: WeekPlanStore? = .shared,
        overrides: WorkoutOccurrenceOverrideStore? = nil,
        moves: WeekScheduleStore? = .shared,
        coach: CoachWorkoutStore? = .shared
    ) -> TodayPlans {
        let workout = coachWorkout(on: date, calendar: calendar, store: store, moves: moves, coach: coach)
        let coached = workout.flatMap { workout in
            (workout.adjusts ?? (workout.isReplacement ? workout.dayID : nil)).flatMap {
                plan(dayID: $0, on: date, calendar: calendar, store: store, weekPlans: weekPlans, overrides: overrides, moves: moves, coach: coach)
            }
        }
        let offered = ledger
            .flatMap { offeredDay(on: date, ledger: $0, calendar: calendar, store: store, weekPlans: weekPlans, moves: moves, coach: coach) }
            .flatMap { plan(dayID: $0.id, on: date, calendar: calendar, store: store, weekPlans: weekPlans, overrides: overrides, moves: moves, coach: coach) }
        // A date override needs no log to be today's plan: a caller with
        // no ledger (the Session tab) shows it too.
        let overridden = activeProgram(store: store)?.dateOverride(on: date, calendar: calendar)
            .flatMap { plan(dayID: $0.dayID, on: date, calendar: calendar, store: store, weekPlans: weekPlans, overrides: overrides, moves: moves, coach: coach) }
        let primary = coached ?? offered ?? overridden
            ?? plan(on: date, calendar: calendar, store: store, weekPlans: weekPlans, overrides: overrides, moves: moves, coach: coach)
        guard let program = activeProgram(store: store) else {
            return TodayPlans(primary: primary, optionalByPurpose: [:])
        }
        let weekday = calendar.component(.weekday, from: date)
        let optionalPlans = program.days
            .filter { $0.purpose != DayPlan.primaryPurpose }
            .filter { day in
                day.availableWeekdays?.contains(weekday) ?? true
            }
            .map { resolve($0, in: program, on: date, calendar: calendar, store: store, weekPlans: weekPlans, coach: workout) }
        return TodayPlans(
            primary: primary,
            optionalByPurpose: Dictionary(grouping: optionalPlans, by: \.purpose)
        )
    }

    /// The two-minute break for `date`: the program's log-chosen break day
    /// (`MovementBreak.day`) with its slot set to the hold for the region
    /// with the fewest logged seconds this week. `nil` when the active
    /// program has no such day.
    ///
    /// The choice is the log's, so no week plan or occurrence override
    /// applies to it.
    public static func movementBreakPlan(
        on date: Date,
        ledger: ExposureLedger,
        calendar: Calendar = .mondayFirst,
        store: ProgramProgressStore = .shared
    ) -> SessionPlan? {
        guard let program = activeProgram(store: store),
              let day = MovementBreak.day(in: program),
              let slot = day.slots.first,
              let choice = ledger.movementBreakChoice(on: date, pool: MovementBreak.pool(of: day))
        else { return nil }
        return resolve(day, in: program, on: date, calendar: calendar, store: store, weekPlans: nil, coach: nil)
            .selecting(exerciseID: choice.exerciseID, forSlot: slot.rotation.id, day: day)
    }

    /// The day `movementBreakPlan` resolves, so no list offers it twice.
    public static func movementBreakDayID(store: ProgramProgressStore = .shared) -> String? {
        activeProgram(store: store).flatMap(MovementBreak.day(in:))?.id
    }

    /// The program's own resolution of the scheduled day for `date`,
    /// ignoring any saved occurrence override — the baseline the
    /// configure screen diffs the athlete's picks against. Diffing
    /// against an already-overridden resolution would re-encode prior
    /// picks as fresh ones.
    public static func rotationPlan(
        on date: Date,
        calendar: Calendar = .mondayFirst,
        store: ProgramProgressStore = .shared,
        weekPlans: WeekPlanStore? = .shared,
        moves: WeekScheduleStore? = .shared,
        coach: CoachWorkoutStore? = .shared
    ) -> SessionPlan {
        let workout = coachWorkout(on: date, calendar: calendar, store: store, moves: moves, coach: coach)
        if let workout, workout.isReplacement, let program = activeProgram(store: store) {
            return workout.sessionPlan(program: program, position: clock(store: store).position(on: date, calendar: calendar))
        }
        guard let program = activeProgram(store: store),
              let day = scheduledDay(on: date, calendar: calendar, store: store, weekPlans: weekPlans, moves: moves, coach: coach)
        else {
            // The program has not arrived; screens say so instead.
            return SessionPlan.none
        }
        return resolve(day, in: program, on: date, calendar: calendar, store: store, weekPlans: weekPlans, coach: workout)
    }

    /// The first calendar day on/after `referenceDate` that the weekly
    /// schedule maps to `dayID` — the dated occurrence a day-of-week
    /// surface (a detail screen reached by id, not by date) means when it
    /// offers "configure this day". Nil for days outside the weekly
    /// schedule, which have no dated occurrences to configure.
    public static func nextOccurrence(of dayID: String, onOrAfter referenceDate: Date, calendar: Calendar = .mondayFirst, store: ProgramProgressStore = .shared) -> Date? {
        let start = calendar.startOfDay(for: referenceDate)
        // Four weeks covers any week-cycled assignment shipped so far.
        return (0..<28).lazy
            .compactMap { calendar.date(byAdding: .day, value: $0, to: start) }
            .first { scheduledDay(on: $0, calendar: calendar, store: store, coach: nil)?.id == dayID }
    }

    /// Resolves a day by its `id` against *today's* position — used by
    /// pillar/overview chips that just want "the current pick for this
    /// day", not a specific occurrence.
    public static func resolvedPlan(
        id: String,
        referenceDate: Date? = nil,
        store: ProgramProgressStore = .shared,
        weekPlans: WeekPlanStore? = .shared,
        coach: CoachWorkoutStore? = .shared
    ) -> SessionPlan? {
        plan(dayID: id, on: referenceDate ?? SystemClock().now(), store: store, weekPlans: weekPlans, coach: coach)
    }

    /// The next `count` calendar days starting `referenceDate`, each
    /// resolved through `ProgramClock` *at its own date* — a list that
    /// spans a wave boundary shows the wave-appropriate variant for every
    /// occurrence instead of freezing everything at "today"'s wave.
    public static func upcomingScheduledWorkouts(
        referenceDate: Date? = nil,
        count: Int = 4,
        calendar: Calendar = .mondayFirst,
        store: ProgramProgressStore = .shared,
        weekPlans: WeekPlanStore? = .shared,
        overrides: WorkoutOccurrenceOverrideStore = .shared,
        coach: CoachWorkoutStore? = .shared
    ) -> [ScheduledWorkoutOccurrence] {
        guard count > 0, activeProgram(store: store) != nil else { return [] }
        let resolvedReferenceDate = referenceDate ?? SystemClock().now()
        let startOfReferenceDay = calendar.startOfDay(for: resolvedReferenceDate)

        return (0..<count).compactMap { offset -> ScheduledWorkoutOccurrence? in
            guard let date = calendar.date(byAdding: .day, value: offset, to: startOfReferenceDay) else { return nil }
            return ScheduledWorkoutOccurrence(
                date: date,
                plan: plan(on: date, calendar: calendar, store: store, weekPlans: weekPlans, overrides: overrides, coach: coach),
                dayOffReason: dayOffReason(on: date, calendar: calendar, store: store, weekPlans: weekPlans, coach: coach)
            )
        }
    }

    /// The Program-tab narrative, from the active program's file.
    public static var current: Program {
        guard let program = activeProgram() else {
            return Program(
                name: "Program",
                subtitle: "",
                strengthProgramName: "Strength",
                strengthProgression: strengthProgression,
                pillars: []
            )
        }
        let filePillars: [ProgramPillar] = program.pillars.map { pillar in
            ProgramPillar(
                category: WorkoutCategory(fileValue: pillar.category) ?? .strength,
                name: pillar.name,
                weeklyTarget: pillar.weeklyTarget,
                focus: pillar.focus,
                workoutIDs: pillar.dayIds
            )
        }
        return Program(
            name: program.name,
            subtitle: program.subtitle ?? "",
            strengthProgramName: filePillars.first(where: { $0.category == .strength })?.name ?? program.name,
            strengthProgression: program.progression.map {
                ProgramProgression(name: $0.name, summary: $0.summary, rules: $0.rules)
            } ?? ProgramProgression(name: "Double Progression", summary: "Earn reps first, then add load.", rules: []),
            pillars: filePillars
        )
    }
}
