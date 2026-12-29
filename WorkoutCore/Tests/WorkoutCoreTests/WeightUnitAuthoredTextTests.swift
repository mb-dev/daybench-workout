import XCTest
@testable import WorkoutCore

final class WeightUnitAuthoredTextTests: XCTestCase {
    func testAuthoredKgRangesDisplayInPoundsForUSLocale() {
        let text = "tempo 2310, 5-8 kg on thighs"

        XCTAssertEqual(
            WeightUnit.localizedAuthoredText(text, displayUnit: .lbs),
            "tempo 2310, 11-18 lbs on thighs"
        )
    }

    func testLoadedButterflyCopyUsesDisplayUnit() throws {
        let exercise = try XCTUnwrap(Catalog.exercise(id: "practice-butterfly-press"))

        XCTAssertEqual(
            exercise.localizedCue(displayUnit: .lbs),
            "Loaded butterfly, 4-13 lbs on thighs. 5 slow reps per set."
        )
        XCTAssertTrue(try XCTUnwrap(exercise.localizedHowTo(displayUnit: .lbs)).contains("rest 4-13 lbs plates"))
    }

    func testWideSquatLoadUsesDisplayUnit() throws {
        let exercise = try XCTUnwrap(Catalog.exercise(id: "practice-wide-squat"))

        XCTAssertTrue(exercise.tracksWeight)
        XCTAssertEqual(exercise.equipment, [.plate])
        XCTAssertEqual(
            exercise.localizedCue(displayUnit: .lbs),
            "Wide squat, 7-22 lbs load. 7 reps per set."
        )
    }

    func testPlanGuidanceNotesUseDisplayUnit() throws {
        let item = PlannedItem(
            id: "a1-r1",
            round: 1,
            role: .work,
            slotID: "a1",
            prescription: .effort(reps: 8...8, note: "tempo 2310, 5-8 kg on thighs")
        )
        let plan = SessionPlan(
            dayID: "test",
            dayName: "Test",
            category: .mobility,
            wave: 1,
            isTestWeek: false,
            roundStyle: .circuit,
            items: [item]
        )

        XCTAssertEqual(
            plan.guidanceText(for: item, displayUnit: .lbs),
            "1×8 · wave 1/4 · tempo 2310, 11-18 lbs on thighs"
        )
    }

    func testAuthoredPoundTextDisplaysInKilogramsForMetricLocale() {
        let text = "Home day - one KB, up to 40 lb, 1 lb steps"

        XCTAssertEqual(
            WeightUnit.localizedAuthoredText(text, displayUnit: .kg),
            "Home day - one KB, up to 18.1 kg, 0.5 kg steps"
        )
    }
}
