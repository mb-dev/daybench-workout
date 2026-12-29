import XCTest
@testable import WorkoutCore

/// "Round N of M" numbers a day's rounds within their own block: a main
/// circuit followed by an accessory circuit must not read "Round 4 of 5".
final class RoundBlockLabelTests: XCTestCase {
    private func plan(blocks: [(slots: [String], rounds: Int)], restAfterEachRound: Bool = false) -> SessionPlan {
        var items: [PlannedItem] = []
        var round = 0
        for block in blocks {
            for _ in 0..<block.rounds {
                round += 1
                for slot in block.slots {
                    items.append(PlannedItem(
                        id: "\(slot)-r\(round)", round: round, role: .work, slotID: slot,
                        exerciseID: "x-\(slot)", prescription: .effort(reps: 5...8, note: nil)
                    ))
                }
                if restAfterEachRound {
                    items.append(PlannedItem(id: "rest-r\(round)", round: round, role: .rest, prescription: .rest(seconds: 60)))
                }
            }
        }
        return SessionPlan(
            dayID: "d", dayName: "Day", category: .strength, wave: 1, isTestWeek: false,
            roundStyle: .stations, items: items
        )
    }

    func testMainCircuitThenAccessoryCircuitCountPerBlock() {
        let day = plan(blocks: [(["a1", "a2", "a3"], 3), (["b1", "b2"], 2)], restAfterEachRound: true)
        XCTAssertEqual(day.roundBlocks, [[1, 2, 3], [4, 5]])
        XCTAssertEqual((1...5).map { day.roundPosition(ofRound: $0).label }, [
            "Round 1 of 3", "Round 2 of 3", "Round 3 of 3", "Round 1 of 2", "Round 2 of 2",
        ])
    }

    func testRoundsWithTheSameSlotsFormOneBlockEvenWhenExercisesVary() {
        let day = plan(blocks: [(["a1", "a2"], 4)])
        XCTAssertEqual(day.roundBlocks, [[1, 2, 3, 4]])
    }

    func testSingleBlockDayKeepsPlanWideNumberingExactly() {
        // A trailing rest carries a round number past the last work round;
        // the legacy total counted it, and a single-block day must not change.
        var day = plan(blocks: [(["a1", "a2"], 3)])
        day.items.append(PlannedItem(id: "cool", round: 4, role: .rest, prescription: .rest(seconds: 30)))
        XCTAssertEqual(day.roundBlocks.count, 1)
        for round in 1...3 {
            XCTAssertEqual(day.roundPosition(ofRound: round), RoundPosition(number: round, total: day.totalRounds))
        }
        XCTAssertEqual(day.roundPosition(ofRound: 2).label, "Round 2 of 4")
    }

    func testAccessoryBlockWithMoreSlotsStillSeparatesFromMain() {
        let day = plan(blocks: [(["a1", "a2"], 2), (["a1", "a2", "b1"], 2)])
        XCTAssertEqual(day.roundBlocks, [[1, 2], [3, 4]])
        XCTAssertEqual(day.roundPosition(ofRound: 3).label, "Round 1 of 2")
    }

    func testPlanWithoutRoundsHasNoBlocks() {
        let day = SessionPlan(
            dayID: "d", dayName: "Day", category: .cardio, wave: 1, isTestWeek: false,
            roundStyle: .circuit,
            items: [PlannedItem(id: "t", round: 0, role: .work, exerciseID: "x", prescription: .timed)]
        )
        XCTAssertEqual(day.roundBlocks, [])
    }
}
