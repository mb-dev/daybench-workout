import XCTest
@testable import WorkoutFlow
@testable import WorkoutCore

/// Owner contract: strength sessions no longer have separate ramp-up
/// rounds. Progression guidance can still compute per exercise, but the
/// session walk starts on work round 1 and never logs out-of-band ramp
/// sets.
final class NoRampStrengthSessionTests: XCTestCase {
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
    func testStrengthDayStartsOnFirstWorkRound() throws {
        let monday = date(year: 2026, month: 1, day: 5)
        let driver = ScenarioDriver(anchorDate: monday, calendar: utcCalendar)

        XCTAssertTrue(driver.startTodaysWorkout())

        XCTAssertEqual(driver.engine.phase, .superset)
        XCTAssertEqual(driver.engine.currentRoundNumber, 1)
        XCTAssertEqual(driver.engine.plan?.workRounds.first, 1)
        XCTAssertTrue(driver.currentSession().stationItems.allSatisfy { $0.round == 1 })
    }

    @MainActor
    func testNoSetsAreLoggedBeforeFirstRoundEntry() throws {
        let monday = date(year: 2026, month: 1, day: 5)
        let driver = ScenarioDriver(anchorDate: monday, calendar: utcCalendar)
        XCTAssertTrue(driver.startTodaysWorkout())
        let firstItems = driver.currentSession().stationItems.map(\.id)

        XCTAssertEqual(driver.engine.phase, .superset)
        XCTAssertEqual(driver.currentSession().stationItems.map(\.id), firstItems)
        XCTAssertTrue(driver.fetchLoggedSets().isEmpty)
    }

    @MainActor
    func testNextStrengthPlanStillStartsAtRoundOneAfterPriorHistory() throws {
        let monday = date(year: 2026, month: 1, day: 5)
        let driver = ScenarioDriver(anchorDate: monday, calendar: utcCalendar)
        XCTAssertTrue(driver.startTodaysWorkout())
        driveCurrentWorkoutToCompletion(driver)
        XCTAssertTrue(driver.endSession())

        driver.advance(days: 7)
        let nextPlan = driver.resolvedPlan()

        XCTAssertEqual(nextPlan.workRounds.first, 1)
    }
}
