import XCTest
import SwiftData
@testable import WorkoutFlow
@testable import WorkoutCore

/// The break as the athlete runs it: Home asks the log for today's hold,
/// the engine runs it, and the minutes land back in the log that chooses
/// the next one.
@MainActor
final class MovementBreakSessionTests: XCTestCase {
    private typealias F = HeldTimeFixtures

    private func driver() -> ScenarioDriver {
        ScenarioDriver(anchorDate: F.start, calendar: F.calendar, programID: "practice-visits")
    }

    private func breakPlan(_ driver: ScenarioDriver) throws -> SessionPlan {
        let log = TrainingLog(sessions: driver.fetchSessions(), calendar: F.calendar)
        return try XCTUnwrap(ProgramLibrary.movementBreakPlan(
            on: driver.clock.now(), ledger: log.ledger, calendar: F.calendar, store: driver.programStore
        ))
    }

    /// The engine logs every second the tempo timer ran, so a side is the
    /// 5 s entry plus the 150 s hold.
    private let secondsPerSide = 155

    /// Runs the break's one drill through both sides, two and a half minutes each.
    private func runBreak(_ driver: ScenarioDriver, plan: SessionPlan) throws -> PlannedItem {
        XCTAssertTrue(driver.engine.start(plan: plan))
        let item = try XCTUnwrap(plan.items.first { $0.role == .work })
        driver.engine.toggleTempo(for: item)
        F.run(driver, seconds: secondsPerSide)
        driver.engine.toggleTempo(for: item)
        F.run(driver, seconds: secondsPerSide)
        XCTAssertEqual(driver.engine.entry(for: item.id).tempo?.mode, .complete)
        driver.engine.completeTempoItem(item)
        XCTAssertTrue(driver.endSession())
        return item
    }

    func testTheBreakLogsTheServedTimePerSideAgainstItsRegion() throws {
        let driver = driver()
        let plan = try breakPlan(driver)
        let item = try runBreak(driver, plan: plan)

        let rows = F.sets(driver, itemID: item.id)
        XCTAssertEqual(rows.map(\.exerciseID), Array(repeating: "practice-hold-rear-thigh", count: 2))
        XCTAssertEqual(rows.map(\.side), [.left, .right])
        XCTAssertEqual(rows.map(\.heldSeconds), [secondsPerSide, secondsPerSide])
        XCTAssertEqual(rows.map(\.regionID), ["hamstrings", "hamstrings"])
        XCTAssertEqual(driver.fetchSessions().first?.isPrimaryProgramSession, false)
    }

    func testLoggedMinutesRaiseTheRegionAndMoveTheNextBreakOn() throws {
        let driver = driver()
        _ = try runBreak(driver, plan: try breakPlan(driver))

        let log = TrainingLog(sessions: driver.fetchSessions(), calendar: F.calendar)
        let doses = log.regionDoses(inWeekOf: driver.clock.now())
        XCTAssertEqual(doses.first { $0.region == .hamstrings }?.secondsLogged, secondsPerSide,
                       "a per-side hold counts once per side, not both sides added")
        XCTAssertEqual(doses.filter { $0.region != .hamstrings }.map(\.secondsLogged).reduce(0, +), 0)
        XCTAssertEqual(try breakPlan(driver).items.first { $0.role == .work }?.exerciseID, "practice-hold-side")
        XCTAssertTrue(log.workouts.isEmpty, "a break is not a workout")
    }
}
