import XCTest
import SwiftData
@testable import WorkoutFlow
@testable import WorkoutCore

/// iOS can end the app at any moment of a workout. Every set that was logged
/// stays, and stays once.
@MainActor
final class UnfinishedWorkoutTests: XCTestCase {
    private let day = Calendar.mondayFirst.date(from: DateComponents(year: 2026, month: 5, day: 4, hour: 12))!
    private let bench = "bb-barbell-bench-press"
    private let load = LoggedSetField.totalLoadID

    override func setUp() async throws {
        SampleData.begin()
        AthleteStore.shared.setUnits(.lbs)
    }

    override func tearDown() async throws { SampleData.end() }

    private func plan(sets: Int = 3, rest: Bool = false) -> SessionPlan {
        SessionPlan(
            dayID: "push", dayName: "Push · Chest", category: .strength, wave: 1, isTestWeek: false,
            roundStyle: .stations, ordering: .slotMajor,
            items: (1...sets).flatMap { round in
                [PlannedItem(
                    id: "set-\(round)", round: round, role: .work, slotID: "bench",
                    exerciseID: bench, exerciseName: "Bench", prescription: .effort(reps: 6...8, note: nil),
                    swapPool: [bench], progressionGate: .allSets, progressionSetCount: sets
                )] + (rest ? [PlannedItem(id: "rest-\(round)", round: round, role: .rest, prescription: .rest(seconds: 90))] : [])
            }
        )
    }

    private func log(_ value: Double, reps: Double, set round: Int, _ driver: ScenarioDriver) throws {
        driver.engine.setLoad(value, field: load, for: "set-\(round)")
        driver.engine.setEffort(reps, for: "set-\(round)")
        driver.engine.confirmEntry(for: try XCTUnwrap(driver.engine.item(withID: "set-\(round)")))
    }

    /// The app ends with `saved` as the last place that was written.
    private func close(_ driver: ScenarioDriver, leaving saved: SessionState?) throws {
        driver.engine.cancelTasks()
        driver.engine.state = nil
        SessionStateStore.save(try XCTUnwrap(saved))
    }

    // MARK: - The place is behind the log

    func testASetAlreadyInTheLogIsNotAskedForAgain() throws {
        let driver = ScenarioDriver(anchorDate: day, today: day)
        XCTAssertTrue(driver.engine.start(plan: plan()))
        try log(90, reps: 8, set: 1, driver)
        let before = driver.engine.state
        try log(75, reps: 6, set: 2, driver)
        try close(driver, leaving: before)

        XCTAssertEqual(driver.engine.checkForResumeOffer(calendar: .mondayFirst)?.setCount, 2)
        XCTAssertTrue(driver.engine.restoreActiveSessionIfNeeded(calendar: .mondayFirst))
        XCTAssertEqual(driver.engine.currentItem?.id, "set-3")
        XCTAssertEqual(driver.engine.entry(for: "set-2").status, .confirmed)
        XCTAssertEqual(driver.engine.entry(for: "set-2").loads[load], 75)
        XCTAssertEqual(driver.engine.entry(for: "set-3").loads[load], 75, "filled in from the set before it")

        try log(75, reps: 6, set: 3, driver)
        XCTAssertEqual(driver.engine.phase, .complete)
        let sets = try driver.fetchLoggedSets()
        XCTAssertEqual(sets.compactMap(\.plannedItemID).sorted(), ["set-1", "set-2", "set-3"])
        XCTAssertEqual(sets.first { $0.plannedItemID == "set-2" }?.totalLoad(in: .lbs), 75)
    }

    /// The usual gap: the ✓ is saved, the step after it is not.
    func testACheckedSetIsNotWrittenTwice() throws {
        for ends in [false, true] {
            let driver = ScenarioDriver(anchorDate: day, today: day)
            XCTAssertTrue(driver.engine.start(plan: plan(rest: true)))
            var checked = try XCTUnwrap(driver.engine.state)
            try log(90, reps: 8, set: 1, driver)
            checked.entries = try XCTUnwrap(driver.engine.state?.entries)
            try close(driver, leaving: checked)
            if ends {
                driver.engine.declineResumeOffer()
            } else {
                XCTAssertTrue(driver.engine.restoreActiveSessionIfNeeded(calendar: .mondayFirst))
                XCTAssertEqual(driver.engine.phase, .rest)
                XCTAssertEqual(driver.engine.restSecondsRemaining, 90)
                XCTAssertTrue(driver.engine.finish())
            }
            XCTAssertEqual(try driver.fetchLoggedSets().count, 1)
        }
    }

    func testTheLastSetInTheLogEndsTheWorkout() throws {
        let driver = ScenarioDriver(anchorDate: day, today: day)
        XCTAssertTrue(driver.engine.start(plan: plan(sets: 1)))
        let before = driver.engine.state
        // Written to the log only.
        driver.engine.setLoad(90, field: load, for: "set-1")
        driver.engine.setEffort(8, for: "set-1")
        XCTAssertTrue(driver.engine.persistSingleEffort(try XCTUnwrap(driver.engine.currentItem)))
        try close(driver, leaving: before)
        XCTAssertTrue(driver.engine.restoreActiveSessionIfNeeded(calendar: .mondayFirst))
        XCTAssertEqual(driver.engine.phase, .complete)
        XCTAssertEqual(try driver.fetchLoggedSets().count, 1)
    }

    func testAPlaceThatAgreesWithTheLogStaysAsItIs() throws {
        let driver = ScenarioDriver(anchorDate: day, today: day)
        XCTAssertTrue(driver.engine.start(plan: plan()))
        try log(90, reps: 8, set: 1, driver)
        XCTAssertTrue(driver.engine.removeLoggedSets(for: try XCTUnwrap(driver.engine.item(withID: "set-1"))))
        let saved = driver.engine.state
        try close(driver, leaving: saved)
        XCTAssertTrue(driver.engine.restoreActiveSessionIfNeeded(calendar: .mondayFirst))
        XCTAssertEqual(driver.engine.currentItem?.id, "set-2")
        XCTAssertEqual(driver.engine.entry(for: "set-1").status, .skipped, "a removed set stays removed")
    }

    // MARK: - The question was closed

    func testAnUnfinishedWorkoutStaysOfferedUntilItGoesOnOrEnds() throws {
        let driver = ScenarioDriver(anchorDate: day, today: day)
        XCTAssertTrue(driver.engine.start(plan: plan()))
        try log(90, reps: 8, set: 1, driver)
        XCTAssertNil(driver.engine.unfinishedWorkout)
        try close(driver, leaving: driver.engine.state)
        driver.engine.checkForResumeOffer(calendar: .mondayFirst)
        XCTAssertEqual(driver.engine.unfinishedWorkout?.title, "Push")
        XCTAssertEqual(driver.engine.unfinishedWorkout?.setCount, 1)
        XCTAssertTrue(driver.engine.restoreActiveSessionIfNeeded(calendar: .mondayFirst))
        XCTAssertNil(driver.engine.unfinishedWorkout)

        try close(driver, leaving: driver.engine.state)
        driver.engine.checkForResumeOffer(calendar: .mondayFirst)
        driver.engine.declineResumeOffer()
        XCTAssertNil(driver.engine.unfinishedWorkout)
        XCTAssertEqual(try driver.fetchLoggedSets().count, 1)
    }

    func testStartingSomethingElseKeepsTheSetsOfTheUnfinishedOne() throws {
        let driver = ScenarioDriver(anchorDate: day, today: day)
        XCTAssertTrue(driver.engine.start(plan: plan()))
        try log(90, reps: 8, set: 1, driver)
        let first = try XCTUnwrap(driver.engine.state?.sessionRowID)
        try close(driver, leaving: driver.engine.state)
        driver.engine.checkForResumeOffer(calendar: .mondayFirst)

        XCTAssertTrue(driver.engine.start(plan: plan(sets: 1)))
        XCTAssertNil(driver.engine.unfinishedWorkout)
        let kept = try XCTUnwrap(driver.engine.history.workoutSession(id: first))
        XCTAssertTrue(kept.isComplete)
        XCTAssertEqual(kept.loggedSets.map { $0.totalLoad(in: .lbs) }, [90])
    }

    // MARK: - The bar

    func testABarInPoundsKeepsItsUnitOnAPhoneInKilograms() throws {
        let driver = ScenarioDriver(anchorDate: day, today: day)
        AthleteStore.shared.setUnits(.kg)
        XCTAssertTrue(driver.engine.start(plan: plan()))
        driver.engine.setLoad(60, field: load, for: "set-1")
        let row = try XCTUnwrap(driver.engine.rows.lazy.compactMap {
            if case .exercise(let model) = $0, model.placement == .current { return model } else { return nil }
        }.first)
        XCTAssertTrue(row.barbellPlateLayout == nil || row.barbellUnit == .lbs, "45 is this bar in pounds only")
    }
}
