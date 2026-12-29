import XCTest
@testable import WorkoutFlow
@testable import WorkoutCore

/// A hold timed one side at a time logs two rows per set. Progression must
/// read them as one set whose effort is the weaker side, never as two sets.
@MainActor
final class SidedHoldProgressionTests: XCTestCase {
    private func plan() -> SessionPlan {
        let items = (1...2).map { round in
            PlannedItem(
                id: "carry-\(round)", round: round, role: .work, slotID: "trunk",
                exerciseID: "suitcase-hold-carry", exerciseName: "Suitcase Carry",
                prescription: .effort(reps: 30...40, note: nil),
                swapPool: ["suitcase-hold-carry"],
                progressionGate: .allSets, progressionSetCount: 2
            )
        }
        return SessionPlan(
            dayID: "sided-hold", dayName: "Sided hold", category: .strength, wave: 1,
            isTestWeek: false, roundStyle: .stations, items: items
        )
    }

    /// Logs two sets at 60 lb with the given (left, right) seconds, then
    /// returns the targets a week later.
    private func targetsAfter(_ sets: [(left: Int, right: Int)]) throws -> [SlotTarget] {
        let day = try XCTUnwrap(Calendar(identifier: .gregorian).date(
            from: DateComponents(year: 2026, month: 12, day: 14, hour: 12)
        ))
        let driver = ScenarioDriver(anchorDate: day, today: day)
        XCTAssertTrue(driver.engine.start(plan: plan()))
        for (index, seconds) in sets.enumerated() {
            let item = try XCTUnwrap(driver.engine.state?.plan.items[index])
            let exercise = driver.engine.exercise(for: item)
            let field = try XCTUnwrap(driver.engine.targets.primaryLoadField(for: item, exercise: exercise))
            driver.engine.setLoad(60, field: field.id, for: item.id)
            for side in [seconds.left, seconds.right] {
                driver.engine.startStopwatch(for: item)
                driver.clock.advance(by: TimeInterval(side))
                driver.engine.stopStopwatch()
            }
            if driver.engine.phase == .superset { driver.engine.completeRound() }
        }
        XCTAssertTrue(driver.endSession())

        let rows = driver.fetchLoggedSets()
        XCTAssertEqual(rows.count, 4, "two sets, each stored as a left and a right row")
        XCTAssertEqual(rows.filter { $0.side == .left }.count, 2)
        XCTAssertEqual(rows.filter { $0.side == .right }.count, 2)

        driver.advance(days: 7)
        XCTAssertTrue(driver.engine.start(plan: plan()))
        return (driver.engine.state?.plan.items ?? []).map {
            driver.engine.targets.target(for: $0, exercise: driver.engine.exercise(for: $0))
        }
    }

    func testAWeakSideInTheSecondSetHoldsTheLoad() throws {
        // Set 1 reaches the top on both sides; set 2's right side gives out.
        let targets = try targetsAfter([(40, 40), (40, 20)])
        XCTAssertEqual(targets.map(\.loadValue), [60, 60], "set 1's two sides must not pass for both sets")
        XCTAssertEqual(targets.map(\.effortValue), [30, 30], "a set below the range comes back at the bottom of the range")
    }

    func testBothSidesOfBothSetsAtTheTopEarnTheNextLoad() throws {
        let targets = try targetsAfter([(40, 40), (40, 40)])
        XCTAssertEqual(targets.map(\.effortValue), [30, 30])
        for load in targets.compactMap(\.loadValue) {
            XCTAssertGreaterThan(load, 60)
        }
        XCTAssertEqual(targets.compactMap(\.loadValue).count, 2)
    }

    func testTheWeakerSideSetsThePaceInsideTheRange() throws {
        // Every set in range, the right side always behind.
        let targets = try targetsAfter([(38, 33), (36, 32)])
        XCTAssertEqual(targets.map(\.loadValue), [60, 60])
        XCTAssertEqual(targets.map(\.effortValue), [37, 37], "one 5-second step above the weakest side, 32")
    }
}
