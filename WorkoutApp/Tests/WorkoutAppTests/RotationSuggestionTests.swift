import XCTest
import WorkoutCore
import WorkoutFlow
@testable import WorkoutApp

/// Tests the app-side history adapter for early rotation suggestions.
final class RotationSuggestionTests: XCTestCase {
    func testEarlyRotationSuggestionOnlyCountsMatchingExerciseStrengthSets() {
        func strengthSet(day: Int, load: Double, reps: Double) -> LoggedSet {
            LoggedSet(
                date: Date(timeIntervalSince1970: TimeInterval(day * 86_400)),
                exerciseID: "front-squat",
                exerciseName: "Barbell Back Squat",
                patternID: "squat",
                pattern: "Squat",
                fields: [
                    .weight(id: LoggedSetField.totalLoadID, label: "load", value: load, unit: .lbs),
                    .number(id: LoggedSetField.repsID, label: "reps", value: reps),
                ]
            )
        }

        // Three exposures, load flat and reps flat -> stalled.
        let stalledSets = [
            strengthSet(day: 0, load: 185, reps: 5),
            strengthSet(day: 7, load: 185, reps: 5),
            strengthSet(day: 14, load: 185, reps: 5),
            // A different exercise's set shouldn't factor in at all.
            strengthSet(day: 14, load: 999, reps: 20),
        ]
        // The stray "different exercise" set above actually reuses the
        // same exerciseID, so give it a distinct one to prove filtering.
        stalledSets[3].exerciseID = "barbell-back-squat"

        XCTAssertTrue(EarlyRotationSuggestion.isStalled(exerciseID: "front-squat", in: stalledSets))
        XCTAssertFalse(EarlyRotationSuggestion.isStalled(exerciseID: "barbell-back-squat", in: stalledSets), "only one exposure for front-squat, not enough to call it stalled")

        let improvingSets = [
            strengthSet(day: 0, load: 185, reps: 5),
            strengthSet(day: 7, load: 190, reps: 5),
            strengthSet(day: 14, load: 195, reps: 5),
        ]
        XCTAssertFalse(EarlyRotationSuggestion.isStalled(exerciseID: "front-squat", in: improvingSets))
    }
}
