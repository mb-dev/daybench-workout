import XCTest
@testable import WorkoutFlow
@testable import WorkoutCore

/// `WorkoutSession.endedEarly` — set only when the athlete ends a session
/// (or it is reaped) with non-optional planned work still open.
@MainActor
final class SessionEndedEarlyTests: XCTestCase {
    private typealias F = HeldTimeFixtures

    private func drill(_ id: String, optional: Bool = false) -> PlannedItem {
        F.item(id, exerciseID: F.bilateralDrill, prescription: .tempo, optional: optional)
    }

    private func start(_ items: [PlannedItem], category: WorkoutCategory = .mobility) -> ScenarioDriver {
        let driver = ScenarioDriver(anchorDate: F.start, calendar: F.calendar)
        XCTAssertTrue(driver.engine.start(plan: F.plan(category: category, items: items)))
        return driver
    }

    private func onlySession(_ driver: ScenarioDriver) throws -> WorkoutSession {
        try XCTUnwrap(driver.fetchSessions().first)
    }

    func testWalkingEveryItemToTheEndIsNotEarly() throws {
        let a = drill("a"), b = drill("b")
        let driver = start([a, b])
        driver.engine.completeTempoItem(a)
        driver.engine.completeTempoItem(b)
        XCTAssertEqual(driver.engine.phase, .complete)

        let session = try onlySession(driver)
        XCTAssertTrue(session.isComplete)
        XCTAssertFalse(session.endedEarly)
    }

    func testEndingWithARequiredItemOpenIsEarly() throws {
        let a = drill("a"), b = drill("b")
        let driver = start([a, b])
        driver.engine.completeTempoItem(a)
        XCTAssertTrue(driver.endSession())

        XCTAssertTrue(try onlySession(driver).endedEarly)
    }

    func testReapedSessionWithPartialWorkIsEarly() throws {
        let a = drill("a"), b = drill("b")
        let driver = start([a, b])
        driver.engine.completeTempoItem(a)

        // Reap the live state directly: `declineResumeOffer` reads the one
        // shared UserDefaults slot, which concurrent test runs also write.
        let live = try XCTUnwrap(driver.engine.state)
        guard case .finalizedPartial = driver.engine.reapInFlight(state: live) else {
            return XCTFail("a session with logged work is finalized, not deleted")
        }

        let session = try onlySession(driver)
        XCTAssertTrue(session.isComplete)
        XCTAssertTrue(session.endedEarly)
    }

    func testOnlyOptionalItemsLeftOpenIsNotEarly() throws {
        let a = drill("a"), extra = drill("extra", optional: true)
        let driver = start([a, extra])
        driver.engine.completeTempoItem(a)
        XCTAssertTrue(driver.endSession())

        XCTAssertFalse(try onlySession(driver).endedEarly)
    }

    func testASkippedRequiredItemCountsAsOpenWork() throws {
        let a = drill("a"), b = drill("b"), extra = drill("extra", optional: true)
        let driver = start([a, b, extra])
        driver.engine.completeTempoItem(a)
        driver.engine.skipCurrentStep()                 // b, required
        XCTAssertTrue(driver.endSession())              // extra still open

        XCTAssertTrue(try onlySession(driver).endedEarly)
    }

    func testACardioBlockTheWalkAlreadyFinishedCountsAsCompleted() throws {
        let ride = F.item("ride", exerciseID: "base-ride-easy-start", prescription: .timed)
        let extra = F.item("extra", exerciseID: "base-ride-cooldown", prescription: .timed, optional: true)
        let driver = start([ride, extra], category: .cardio)
        driver.completeTimedExercise()                  // folds into the ledger: no LoggedSet exists
        XCTAssertTrue(driver.fetchLoggedSets().isEmpty)
        XCTAssertTrue(driver.endSession())

        XCTAssertFalse(try onlySession(driver).endedEarly)
    }

    func testEndingMidRideIsEarly() throws {
        let ride = F.item("ride", exerciseID: "base-ride-easy-start", prescription: .timed)
        let driver = start([ride], category: .cardio)
        driver.startTimedExercise()
        driver.clock.advance(by: 30)
        XCTAssertTrue(driver.endSession())

        XCTAssertTrue(try onlySession(driver).endedEarly)
    }
}
