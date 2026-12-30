import XCTest
@testable import WorkoutCore
@testable import WorkoutFlow

final class LoggedSetDisplayTests: XCTestCase {
    @MainActor
    func testLoadedTempoResultKeepsTargetRepsWhileUsingCanonicalLoad() {
        let set = LoggedSet(
            exerciseID: "practice-blade-raise",
            exerciseName: "Shoulder Blade Raise",
            patternID: "scapular",
            pattern: "Scapular",
            fields: [
                .weight(id: LoggedSetField.totalLoadID, label: "load", value: 5, unit: .lbs),
                .number(id: LoggedSetField.repsID, label: "reps", value: 6),
            ],
            side: .left,
            targetReps: 6
        )

        XCTAssertEqual(set.displayResultText(unit: .lbs), "5 lb each · 6/6 reps")
    }

    /// "40 lb each", not "40 lb each load".
    @MainActor
    func testAPairOfDumbbellsNeedsNoOtherWord() {
        let set = LoggedSet(
            exerciseID: "practice-blade-raise", exerciseName: "Shoulder Blade Raise", patternID: "scapular", pattern: "Scapular",
            fields: [
                .weight(id: LoggedSetField.totalLoadID, label: "load", value: 5, unit: .lbs),
                .number(id: LoggedSetField.repsID, label: "reps", value: 6),
            ]
        )
        XCTAssertEqual(set.displayPills(unit: .lbs).map { "\($0.value) \($0.label)" }, ["5 lb each ", "6 reps"])
    }

    @MainActor
    func testDisplayPillsExposeCatalogLoadPlaceholderForEditableCompletedRows() {
        let set = LoggedSet(
            exerciseID: "practice-blade-raise",
            exerciseName: "Shoulder Blade Raise",
            patternID: "scapular",
            pattern: "Scapular",
            fields: [
                .number(id: LoggedSetField.repsID, label: "reps", value: 6),
            ],
            side: .left,
            targetReps: 6
        )

        let pills = set.displayPills(unit: .lbs)

        XCTAssertEqual(pills.map(\.id), [
            LoggedSetField.totalLoadID,
            LoggedSetField.repsID,
        ])
        XCTAssertEqual(pills.first?.label, "load")
        XCTAssertEqual(pills.first?.value, "—")
        XCTAssertEqual(pills.first?.isPlaceholder, true)
        XCTAssertEqual(pills.last?.value, "6")
    }

    @MainActor
    func testDisplayPillsUseTotalPlusSplitForKeiserStyleLoads() {
        let set = LoggedSet(
            exerciseID: "keiser-press",
            exerciseName: "Keiser Press",
            patternID: "press",
            pattern: "Press",
            fields: [
                .weight(id: LoggedSetField.ironLoadID, label: "Iron", value: 20, unit: .lbs),
                .weight(id: LoggedSetField.airLoadID, label: "Air", value: 30, unit: .lbs),
                .number(id: LoggedSetField.repsID, label: "reps", value: 5),
            ]
        )

        XCTAssertEqual(set.displayResultText(unit: .lbs), "50 lb x 5 reps")
        XCTAssertEqual(set.displayPills(unit: .lbs).map { "\($0.label):\($0.value)" }, [
            "load:50 lb",
            "split:Iron 20 lb + Air 30 lb",
            "reps:5",
        ])
    }
}
