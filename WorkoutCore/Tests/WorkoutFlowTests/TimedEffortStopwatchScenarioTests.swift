import XCTest
@testable import WorkoutFlow
@testable import WorkoutCore

/// Duration-effort stations (Suitcase Carry, Dead Hang — any station with
/// `effortUnit == .seconds`) are entered with a stopwatch (▶/■), not a
/// keypad-first pill. These tests drive that stopwatch entirely through
/// the injected `ManualClock` — never a real wall-clock wait — proving
/// the mechanism is deterministic end to end through
/// `ScenarioDriver.performTimedEffort`.
final class TimedEffortStopwatchScenarioTests: XCTestCase {
    private var utcCalendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        calendar.firstWeekday = 2
        return calendar
    }

    private func date(year: Int, month: Int, day: Int) -> Date {
        utcCalendar.date(from: DateComponents(year: year, month: month, day: day))!
    }

    /// Monday's Suitcase Carry slot (A5, wave 1) is the known
    /// duration-effort station in the catalog's default rotation.
    @MainActor
    private func startMondayAtCarryItem(_ driver: ScenarioDriver) -> PlannedItem {
        XCTAssertTrue(driver.startTodaysWorkout())
        // The loaded carry is one of the slot's choices, not its first.
        let slot = driver.currentSession().stationItems.firstIndex { $0.slotID == "mon-a5" }!
        driver.swapExercise(slot: slot, to: "suitcase-hold-carry")
        let items = driver.currentSession().stationItems
        guard let item = items.first(where: { driver.engine.isStopwatchItem($0) }) else {
            fatalError("expected a duration-effort item in Monday's giant set")
        }
        return item
    }

    @MainActor
    func testStopwatchAdvancesOnlyByManualClockNeverWallTime() throws {
        let start = date(year: 2026, month: 1, day: 5) // Monday
        let driver = ScenarioDriver(anchorDate: start, calendar: utcCalendar)
        let carryItem = startMondayAtCarryItem(driver)

        XCTAssertNil(driver.engine.runningStopwatchItemID)

        driver.engine.startStopwatch(for: carryItem)
        XCTAssertEqual(driver.engine.runningStopwatchItemID, carryItem.id)

        // Advancing the manual clock, not sleeping, is what moves the
        // stopwatch — a real-time wait of zero seconds here proves it.
        driver.advance(days: 0)
        driver.clock.advance(by: 35)

        driver.engine.stopStopwatch()
        XCTAssertEqual(driver.engine.entry(for: carryItem.id).leftEffort, 35, "the first stop banks the left hand")
        // The carry is one hand at a time: the second run is the right.
        driver.engine.startStopwatch(for: carryItem)
        driver.clock.advance(by: 38)
        driver.engine.stopStopwatch()

        XCTAssertNil(driver.engine.runningStopwatchItemID, "stopwatch clears once stopped")
        let entry = driver.engine.entry(for: carryItem.id)
        XCTAssertEqual(entry.effort, 35, accuracy: 0.01)
        XCTAssertEqual(entry.status, .pending, "a first-exposure loaded carry still needs its load")
    }

    @MainActor
    func testPerformTimedEffortDriverConvenienceLogsExactSeconds() throws {
        let start = date(year: 2026, month: 1, day: 5)
        let driver = ScenarioDriver(anchorDate: start, calendar: utcCalendar)
        let carryItem = startMondayAtCarryItem(driver)
        let index = driver.currentSession().stationItems.firstIndex { $0.id == carryItem.id }!

        driver.performTimedEffort(slot: index, seconds: 42)

        let entry = driver.engine.entry(for: carryItem.id)
        XCTAssertEqual(entry.effort, 42, accuracy: 0.01)
        XCTAssertEqual(entry.status, .pending)
        XCTAssertFalse(driver.engine.isReadyToPersist(carryItem), "a loaded carry cannot persist without a real load")

        driver.engine.setLoad(70, field: LoggedSetField.totalLoadID, for: carryItem.id)
        driver.engine.confirmEntry(for: carryItem)
        XCTAssertTrue(driver.engine.isReadyToPersist(carryItem))
    }

    @MainActor
    func testStartingANewStopwatchAbandonsThePriorOneUnlogged() throws {
        let start = date(year: 2026, month: 1, day: 5)
        let driver = ScenarioDriver(anchorDate: start, calendar: utcCalendar)
        let carryItem = startMondayAtCarryItem(driver)

        driver.engine.startStopwatch(for: carryItem)
        driver.clock.advance(by: 10)

        // Re-starting (e.g. the athlete restarts a bad rep) abandons the
        // first 10s without logging them.
        driver.engine.startStopwatch(for: carryItem)
        driver.clock.advance(by: 20)
        driver.engine.stopStopwatch()

        XCTAssertEqual(driver.engine.entry(for: carryItem.id).leftEffort, 20)
    }

    @MainActor
    func testConfirmTargetStillWorksWithoutEverStartingTheStopwatch() throws {
        // Layer 1 (✓ confirms the target as-is) must still work for
        // someone who never starts the timer. Needs real history first —
        // day one of a fresh program has no computed target to confirm at
        // all (the same first-exposure fallback every other slot hits).
        let start = date(year: 2026, month: 1, day: 5)
        let driver = ScenarioDriver(anchorDate: start, calendar: utcCalendar)
        let firstCarryItem = startMondayAtCarryItem(driver)
        let firstCarryIndex = driver.currentSession().stationItems.firstIndex { $0.id == firstCarryItem.id }!
        driver.engine.setLoad(70, field: LoggedSetField.totalLoadID, for: firstCarryItem.id)
        driver.performTimedEffort(slot: firstCarryIndex, seconds: 30)
        for index in driver.currentSession().stationItems.indices where index != firstCarryIndex {
            driver.confirmTarget(slot: index)
        }
        driveCurrentWorkoutToCompletion(driver)
        XCTAssertTrue(driver.endSession())

        let nextMonday = utcCalendar.date(byAdding: .day, value: 7, to: start)!
        driver.setClock(to: nextMonday)
        let carryItem = startMondayAtCarryItem(driver)
        let carryIndex = driver.currentSession().stationItems.firstIndex { $0.id == carryItem.id }!

        driver.confirmTarget(slot: carryIndex)

        let entry = driver.engine.entry(for: carryItem.id)
        XCTAssertEqual(entry.status, .confirmed)
        XCTAssertGreaterThan(entry.effort, 0)
    }

    /// The catalog content-clarity fix: the carry's guidance text must
    /// read in seconds, matching its `effortUnit`, not "30-40 m."
    @MainActor
    func testCarryGuidanceTextUnitsMatchItsEffortUnit() throws {
        let start = date(year: 2026, month: 1, day: 5)
        let driver = ScenarioDriver(anchorDate: start, calendar: utcCalendar)
        let carryItem = startMondayAtCarryItem(driver)
        let exercise = try XCTUnwrap(driver.engine.exercise(for: carryItem))

        XCTAssertEqual(exercise.effortUnit, .seconds)
        let plan = try XCTUnwrap(driver.engine.plan)
        let target = try XCTUnwrap(plan.targetText(for: carryItem, unit: exercise.effortUnit))
        XCTAssertTrue(target.hasSuffix("20-35 sec"), "the slot target (\(target)) must read in seconds")
    }

    // MARK: - the per-side stopwatch case (Copenhagen Plank)

    /// Copenhagen Plank ("8-15 sec/side", bodyweight) carries no separate
    /// side-tracking of its own (no `ExerciseSide`/alternating machinery
    /// — that only exists on the tempo-circuit path); it's a plain
    /// `effortUnit == .seconds` item exactly like Suitcase Carry, which
    /// already prescribes "switch hands... to cover both sides" within
    /// ONE continuous stopwatch run (see
    /// `testStartingANewStopwatchAbandonsThePriorOneUnlogged` above — an
    /// explicit, already-tested design choice that a second start
    /// abandons the first rather than accumulating it). So "runs one
    /// side per pass" here means: the athlete holds the LEFT side, flips
    /// to the RIGHT side, and keeps the SAME stopwatch running the whole
    /// time — one ▶/■ control per round, consistent with every other
    /// duration-effort item. This proves Copenhagen Plank resolves into
    /// that identical mechanism (stopwatch item, one logged duration
    /// spanning the prescribed both-sides effort) rather than silently
    /// falling back to a keypad-first reps entry.
    @MainActor
    func testCopenhagenPlankRunsTheStopwatchOncePerSide() throws {
        let item = PlannedItem(
            id: "test-copenhagen",
            round: 1,
            role: .work,
            slotID: "test-slot",
            exerciseID: "copenhagen-plank",
            exerciseName: "Copenhagen Plank",
            prescription: .effort(reps: 1...1, note: nil),
            swapPool: ["copenhagen-plank"]
        )
        let plan = SessionPlan(
            dayID: "test-copenhagen-plank",
            dayName: "Test Copenhagen Plank",
            category: .strength,
            wave: 1,
            isTestWeek: false,
            roundStyle: .stations,
            items: [item]
        )
        let clock = ManualClock(now: date(year: 2026, month: 1, day: 5))
        let engine = SessionEngine(
            clock: clock,
            programStore: ProgramProgressStore(backing: InMemoryProgramProgressBacking(), clock: clock),
            announcer: SilentAnnouncer()
        )
        XCTAssertTrue(engine.start(plan: plan))

        let exercise = try XCTUnwrap(engine.exercise(for: item))
        XCTAssertEqual(exercise.effortUnit, .seconds, "per-side prescriptions are still timed, not rep-counted")
        XCTAssertTrue(engine.isStopwatchItem(item), "Copenhagen Plank must render the stopwatch control, not a reps pill")

        // One run per side: stop when you come down, switch, start again.
        func sided() -> ExerciseRowModel.SidedStopwatchReadout? {
            engine.rows.compactMap { row -> ExerciseRowModel.SidedStopwatchReadout? in
                if case .exercise(let model) = row { return model.sidedStopwatch } else { return nil }
            }.first
        }
        XCTAssertEqual(sided(), .init(side: .left, runningSeconds: nil, leftSeconds: nil))
        engine.startStopwatch(for: item)
        clock.advance(by: 12)
        engine.stopStopwatch()
        XCTAssertEqual(engine.entry(for: item.id).leftEffort, 12)
        XCTAssertEqual(engine.entry(for: item.id).status, .pending, "the left side alone does not finish the set")
        XCTAssertEqual(engine.phase, .superset)
        XCTAssertEqual(sided(), .init(side: .right, runningSeconds: nil, leftSeconds: 12))

        engine.startStopwatch(for: item)
        clock.advance(by: 14)
        engine.stopStopwatch()

        // The shorter side is the set's effort (what progression waits
        // for), and stopping the right side confirms the round's only
        // station, so the round completes on its own.
        let entry = engine.entry(for: item.id)
        XCTAssertEqual([entry.leftEffort, entry.rightEffort], [12, 14])
        XCTAssertEqual(entry.effort, 12, accuracy: 0.01)
        XCTAssertNotEqual(engine.phase, .superset, "confirming the only station via the stopwatch must auto-complete the round")
        XCTAssertNil(engine.runningStopwatchItemID)
    }
}
