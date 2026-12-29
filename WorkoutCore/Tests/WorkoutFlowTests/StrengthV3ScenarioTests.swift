import XCTest
import WorkoutCore
@testable import WorkoutFlow

/// v3 strength days end to end through the engine: three-round main block
/// plus two-round accessory block, with a between-round stretch step after
/// each main round, and the visit-order rule choosing which day a visit gets.
@MainActor
final class StrengthV3ScenarioTests: XCTestCase {
    private let programID = "practice-visits"

    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        calendar.firstWeekday = 2
        return calendar
    }

    private func date(_ day: Int) throws -> Date {
        try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 9, day: day)))
    }

    private func driver(today: Int) throws -> ScenarioDriver {
        ScenarioDriver(anchorDate: try date(14), today: try date(today), calendar: calendar, programID: programID)
    }

    private func start(_ dayID: String, in driver: ScenarioDriver) throws {
        let plan = try XCTUnwrap(ProgramLibrary.plan(
            dayID: dayID, on: driver.clock.now(), calendar: calendar,
            store: driver.programStore, overrides: driver.dayOverrides
        ))
        XCTAssertTrue(driver.engine.start(plan: plan), dayID)
    }

    func testEachStrengthDayFinishesAfterOnlyItsPrescribedWork() throws {
        let days: [(dayID: String, offset: Int, stretch: String)] = [
            ("monday", 14, "practice-long-hang"),
            ("wednesday", 16, "practice-rest-hip-switch"),
            ("friday", 18, "practice-rest-side-reach"),
        ]
        for (dayID, dayOfMonth, stretch) in days {
            let driver = try driver(today: dayOfMonth)
            try start(dayID, in: driver)
            driveCurrentWorkoutToCompletion(driver)
            XCTAssertEqual(driver.currentSession().phase, .complete, dayID)

            let session = try XCTUnwrap(driver.fetchSessions().first, dayID)
            XCTAssertEqual(session.planID, dayID)
            XCTAssertEqual(session.programID, programID)
            XCTAssertTrue(session.isComplete, dayID)

            let items = try XCTUnwrap(session.plan?.items, dayID)
            XCTAssertEqual(items.filter { $0.role == .work }.count, 21, "\(dayID) prescribes 21 work sets")
            let stretches = items.filter { $0.role == .restStretch }
            XCTAssertEqual(stretches.map(\.exerciseID), [stretch, stretch, stretch], "\(dayID) stretches between main rounds only")

            // The held stretches log as sets too (they count toward the
            // region's weekly minutes); nothing beyond work and stretches.
            let roleByItem = Dictionary(uniqueKeysWithValues: items.map { ($0.id, $0.role) })
            let loggedRoles = driver.fetchLoggedSets().map { roleByItem[$0.plannedItemID ?? ""] }
            XCTAssertEqual(loggedRoles.filter { $0 == .work }.count, 21, "\(dayID) logs exactly its prescribed work sets")
            XCTAssertEqual(loggedRoles.filter { $0 == .restStretch }.count, 3, "\(dayID) logs each between-round stretch once")
            XCTAssertEqual(loggedRoles.count, 24, "\(dayID) logs nothing else")
        }
    }

    func testRoundsAreNumberedWithinTheirOwnBlock() throws {
        for dayID in ["monday", "wednesday", "friday"] {
            let driver = try driver(today: 14)
            let plan = try XCTUnwrap(ProgramLibrary.plan(
                dayID: dayID, on: driver.clock.now(), calendar: calendar,
                store: driver.programStore, overrides: driver.dayOverrides
            ))
            XCTAssertEqual(plan.roundBlocks.map(\.count), [4, 3], dayID)
            let labels = plan.roundBlocks.joined().map { plan.roundPosition(ofRound: $0).label }
            XCTAssertEqual(labels, [
                "Round 1 of 4", "Round 2 of 4", "Round 3 of 4", "Round 4 of 4", "Round 1 of 3", "Round 2 of 3", "Round 3 of 3",
            ], dayID)
        }
    }

    /// The week of the 21st: the planned home substitute lives on the 16th,
    /// so this week shows the plain visit-order rule.
    func testVisitOrderOffersPriorityThenEachBonusThenPriorityAgain() throws {
        let driver = try driver(today: 21)
        var offered: [String] = []
        for day in [21, 23, 25, 25] {
            driver.setClock(to: try date(day))
            let ledger = TrainingLog(sessions: driver.fetchSessions()).ledger
            let offer = try XCTUnwrap(ProgramLibrary.visitOffer(
                on: driver.clock.now(), ledger: ledger, calendar: calendar, store: driver.programStore
            ))
            offered.append(offer.offeredDayID)
            try start(offer.offeredDayID, in: driver)
            driveCurrentWorkoutToCompletion(driver)
            XCTAssertEqual(driver.currentSession().phase, .complete)
            driver.reset()
        }
        XCTAssertEqual(offered[0], "monday")
        XCTAssertEqual(Set(offered[1...2]), ["wednesday", "friday"], "the two bonus days, each once")
        XCTAssertEqual(offered[3], "monday", "a fourth visit starts the cycle over")
    }
}
