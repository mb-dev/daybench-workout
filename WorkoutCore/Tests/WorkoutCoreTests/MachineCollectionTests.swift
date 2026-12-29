import XCTest
@testable import WorkoutCore

final class MachineCollectionTests: XCTestCase {
    private func practiceGym() throws -> Gym {
        try XCTUnwrap(BundledContent.snapshot().gyms.first { $0.id == "practice-gym" })
    }

    private func machine(_ id: String) throws -> GymMachine {
        try XCTUnwrap(practiceGym().machines.first { $0.id == id })
    }

    private func loadOptions(forExerciseID id: String, fieldID: String, unit: WeightUnit) throws -> [Double]? {
        let exercise = try XCTUnwrap(BundledContent.snapshot().exercises.first { $0.id == id })
        return try practiceGym().loadOptions(for: exercise, fieldID: fieldID, unit: unit)
    }

    /// A gym's own racks, and a platform for two lifts.
    func testThePracticeGymsRacksAreTheStandardOnesAndTheDeadliftPlatform() throws {
        let gym = try practiceGym()
        XCTAssertEqual(gym.racks.first { $0.kind == .dumbbell }?.sizes, WeightRack.standardDumbbellSizes)
        for id in ["barbell-deadlift", "trap-bar-deadlift"] {
            XCTAssertEqual(gym.barInventory(for: id, unit: .lbs), BarbellPlateLayout.Inventory(plates: [45, 35, 25, 15, 10]), id)
        }
        for id in ["barbell-back-squat", "barbell-romanian-deadlift"] {
            XCTAssertEqual(gym.barInventory(for: id, unit: .lbs), .rack, id)
        }
    }

    func testPracticeGymAssistedPullUpMachineCapturesEverySelectableLoad() throws {
        let machine = try machine("practice-assisted")
        let load = try XCTUnwrap(machine.loads.first)

        XCTAssertEqual(machine.section, "c")
        XCTAssertEqual(machine.exerciseIds, ["pull-up", "dip"])
        XCTAssertEqual(load.stackValues, [20, 35, 50, 65, 80, 95, 110, 125, 140, 155])
        XCTAssertEqual(load.addOnValues, [5])
        XCTAssertEqual(
            load.selectableValues,
            [20, 25, 35, 40, 50, 55, 65, 70, 80, 85, 95, 100, 110, 115, 125, 130, 140, 145, 155, 160]
        )
        XCTAssertEqual(
            try loadOptions(
                forExerciseID: "pull-up",
                fieldID: LoggedSetField.assistanceLoadID,
                unit: .lbs
            ),
            load.selectableValues
        )
        XCTAssertEqual(
            try loadOptions(
                forExerciseID: "dip",
                fieldID: LoggedSetField.assistanceLoadID,
                unit: .lbs
            ),
            load.selectableValues
        )
    }

    func testPracticeGymAdductionMachineCapturesStackAndFivePoundAddOn() throws {
        let machine = try machine("practice-adduction")
        let load = try XCTUnwrap(machine.loads.first)

        XCTAssertEqual(machine.section, "c")
        XCTAssertEqual(machine.exerciseIds, ["hip-abduction-machine", "adduction-machine"])
        XCTAssertEqual(load.stackValues, [40, 60, 80, 100, 120, 140, 160])
        XCTAssertEqual(load.addOnValues, [5])
        XCTAssertEqual(
            load.selectableValues,
            [40, 45, 60, 65, 80, 85, 100, 105, 120, 125, 140, 145, 160, 165]
        )
        XCTAssertEqual(
            try loadOptions(
                forExerciseID: "adduction-machine",
                fieldID: LoggedSetField.totalLoadID,
                unit: .lbs
            ),
            load.selectableValues
        )
    }

    func testPracticeGymLatPulldownMachineCapturesEveryPinAndGripVariation() throws {
        let machine = try machine("practice-pulldown")
        let load = try XCTUnwrap(machine.loads.first)
        let expectedValues: [Double] = [
            15, 30, 45, 60, 75, 90, 105, 125, 145, 165, 185, 205
        ]

        XCTAssertEqual(machine.section, "a")
        XCTAssertEqual(
            machine.exerciseIds,
            ["lat-pulldown", "lat-pulldown-neutral-close"]
        )
        XCTAssertEqual(load.stackValues, expectedValues)
        XCTAssertNil(load.addOnValues)
        XCTAssertEqual(load.selectableValues, expectedValues)

        for exerciseID in machine.exerciseIds {
            XCTAssertEqual(
                try loadOptions(
                    forExerciseID: exerciseID,
                    fieldID: LoggedSetField.totalLoadID,
                    unit: .lbs
                ),
                expectedValues,
                "Expected lat-pulldown stack for \(exerciseID)"
            )
        }
    }

    func testPracticeGymLegPressTotalsStartAtTheEmptySled() throws {
        let machine = try machine("practice-leg-press")
        XCTAssertEqual(machine.exerciseIds, ["bb-leg-press"])
        let options = try XCTUnwrap(loadOptions(
            forExerciseID: "bb-leg-press", fieldID: LoggedSetField.totalLoadID, unit: .lbs
        ))
        XCTAssertEqual(options.first, 100, "the empty sled")
        XCTAssertTrue(options.contains(190), "one 45 per side")
        XCTAssertTrue(options.contains(280), "two 45s per side")
        XCTAssertEqual(Set(zip(options, options.dropFirst()).map { $1 - $0 }), [10])
    }
}
