import XCTest
@testable import WorkoutFlow
@testable import WorkoutCore

/// A minimal end-to-end smoke test — starts a Monday strength workout,
/// logs every slot, completes the round, and ends the session — before
/// the full scenario suite exercises the driver at scale. Confirms the
/// driver's basic wiring (clock, isolated store, in-memory container)
/// actually persists through `SessionViewModel`.
@MainActor
final class ScenarioDriverSmokeTests: XCTestCase {
    private var utcCalendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        calendar.firstWeekday = 2
        return calendar
    }

    private func date(year: Int, month: Int, day: Int) -> Date {
        utcCalendar.date(from: DateComponents(year: year, month: month, day: day))!
    }

    func testStartLogCompleteEndPersistsASession() throws {
        let monday = date(year: 2026, month: 1, day: 5)
        let driver = ScenarioDriver(anchorDate: monday, calendar: utcCalendar)

        XCTAssertTrue(driver.startTodaysWorkout())
        let startedSession = driver.currentSession()
        XCTAssertNotEqual(startedSession.phase, .notStarted)

        driveCurrentWorkoutToCompletion(driver)
        XCTAssertEqual(driver.currentSession().phase, .complete)

        XCTAssertTrue(driver.endSession())
        let sessions = driver.fetchSessions()
        XCTAssertEqual(sessions.count, 1)
        XCTAssertTrue(sessions[0].isComplete)
        XCTAssertFalse(driver.fetchLoggedSets().isEmpty)
    }

    func testHomeAndProgramSnapshotsAgreeOnPosition() {
        let monday = date(year: 2026, month: 1, day: 5)
        let driver = ScenarioDriver(anchorDate: monday, calendar: utcCalendar)

        let home = driver.home(referenceDate: monday)
        XCTAssertFalse(home.upcoming.isEmpty)

        let program = driver.program(referenceDate: monday)
        XCTAssertEqual(program.position.wave, 1)
        XCTAssertEqual(program.position.weekInCycle, 1)
        XCTAssertFalse(program.rotationRows.isEmpty)
    }

    func testAdvancingClockMovesUpcomingWorkoutsWithoutRealTimePassing() {
        let monday = date(year: 2026, month: 1, day: 5)
        let driver = ScenarioDriver(anchorDate: monday, calendar: utcCalendar)

        let day0 = driver.home(referenceDate: driver.clock.now()).upcoming.first?.date
        driver.advance(days: 21) // one full wave
        let day21 = driver.home(referenceDate: driver.clock.now()).upcoming.first?.date

        XCTAssertNotEqual(day0, day21)
        let position = driver.program(referenceDate: driver.clock.now()).position
        XCTAssertEqual(position.wave, 2)
    }

    func testLongTrainingGapPreservesAnchorHistoryButStopsPrescribing() throws {
        let monday = date(year: 2026, month: 1, day: 5)
        func nextTarget(after days: Int) throws -> (target: SlotTarget, lastReference: String?) {
            let driver = ScenarioDriver(anchorDate: monday, calendar: utcCalendar)
            XCTAssertTrue(driver.startTodaysWorkout())
            for index in driver.currentSession().stationItems.indices {
                driver.logSet(slot: index, load: 100, reps: 5)
            }
            driver.completeRound()
            XCTAssertTrue(driver.endSession())
            let recordedIDs = driver.fetchLoggedSets().map(\.id).sorted()
            driver.advance(days: days)
            _ = driver.home()
            XCTAssertEqual(driver.programStore.startDate(for: ProgramLibrary.planID), monday)
            XCTAssertEqual(driver.fetchLoggedSets().map(\.id).sorted(), recordedIDs)
            XCTAssertTrue(driver.startTodaysWorkout())
            let anchor = try XCTUnwrap(driver.currentSession().stationItems.first)
            XCTAssertEqual(anchor.exerciseID, "bb-landmine-squat")
            return (driver.engine.target(for: anchor), driver.engine.targets.lastReferenceText(for: anchor, exercise: driver.engine.exercise(for: anchor)))
        }

        // The squat variant returns after three waves. Seven days later the
        // logged performance drives a normal beat-it target; after nine
        // weeks away it no longer prescribes a number (the athlete picks),
        // but the logged history is intact and still shown as "Last: …".
        let nextWeek = try nextTarget(after: 7)
        XCTAssertEqual(nextWeek.target.source, .doubleProgression)
        let afterGap = try nextTarget(after: 63)
        XCTAssertEqual(afterGap.target, SlotTarget(loadValue: nil, effortValue: nil, source: .empty))
        XCTAssertNotNil(afterGap.lastReference)
        XCTAssertEqual(afterGap.lastReference, nextWeek.lastReference)
    }
}
