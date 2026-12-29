import XCTest
@testable import WorkoutCore

final class ExerciseProgressionTests: XCTestCase {
    func testLoadProfileBuildsToRoundThreeThenBacksOff() {
        let input = SlotProgressionInput(
            kind: .rangedEffort(4...6),
            hasLoad: true,
            loadStep: 5,
            history: []
        )
        let top = SlotTarget(loadValue: 200, effortValue: 6, source: .doubleProgression)

        XCTAssertEqual(ExerciseProgression.target(top, forRound: 1, type: .load, input: input).loadValue, 170)
        XCTAssertEqual(ExerciseProgression.target(top, forRound: 2, type: .load, input: input).loadValue, 185)
        XCTAssertEqual(ExerciseProgression.target(top, forRound: 3, type: .load, input: input).loadValue, 200)
        XCTAssertEqual(ExerciseProgression.target(top, forRound: 4, type: .load, input: input).loadValue, 175)
    }

    func testBarbellProfileSnapsEveryRoundToAvailablePlates() {
        let input = SlotProgressionInput(
            kind: .rangedEffort(4...6),
            hasLoad: true,
            loadStep: 10,
            roundLoadStep: 10,
            loadOptions: BarbellPlateLayout.Inventory.deadliftPlatform.loadOptions,
            minimumLoad: 45
        )
        let top = SlotTarget(loadValue: 105, effortValue: 6, source: .doubleProgression)

        XCTAssertEqual(ExerciseProgression.target(top, forRound: 1, type: .load, input: input).loadValue, 85)
        XCTAssertEqual(ExerciseProgression.target(top, forRound: 2, type: .load, input: input).loadValue, 95)
        XCTAssertEqual(ExerciseProgression.target(top, forRound: 3, type: .load, input: input).loadValue, 105)
    }

    func testAssistanceProfileUsesMoreHelpBeforeTopSet() {
        let input = SlotProgressionInput(
            kind: .rangedEffort(4...8),
            loadDirection: .lessIsProgress,
            hasLoad: true,
            loadStep: 5,
            history: []
        )
        let top = SlotTarget(loadValue: 40, effortValue: 8, source: .doubleProgression)

        XCTAssertEqual(ExerciseProgression.target(top, forRound: 1, type: .assistance, input: input).loadValue, 50)
        XCTAssertEqual(ExerciseProgression.target(top, forRound: 2, type: .assistance, input: input).loadValue, 45)
        XCTAssertEqual(ExerciseProgression.target(top, forRound: 3, type: .assistance, input: input).loadValue, 40)
    }

    func testEffortProfileBuildsRepsOrSecondsToRoundThree() {
        let input = SlotProgressionInput(
            kind: .rangedEffort(8...12),
            hasLoad: false,
            effortStep: 1,
            history: []
        )
        let top = SlotTarget(loadValue: nil, effortValue: 12, source: .doubleProgression)

        XCTAssertEqual(ExerciseProgression.target(top, forRound: 1, type: .effort, input: input).effortValue, 10)
        XCTAssertEqual(ExerciseProgression.target(top, forRound: 2, type: .effort, input: input).effortValue, 11)
        XCTAssertEqual(ExerciseProgression.target(top, forRound: 3, type: .effort, input: input).effortValue, 12)
    }

    func testTopSetIsHardestCompletedSetNotLastPlannedRound() {
        let sets = [
            ProgressionSetCandidate(load: 100, effort: 6),
            ProgressionSetCandidate(load: 115, effort: 5),
        ]

        XCTAssertEqual(ExerciseProgression.topSetIndex(in: sets, type: .load), 1)
    }

    func testAssistedTopSetUsesHardestRelativeLoad() {
        let sets = [
            ProgressionSetCandidate(load: 0, assistance: 50, effort: 8),
            ProgressionSetCandidate(load: 0, assistance: 40, effort: 6),
        ]

        XCTAssertEqual(ExerciseProgression.topSetIndex(in: sets, type: .assistance), 1)
    }

    func testLoadRampRoundsAskTheBottomOfTheRangeAndOnlyTheTopSetChasesReps() {
        let input = SlotProgressionInput(kind: .rangedEffort(8...10), hasLoad: true, loadStep: 5)
        for topEffort in [9.0, 10.0] {
            let top = SlotTarget(loadValue: 135, effortValue: topEffort, source: .doubleProgression)
            func shaped(_ round: Int) -> SlotTarget {
                ExerciseProgression.target(top, forRound: round, type: .load, input: input)
            }
            XCTAssertEqual([1, 2, 3, 4].map { shaped($0).effortValue }, [8, 8, topEffort, topEffort])
            XCTAssertEqual([1, 2, 3, 4].map { shaped($0).loadValue }, [115, 125, 135, 120])
        }
    }

    func testRampOnTheRangeBottomKeepsTheNextTopSetOnRoundThree() {
        let input = SlotProgressionInput(kind: .rangedEffort(8...10), hasLoad: true, loadStep: 5)
        let top = SlotTarget(loadValue: 135, effortValue: 9, source: .doubleProgression)
        // What the athlete would log if every set hits its target.
        let logged = (1...3).map { round -> ProgressionSetCandidate in
            let t = ExerciseProgression.target(top, forRound: round, type: .load, input: input)
            return ProgressionSetCandidate(load: t.loadValue ?? 0, effort: t.effortValue ?? 0)
        }
        XCTAssertEqual(ExerciseProgression.topSetIndex(in: logged, type: .load), 2)
    }

    func testRampDoesNotChangeEffortForAssistanceOrWhenRangeIsNotInPlay() {
        let ranged = SlotProgressionInput(kind: .rangedEffort(4...8), loadDirection: .lessIsProgress, hasLoad: true, loadStep: 5)
        let top = SlotTarget(loadValue: 40, effortValue: 8, source: .doubleProgression)
        XCTAssertEqual(ExerciseProgression.target(top, forRound: 1, type: .assistance, input: ranged).effortValue, 8)
        let direct = SlotProgressionInput(kind: .directEffort, hasLoad: true, loadStep: 5)
        XCTAssertEqual(ExerciseProgression.target(top, forRound: 1, type: .load, input: direct).effortValue, 8)
    }

    // MARK: - Barbell ramps reachable by adding plates

    private func barbellInput(_ inventory: BarbellPlateLayout.Inventory) -> SlotProgressionInput {
        SlotProgressionInput(
            kind: .rangedEffort(4...6),
            hasLoad: true,
            loadStep: inventory.progressionIncrement,
            roundLoadStep: inventory.roundingIncrement,
            loadOptions: inventory.loadOptions,
            minimumLoad: BarbellPlateLayout.standardBarWeight,
            minimumRampStep: inventory.minimumAddableStep
        )
    }

    private func rampLoads(top: Double, _ inventory: BarbellPlateLayout.Inventory) -> [Double?] {
        let target = SlotTarget(loadValue: top, effortValue: 5, source: .doubleProgression)
        return (1...3).map {
            ExerciseProgression.target(target, forRound: $0, type: .load, input: barbellInput(inventory)).loadValue
        }
    }

    func testRackRampIsFiveLbApartAtMinimum() {
        XCTAssertEqual(rampLoads(top: 135, .rack), [115, 125, 135])
        XCTAssertEqual(rampLoads(top: 65, .rack), [55, 60, 65])
    }

    func testDeadliftPlatformRampIsTwentyLbApartAtMinimum() {
        XCTAssertEqual(rampLoads(top: 135, .deadliftPlatform), [95, 115, 135])
        XCTAssertEqual(rampLoads(top: 225, .deadliftPlatform), [185, 205, 225])
        XCTAssertEqual(rampLoads(top: 315, .deadliftPlatform), [265, 295, 315])
        XCTAssertEqual(rampLoads(top: 65, .deadliftPlatform), [45, 45, 65], "floored at the bar: repeating a load needs no plate change")
    }

    func testBarbellBackoffKeepsThePercentageFactor() {
        let top = SlotTarget(loadValue: 135, effortValue: 5, source: .doubleProgression)
        XCTAssertEqual(
            ExerciseProgression.target(top, forRound: 4, type: .load, input: barbellInput(.rack)).loadValue,
            120, "88% of 135 = 118.8, nearest 5 lb total"
        )
    }

    func testEveryBarbellRampCanBeBuiltByOnlyAddingPlates() throws {
        for inventory in [BarbellPlateLayout.Inventory.rack, .deadliftPlatform] {
            for top in inventory.loadOptions where top >= 65 && top <= 405 {
                let loads = try rampLoads(top: top, inventory).map { try XCTUnwrap($0) }
                XCTAssertEqual(loads, loads.sorted(), "ramp never descends (top \(top))")
                var built = try XCTUnwrap(
                    BarbellPlateLayout(totalWeight: loads[0], availablePlates: inventory.plates),
                    "round 1 of top \(top)"
                )
                for next in loads.dropFirst() {
                    built = try XCTUnwrap(
                        BarbellPlateLayout(totalWeight: next, retaining: built.platesPerSide, availablePlates: inventory.plates),
                        "top \(top): \(built.totalWeight) -> \(next) needs plates removed"
                    )
                }
                XCTAssertEqual(built.totalWeight, top)
            }
        }
    }

    func testRackRampOfA135TopSetBuildsAsThirtyFivePerSidePlusFivePlusFive() throws {
        let loads = try rampLoads(top: 135, .rack).map { try XCTUnwrap($0) }
        let round1 = try XCTUnwrap(BarbellPlateLayout(totalWeight: loads[0], availablePlates: BarbellPlateLayout.Inventory.rack.plates))
        XCTAssertEqual(round1.platesPerSide, [35])
        let round2 = try XCTUnwrap(BarbellPlateLayout(totalWeight: loads[1], retaining: round1.platesPerSide, availablePlates: BarbellPlateLayout.Inventory.rack.plates))
        XCTAssertEqual(round2.platesPerSide, [35, 5])
        let round3 = try XCTUnwrap(BarbellPlateLayout(totalWeight: loads[2], retaining: round2.platesPerSide, availablePlates: BarbellPlateLayout.Inventory.rack.plates))
        XCTAssertEqual(round3.platesPerSide, [35, 5, 5])
    }
}
