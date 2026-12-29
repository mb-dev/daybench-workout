import XCTest
@testable import WorkoutFlow
@testable import WorkoutCore

/// The rail's round headers count within each block of rounds.
@MainActor
final class RoundHeaderRowsTests: XCTestCase {
    private func headerTitles(_ engine: SessionEngine) -> [String] {
        engine.rows.compactMap { row in
            if case .header(let header) = row { header.title } else { nil }
        }
    }

    private func stationItems(round: Int, slots: [(String, String)]) -> [PlannedItem] {
        slots.map { slot, exerciseID in
            PlannedItem(
                id: "\(slot)-r\(round)", round: round, role: .work, slotID: slot, exerciseID: exerciseID,
                exerciseName: exerciseID, prescription: .effort(reps: 5...8, note: nil)
            )
        }
    }

    func testMainThenAccessoryCircuitHeadersRestartPerBlock() throws {
        let main = [("a1", "bb-barbell-bench-press"), ("a2", "supported-dumbbell-split-squat")]
        let accessory = [("b1", "adduction-machine")]
        let items = (1...3).flatMap { stationItems(round: $0, slots: main) }
            + (4...5).flatMap { stationItems(round: $0, slots: accessory) }
        let driver = ScenarioDriver(anchorDate: HeldTimeFixtures.start, calendar: HeldTimeFixtures.calendar)
        XCTAssertTrue(driver.engine.start(plan: HeldTimeFixtures.plan(category: .strength, roundStyle: .stations, items: items)))

        XCTAssertEqual(headerTitles(driver.engine), [
            "Round 1 of 3", "Round 2 of 3", "Round 3 of 3", "Round 1 of 2", "Round 2 of 2",
        ])
    }

    func testSingleBlockProgramDayRendersTheSameLabelsAsBefore() throws {
        let monday = HeldTimeFixtures.calendar.date(from: DateComponents(year: 2026, month: 1, day: 5, hour: 12))!
        let driver = ScenarioDriver(anchorDate: monday, calendar: HeldTimeFixtures.calendar)
        let plan = driver.resolvedPlan(on: monday)
        XCTAssertTrue(driver.engine.start(plan: plan))
        let roundHeaders = headerTitles(driver.engine).filter { $0.hasPrefix("Round ") }
        guard plan.roundBlocks.count == 1 else { return XCTFail("expected a single-block day, got \(plan.roundBlocks)") }
        XCTAssertEqual(roundHeaders, plan.workRounds.map { "Round \($0) of \(plan.totalRounds)" })
        XCTAssertFalse(roundHeaders.isEmpty)
    }
}
