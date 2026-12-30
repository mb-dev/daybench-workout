import XCTest
@testable import WorkoutCore

final class WeightTextTests: XCTestCase {
    func testAWeightShowsTheDecimalsItHas() {
        XCTAssertEqual([100, 102.5, 61.25, 1.25, 22.75, 0].map(Format.weight), ["100", "102.5", "61.25", "1.25", "22.75", "0"])
        // Converted from the other unit: one decimal, none when it is zero.
        XCTAssertEqual([61.2348, 132.2772, 44.99].map(Format.weight), ["61.2", "132.3", "45"])
    }

    func testLastSetHistoryAndDoneTextKeepHalfAndQuarterWeights() {
        func text(_ value: Double, _ unit: WeightUnit) -> String {
            LoggedSetScoring(exerciseID: "bb-barbell-bench-press", fields: [
                .weight(id: LoggedSetField.totalLoadID, label: "load", value: value, unit: unit),
                .number(id: LoggedSetField.repsID, label: "reps", value: 8),
            ]).resultDisplay(unit: unit)
        }
        XCTAssertEqual(text(102.5, .lbs), "102.5 lb x 8 reps")
        XCTAssertEqual(text(61.25, .kg), "61.25 kg x 8 reps")
        XCTAssertEqual(text(100, .lbs), "100 lb x 8 reps")
    }

    /// Editing a rack of 1.25 plates used to save them as 1.2.
    func testARackOfSmallPlatesSurvivesItsOwnText() throws {
        let parsed = try XCTUnwrap(WeightRack.parse("1.25x4, 2.5, 5"))
        XCTAssertEqual(WeightRack.text(sizes: parsed.sizes, counts: parsed.counts), "1.25x4, 2.5, 5")
        XCTAssertEqual(WeightRack.plateCount(1.25, in: ["1.2": 4]), 4, "saved by an older build")
        let bar = BarbellPlateLayout.Inventory(plates: parsed.sizes, barWeight: 20, counts: ["1.25": 2])
        XCTAssertNotNil(BarbellPlateLayout(totalWeight: 22.5, barWeight: 20, availablePlates: bar.plates, counts: bar.counts))
    }
}
