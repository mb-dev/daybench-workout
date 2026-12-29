import XCTest
@testable import WorkoutCore

/// The weekly-plan overlay: validation is all-or-nothing, application
/// touches only the slots it names, and the app keeps the last installed
/// plan when the planner has not run.
final class WeekPlanTests: XCTestCase {
    private let calendar = Calendar.mondayFirst
    private let programID = ProgramLibrary.planID

    private func date(_ year: Int, _ month: Int, _ day: Int) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: 12))!
    }

    private func isolatedStore(start: Date) -> ProgramProgressStore {
        let store = ProgramProgressStore(backing: InMemoryProgramProgressBacking())
        store.activePlanID = programID
        store.setStartDate(start, for: programID)
        return store
    }

    private var program: ProgramDefinition? {
        ContentRegistry.shared.snapshot.program(id: programID)
    }

    private func weekPlan(
        weekStart: String = "2026-11-16",
        slots: [String: WeekPlan.SlotAssignment],
        checkpoint: Bool? = nil
    ) -> WeekPlan {
        WeekPlan(
            programID: programID,
            weekStart: weekStart,
            note: "Week note",
            days: ["wednesday": WeekPlan.DayAssignment(slots: slots, checkpoint: checkpoint)]
        )
    }

    // MARK: - Validation

    func testValidPlanPasses() throws {
        try weekPlan(slots: ["wed-a3": .init(exerciseID: "keiser-rack-rdl", reps: "8-10")])
            .validate(against: program)
    }

    func testValidationRejectsEachProblem() {
        func error(_ plan: WeekPlan, program: ProgramDefinition? = nil) -> WeekPlan.ValidationError? {
            do {
                try plan.validate(against: program ?? self.program)
                return nil
            } catch {
                return error as? WeekPlan.ValidationError
            }
        }
        XCTAssertEqual(
            error(weekPlan(weekStart: "2026-11-17", slots: [:])),
            .weekStartNotAMonday("2026-11-17")
        )
        XCTAssertEqual(error(weekPlan(weekStart: "next monday", slots: [:])), .weekStartNotAMonday("next monday"))
        XCTAssertEqual(
            error(weekPlan(slots: ["nope": .init(reps: "5")])),
            .unknownSlot(day: "wednesday", slot: "nope")
        )
        XCTAssertEqual(
            error(weekPlan(slots: ["wed-a3": .init(exerciseID: "bb-landmine-squat")])),
            .exerciseNotInSlotPool(day: "wednesday", slot: "wed-a3", exercise: "bb-landmine-squat")
        )
        XCTAssertEqual(
            error(weekPlan(slots: ["wed-a3": .init(reps: "10-8")])),
            .malformedReps(day: "wednesday", slot: "wed-a3", reps: "10-8")
        )
        var wrongProgram = weekPlan(slots: [:])
        wrongProgram.programID = "not-installed"
        XCTAssertEqual(error(wrongProgram), .unknownProgram("not-installed"))
        var wrongDay = weekPlan(slots: [:])
        wrongDay.days = ["someday": .init()]
        XCTAssertEqual(error(wrongDay), .unknownDay("someday"))
        var wrongKind = weekPlan(slots: [:])
        wrongKind.kind = "program"
        XCTAssertEqual(error(wrongKind), .wrongKind("program"))
    }

    func testPlanRoundTripsThroughJSON() throws {
        let plan = weekPlan(slots: ["wed-a3": .init(exerciseID: "keiser-rack-rdl", reps: "8-10", note: "Start light")], checkpoint: true)
        let decoded = try JSONDecoder().decode(WeekPlan.self, from: JSONEncoder().encode(plan))
        XCTAssertEqual(decoded, plan)
        XCTAssertEqual(decoded.id, "\(programID)/2026-11-16")
    }

    // MARK: - Application

    func testWeekPlanSetsExerciseAndRangeOnlyOnNamedSlotsAndStampsThePlan() throws {
        let store = isolatedStore(start: date(2026, 11, 16))
        let weekPlans = WeekPlanStore(backing: InMemoryWeekPlanBacking())
        let wednesday = date(2026, 11, 18)
        let baseline = ProgramLibrary.plan(on: wednesday, store: store, weekPlans: nil)
        XCTAssertEqual(baseline.dayID, "wednesday")
        XCTAssertEqual(baseline.programID, programID)
        XCTAssertNil(baseline.weekPlanID)

        try weekPlans.install(
            weekPlan(slots: ["wed-a3": .init(exerciseID: "keiser-rack-rdl", reps: "5-7", note: "Start light")]),
            program: program,
            now: date(2026, 11, 15)
        )
        let planned = ProgramLibrary.plan(on: wednesday, store: store, weekPlans: weekPlans)
        XCTAssertEqual(planned.weekPlanID, "\(programID)/2026-11-16")

        let changed = planned.items.filter { $0.slotID == "wed-a3" && $0.role == .work }
        XCTAssertFalse(changed.isEmpty)
        for item in changed {
            XCTAssertEqual(item.exerciseID, "keiser-rack-rdl")
            guard case .effort(let reps, let cue) = item.prescription else { return XCTFail("not an effort item") }
            XCTAssertEqual(reps, 5...7)
            XCTAssertNotEqual(cue, "Start light", "a coach note never replaces the program's cue")
            XCTAssertEqual(planned.coachNote(for: item), "Start light")
        }
        XCTAssertEqual(planned.coachNotes?.week, "Week note")
        // Same item ids and count: the overlay never restructures a day.
        XCTAssertEqual(planned.items.map(\.id), baseline.items.map(\.id))
        // Every other slot is exactly as the program resolved it.
        XCTAssertEqual(
            planned.items.filter { $0.slotID != "wed-a3" },
            baseline.items.filter { $0.slotID != "wed-a3" }
        )
        XCTAssertNil(planned.items.first { $0.slotID != "wed-a3" }.flatMap { planned.coachNote(for: $0) })
        // Another day of the same week is untouched but still stamped.
        let friday = ProgramLibrary.plan(on: date(2026, 11, 20), store: store, weekPlans: weekPlans)
        XCTAssertEqual(friday.weekPlanID, "\(programID)/2026-11-16")
        XCTAssertEqual(
            friday.items,
            ProgramLibrary.plan(on: date(2026, 11, 20), store: store, weekPlans: nil).items
        )
    }

    func testAthletesDatedOverrideStillWinsOverTheWeekPlan() throws {
        let store = isolatedStore(start: date(2026, 11, 16))
        let weekPlans = WeekPlanStore(backing: InMemoryWeekPlanBacking())
        let wednesday = date(2026, 11, 18)
        try weekPlans.install(
            weekPlan(slots: ["wed-a3": .init(exerciseID: "keiser-rack-rdl")]),
            program: program,
            now: date(2026, 11, 15)
        )
        let overrides = WorkoutOccurrenceOverrideStore(
            backing: InMemoryWorkoutOccurrenceOverrideBacking(),
            clock: ManualClock(now: date(2026, 11, 16)),
            planIDProvider: { ProgramLibrary.planID }
        )
        overrides.save(
            WorkoutOccurrenceOverride(slotSelections: ["wed-a3": "synergy-360-pull-through"]),
            for: wednesday
        )
        let plan = ProgramLibrary.plan(on: wednesday, store: store, weekPlans: weekPlans, overrides: overrides)
        XCTAssertEqual(plan.items.first { $0.slotID == "wed-a3" }?.exerciseID, "synergy-360-pull-through")
    }

    func testAnyDayResolvesByIDOnAnyDate() throws {
        let store = isolatedStore(start: date(2026, 11, 16))
        let monday = date(2026, 11, 16)
        let byID = try XCTUnwrap(ProgramLibrary.plan(dayID: "wednesday", on: monday, store: store, weekPlans: nil))
        XCTAssertEqual(byID.dayID, "wednesday")
        XCTAssertEqual(byID.programID, programID)
        XCTAssertEqual(ProgramLibrary.plan(on: monday, store: store, weekPlans: nil).dayID, "monday")
        XCTAssertNil(ProgramLibrary.plan(dayID: "no-such-day", on: monday, store: store, weekPlans: nil))
    }

    func testCheckpointDayResolvesAsATestWeek() throws {
        let store = isolatedStore(start: date(2026, 11, 16))
        let weekPlans = WeekPlanStore(backing: InMemoryWeekPlanBacking())
        try weekPlans.install(weekPlan(slots: [:], checkpoint: true), program: program, now: date(2026, 11, 15))
        XCTAssertTrue(ProgramLibrary.plan(on: date(2026, 11, 18), store: store, weekPlans: weekPlans).isTestWeek)
        XCTAssertFalse(ProgramLibrary.plan(on: date(2026, 11, 20), store: store, weekPlans: weekPlans).isTestWeek)
        XCTAssertFalse(ProgramLibrary.plan(on: date(2026, 11, 18), store: store, weekPlans: nil).isTestWeek)
    }

    // MARK: - Store

    func testStoreKeepsLastWeeksPlanWhenThePlannerHasNotRun() throws {
        let weekPlans = WeekPlanStore(backing: InMemoryWeekPlanBacking())
        XCTAssertNil(weekPlans.plan(for: programID, on: date(2026, 11, 18)))
        try weekPlans.install(weekPlan(weekStart: "2026-11-16", slots: [:]), program: program, now: date(2026, 11, 15))
        XCTAssertNil(weekPlans.plan(for: programID, on: date(2026, 11, 15)), "not before its week")
        XCTAssertEqual(weekPlans.plan(for: programID, on: date(2026, 11, 22))?.weekStart, "2026-11-16")
        XCTAssertEqual(weekPlans.plan(for: programID, on: date(2026, 12, 9))?.weekStart, "2026-11-16", "stale plan keeps applying")
        try weekPlans.install(weekPlan(weekStart: "2026-11-23", slots: [:]), program: program, now: date(2026, 11, 22))
        XCTAssertEqual(weekPlans.plan(for: programID, on: date(2026, 11, 22))?.weekStart, "2026-11-16")
        XCTAssertEqual(weekPlans.plan(for: programID, on: date(2026, 11, 23))?.weekStart, "2026-11-23")
        XCTAssertNil(weekPlans.plan(for: "another-program", on: date(2026, 11, 23)))
    }

    func testStoreRefusesToReplaceAPlanForAWeekThatHasBegun() throws {
        let weekPlans = WeekPlanStore(backing: InMemoryWeekPlanBacking())
        let first = weekPlan(slots: ["wed-a3": .init(reps: "8-10")])
        let second = weekPlan(slots: ["wed-a3": .init(reps: "4-6")])
        // The first plan for a week may arrive late.
        try weekPlans.install(first, program: program, now: date(2026, 11, 17))
        // Re-sending the same plan is a no-op, not an error.
        try weekPlans.install(first, program: program, now: date(2026, 11, 17))
        XCTAssertThrowsError(try weekPlans.install(second, program: program, now: date(2026, 11, 17))) {
            XCTAssertEqual($0 as? WeekPlanStore.InstallError, .weekAlreadyBegun("2026-11-16"))
        }
        XCTAssertEqual(weekPlans.all, [first])
        // Before the week begins it can still be revised.
        let later = WeekPlanStore(backing: InMemoryWeekPlanBacking())
        try later.install(first, program: program, now: date(2026, 11, 14))
        try later.install(second, program: program, now: date(2026, 11, 15))
        XCTAssertEqual(later.all, [second])
    }

    // MARK: - Coach notes and days off

    func testNotesAndDaysOffCanBeRevisedAfterTheWeekBeginsButPicksCannot() throws {
        let weekPlans = WeekPlanStore(backing: InMemoryWeekPlanBacking())
        let first = weekPlan(slots: ["wed-a3": .init(reps: "8-10")])
        XCTAssertTrue(try weekPlans.install(first, program: program, now: date(2026, 11, 17)))

        var revised = first
        revised.note = "Fly Friday; lift Monday and Wednesday"
        revised.daysOff = ["2026-11-20": "Flying"]
        revised.days["wednesday"]?.note = "Keep it short"
        revised.days["wednesday"]?.slots["wed-a3"]?.note = "Same load as last time"
        revised.days["monday"] = WeekPlan.DayAssignment(note: "Note-only day")
        XCTAssertTrue(try weekPlans.install(revised, program: program, now: date(2026, 11, 18)))
        XCTAssertEqual(weekPlans.all, [revised])
        XCTAssertFalse(try weekPlans.install(revised, program: program, now: date(2026, 11, 18)), "same plan: nothing changed")

        var changedPick = revised
        changedPick.days["wednesday"]?.slots["wed-a3"]?.reps = "4-6"
        XCTAssertThrowsError(try weekPlans.install(changedPick, program: program, now: date(2026, 11, 18)))
        XCTAssertEqual(weekPlans.all, [revised])
    }

    func testDayOffBelongsToItsOwnWeekAndNotesDoNotCarryForward() throws {
        let store = isolatedStore(start: date(2026, 11, 16))
        let weekPlans = WeekPlanStore(backing: InMemoryWeekPlanBacking())
        var plan = weekPlan(slots: ["wed-a3": .init(reps: "5-7", note: "Start light")])
        plan.daysOff = ["2026-11-20": "Flying"]
        try weekPlans.install(plan, program: program, now: date(2026, 11, 15))

        XCTAssertEqual(ProgramLibrary.dayOffReason(on: date(2026, 11, 20), store: store, weekPlans: weekPlans), "Flying")
        XCTAssertNil(ProgramLibrary.dayOffReason(on: date(2026, 11, 19), store: store, weekPlans: weekPlans))
        XCTAssertNil(ProgramLibrary.dayOffReason(on: date(2026, 11, 27), store: store, weekPlans: weekPlans), "next Friday is an ordinary day")
        let upcoming = ProgramLibrary.upcomingScheduledWorkouts(
            referenceDate: date(2026, 11, 19), count: 2, store: store, weekPlans: weekPlans,
            overrides: WorkoutOccurrenceOverrideStore(backing: InMemoryWorkoutOccurrenceOverrideBacking())
        )
        XCTAssertEqual(upcoming.map(\.dayOffReason), [nil, "Flying"])
        // A day off hides nothing from the plan itself: the day still resolves.
        XCTAssertEqual(upcoming[1].plan.dayID, "friday")

        // The following week has no plan: the range pick still applies, the note does not.
        let nextWednesday = ProgramLibrary.plan(on: date(2026, 11, 25), store: store, weekPlans: weekPlans)
        let item = try XCTUnwrap(nextWednesday.items.first { $0.slotID == "wed-a3" && $0.role == .work })
        guard case .effort(let reps, _) = item.prescription else { return XCTFail("not an effort item") }
        XCTAssertEqual(reps, 5...7)
        XCTAssertNil(nextWednesday.coachNotes)
    }

    func testDayOffMustBeADateInsideTheWeek() {
        for bad in ["2026-11-23", "2026-11-15", "friday", "2026-11-31"] {
            var plan = weekPlan(slots: [:])
            plan.daysOff = [bad: "Flying"]
            XCTAssertThrowsError(try plan.validate(against: program), bad) {
                XCTAssertEqual($0 as? WeekPlan.ValidationError, .dayOffOutsideWeek(bad))
            }
        }
    }

    func testPlanWithOnlyNotesAndDaysOffDecodesFromHandWrittenJSON() throws {
        let json = """
        {"kind": "week-plan", "schemaVersion": 1, "programID": "\(programID)", "weekStart": "2026-11-16",
         "note": "Travel week", "daysOff": {"2026-11-20": "Flying"},
         "days": {"wednesday": {"note": "Short one", "slots": {"wed-a3": {"note": "Go lighter"}}}}}
        """
        let plan = try JSONDecoder().decode(WeekPlan.self, from: Data(json.utf8))
        try plan.validate(against: program)
        XCTAssertEqual(plan.days["wednesday"]?.slots["wed-a3"]?.note, "Go lighter")
        XCTAssertEqual(plan.daysOff, ["2026-11-20": "Flying"])
    }

    func testInvalidPlanInstallsNothing() {
        let weekPlans = WeekPlanStore(backing: InMemoryWeekPlanBacking())
        XCTAssertThrowsError(try weekPlans.install(
            weekPlan(slots: ["nope": .init(reps: "5")]),
            program: program,
            now: date(2026, 11, 15)
        ))
        XCTAssertTrue(weekPlans.all.isEmpty)
    }

    func testStoreKeepsABoundedHistoryPerProgram() throws {
        let weekPlans = WeekPlanStore(backing: InMemoryWeekPlanBacking())
        var monday = date(2026, 1, 5)
        for _ in 0..<15 {
            try weekPlans.install(
                weekPlan(weekStart: WeekPlan.weekStartText(containing: monday), slots: [:]),
                program: program,
                now: date(2025, 12, 1)
            )
            monday = calendar.date(byAdding: .day, value: 7, to: monday)!
        }
        XCTAssertEqual(weekPlans.all.count, WeekPlanStore.retainedWeeksPerProgram + 1)
        XCTAssertEqual(weekPlans.all.last?.weekStart, "2026-04-13")
    }

    // MARK: - Coach-suggested load

    private func v3Plan(_ slots: [String: WeekPlan.SlotAssignment]) -> WeekPlan {
        WeekPlan(
            programID: "practice-visits",
            weekStart: "2026-12-14",
            days: ["wednesday": WeekPlan.DayAssignment(slots: slots)]
        )
    }

    private var v3Program: ProgramDefinition? {
        ContentRegistry.shared.snapshot.program(id: "practice-visits")
    }

    func testSuggestedLoadMustUseAFieldTheSlotsExerciseHas() throws {
        func error(_ plan: WeekPlan) -> WeekPlan.ValidationError? {
            do { try plan.validate(against: v3Program); return nil } catch { return error as? WeekPlan.ValidationError }
        }
        // Pull-up takes assistance or added weight; the Keiser press takes air.
        XCTAssertNil(error(v3Plan(["pv-c-pull": .init(load: .init(field: "assistance", value: 70, unit: .lbs))])))
        XCTAssertNil(error(v3Plan(["pv-c-pull": .init(load: .init(field: "added", value: 10, unit: .lbs))])))
        XCTAssertNil(error(v3Plan(["pv-c-press": .init(load: .init(field: "air", value: 30, unit: .lbs))])))
        XCTAssertNil(error(v3Plan(["pv-c-legs": .init(load: .init(field: "total", value: 208, unit: .lbs))])))

        XCTAssertEqual(
            error(v3Plan(["pv-c-press": .init(load: .init(field: "assistance", value: 30, unit: .lbs))])),
            .loadFieldNotOnExercise(day: "wednesday", slot: "pv-c-press", field: "assistance")
        )
        XCTAssertEqual(
            error(v3Plan(["pv-c-pull": .init(load: .init(field: "air", value: 30, unit: .lbs))])),
            .loadFieldNotOnExercise(day: "wednesday", slot: "pv-c-pull", field: "air")
        )
        XCTAssertEqual(
            error(v3Plan(["pv-c-pull": .init(load: .init(field: "pounds", value: 30, unit: .lbs))])),
            .unknownLoadField(day: "wednesday", slot: "pv-c-pull", field: "pounds")
        )
        XCTAssertEqual(
            error(v3Plan(["pv-c-pull": .init(load: .init(field: "assistance", value: 0, unit: .lbs))])),
            .loadNotPositive(day: "wednesday", slot: "pv-c-pull")
        )
    }

    func testSuggestedLoadDecodesFromHandWrittenJSONAndRoundTrips() throws {
        let json = """
        {"kind":"week-plan","schemaVersion":1,"programID":"practice-visits","weekStart":"2026-12-14",
         "days":{"wednesday":{"slots":{"pv-c-pull":{"load":{"field":"assistance","value":70,"unit":"lbs"}}}}}}
        """
        let plan = try JSONDecoder().decode(WeekPlan.self, from: Data(json.utf8))
        try plan.validate(against: v3Program)
        let load = try XCTUnwrap(plan.days["wednesday"]?.slots["pv-c-pull"]?.load)
        XCTAssertEqual(load, WeekPlan.SuggestedLoad(field: "assistance", value: 70, unit: .lbs))
        XCTAssertEqual(load.loadFieldID, LoggedSetField.assistanceLoadID)
        XCTAssertEqual(try JSONDecoder().decode(WeekPlan.self, from: JSONEncoder().encode(plan)), plan)
    }

    func testSuggestedLoadIsNotAFrozenPick() {
        // Like a note, it may be revised once the week has begun.
        let with = v3Plan(["pv-c-pull": .init(reps: "4-6", load: .init(field: "assistance", value: 70, unit: .lbs))])
        let without = v3Plan(["pv-c-pull": .init(reps: "4-6")])
        XCTAssertEqual(with.picksOnly, without.picksOnly)
    }
}
