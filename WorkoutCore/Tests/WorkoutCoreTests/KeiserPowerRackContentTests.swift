import XCTest
@testable import WorkoutCore

final class KeiserPowerRackContentTests: XCTestCase {
    func testShoulderPressMatchesTheGymsLightweightPneumaticBarSetup() throws {
        let exercise = try XCTUnwrap(Catalog.exercise(id: "keiser-standing-shoulder-press"))

        XCTAssertEqual(exercise.name, "Keiser Rack Shoulder Press")
        XCTAssertEqual(exercise.equipment, [.keiser, .barbell, .rack])
        XCTAssertEqual(exercise.progressionType, .load)
        XCTAssertEqual(exercise.load.map(\.id), [LoggedSetField.airLoadID])
        XCTAssertEqual(exercise.load.first?.step, 1)
        XCTAssertTrue(exercise.howTo?.localizedCaseInsensitiveContains("lightweight bar") == true)
        XCTAssertTrue(exercise.howTo?.localizedCaseInsensitiveContains("displayed pneumatic resistance") == true)
        XCTAssertTrue(exercise.howTo?.localizedCaseInsensitiveContains("does not use plates") == true)
    }
}
