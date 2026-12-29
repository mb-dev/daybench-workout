import XCTest
@testable import WorkoutFlow
@testable import WorkoutCore

/// Task #11 scenario (c): a rotation that isn't producing new numbers
/// (`driveCurrentWorkoutFlatly` deliberately logs the *same* load/reps
/// every round of every day here — as opposed to
/// `driveCurrentWorkoutToCompletion`'s task #15 default of confirming
/// `SlotTargetEngine`'s computed target, which by construction always
/// "beats" the prior exposure — so nothing here ever beats the prior
/// best) gets flagged stalled, and accepting the early-rotate suggestion
/// serves the next variant before the rotation's normal 3-week cadence
/// would have — seen entirely through
/// `program()`/`acceptEarlyRotation()`/`resolvedPlan(on:)`, the same
/// controls `RotationTableCard`'s "Rotate Early" button and the Program
/// tab expose.
final class StallEarlyRotateScenarioTests: XCTestCase {
    private var utcCalendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        calendar.firstWeekday = 2
        return calendar
    }

    private func date(year: Int, month: Int, day: Int) -> Date {
        utcCalendar.date(from: DateComponents(year: year, month: month, day: day))!
    }

    @MainActor
    func testTwoFlatSessionsFlagStalledThenEarlyRotateServesTheNextVariant() throws {
        let calendar = utcCalendar
        let start = date(year: 2026, month: 1, day: 5) // Monday, wave 1 week 1
        let driver = ScenarioDriver(anchorDate: start, calendar: calendar)

        func rotationRow(_ label: String, on date: Date) -> ScenarioDriver.RotationRow? {
            driver.program(referenceDate: date).rotationRows.first { $0.label == label }
        }

        // A giant-set day logs one `LoggedSet` exposure per *round* (4
        // rounds for mon-a1's scheme), not one per day — so a single
        // day, driven with the generic helper's flat load/reps every
        // round, already produces >= 3 identical, no-beat exposures.
        // Confirm that directly with a real logged-set count before
        // reasoning about "stalled" at all.
        XCTAssertTrue(driver.startTodaysWorkout())
        XCTAssertEqual(driver.currentSession().stationItems.first?.exerciseID, "bb-landmine-squat", "wave 1's mon-a1 variant")
        driveCurrentWorkoutFlatly(driver)
        XCTAssertTrue(driver.endSession())

        // Drive one more Monday (still wave 1 — weeks 1-3 share a wave)
        // so the stall reflects more than one day's flat exposures, the
        // same shape a real "two consecutive sessions without a beat"
        // gap would have.
        let week2Monday = calendar.date(byAdding: .day, value: 7, to: start)!
        driver.setClock(to: week2Monday)
        XCTAssertTrue(driver.startTodaysWorkout())
        XCTAssertEqual(driver.currentSession().stationItems.first?.exerciseID, "bb-landmine-squat", "still wave 1")
        driveCurrentWorkoutFlatly(driver)
        XCTAssertTrue(driver.endSession())

        let stalledRow = try XCTUnwrap(rotationRow("Mon · Squat Anchor", on: week2Monday))
        XCTAssertTrue(stalledRow.isStalled, "three flat exposures with no beat in the last two should flag stalled")
        XCTAssertEqual(stalledRow.timeline.currentExerciseID, "bb-landmine-squat", "still the scheduled wave-1 variant before accepting")

        // Before accepting: resolving wave 1's own Monday date still
        // serves the scheduled wave-1 variant.
        XCTAssertEqual(driver.resolvedPlan(on: start).stationLineup.first?.exerciseID, "bb-landmine-squat")

        driver.acceptEarlyRotation(rotationID: stalledRow.timeline.rotationID)

        // After accepting: resolving that *exact same calendar date*
        // again now serves the next variant — nothing about the
        // calendar changed, only the manual rotation offset did, which
        // is what makes this genuinely "early" rather than just waiting
        // out the normal 3-week cadence.
        XCTAssertEqual(
            driver.resolvedPlan(on: start).stationLineup.first?.exerciseID,
            "bb-goblet-squat",
            "accepting early-rotate should serve the next variant even for a date the calendar still puts in wave 1"
        )
    }
}
