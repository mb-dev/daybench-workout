import XCTest
@testable import WorkoutCore
@testable import WorkoutFlow

final class LoggedSetEditingTests: XCTestCase {
    func testNumericEntryExpressionAddsPlateMath() {
        XCTAssertEqual(NumericExpression.parse("135+30"), .valid(165))
        XCTAssertEqual(NumericExpression.parse("45 + 25 + 2.5"), .valid(72.5))
        XCTAssertEqual(NumericExpression.parse("(45×2)+10÷2-5"), .valid(90))
        XCTAssertEqual(NumericExpression.parse("135+"), .incomplete)
        XCTAssertEqual(NumericExpression.parse("("), .incomplete)
        XCTAssertEqual(NumericExpression.parse("nope"), .invalid)
        XCTAssertEqual(NumericExpression.parse("10÷0"), .invalid)
    }

    @MainActor
    func testExerciseCorrectionPreservesSetAndUpdatesHistoryGroupingFields() throws {
        let set = LoggedSet(
            exerciseID: "bb-incline-barbell-press",
            exerciseName: "Machine Chest Press",
            patternID: "horizontal-push",
            pattern: "Horizontal Push",
            fields: [.weight(id: LoggedSetField.totalLoadID, label: "load", value: 50, unit: .lbs)]
        )
        let shoulderPress = try XCTUnwrap(Catalog.exercise(id: "bb-barbell-overhead-press"))
        let originalID = set.id

        set.applyExerciseCorrection(shoulderPress)

        XCTAssertEqual(set.id, originalID)
        XCTAssertEqual(set.exerciseID, shoulderPress.id)
        XCTAssertEqual(set.exerciseName, shoulderPress.name)
        XCTAssertEqual(set.patternID, shoulderPress.patternID)
        XCTAssertEqual(set.pattern, shoulderPress.pattern)
        XCTAssertEqual(set.totalLoad(in: .lbs), 50)
    }

    @MainActor
    func testFieldDraftEditRewritesOnlyLoadAndRepFields() {
        let set = LoggedSet(
            exerciseID: "bike",
            exerciseName: "Bike",
            patternID: "conditioning",
            pattern: "Conditioning",
            fields: [
                .weight(id: LoggedSetField.totalLoadID, label: "load", value: 40, unit: .kg),
                .number(id: LoggedSetField.repsID, label: "reps", value: 8),
                .number(id: "rpe", label: "RPE", value: 7),
            ],
            note: "keep",
            measurementLabel: "distance",
            measurementValue: 2.5,
            measurementUnit: "mi"
        )

        set.applyEdit(
            fieldDrafts: [
                LoggedSetEditFieldID.field(LoggedSetField.totalLoadID): "100",
                LoggedSetEditFieldID.field(LoggedSetField.repsID): "12",
                LoggedSetEditFieldID.field("rpe"): "10",
                LoggedSetEditFieldID.measurement: "3.1",
            ],
            displayUnit: .lbs
        )

        XCTAssertEqual(set.fields.first { $0.id == LoggedSetField.totalLoadID }?.weightValue, LoggedWeight(value: 100, unit: .lbs))
        XCTAssertEqual(set.fields.first { $0.id == LoggedSetField.repsID }?.numberValue, 12)
        XCTAssertEqual(set.fields.first { $0.id == "rpe" }?.numberValue, 7)
        XCTAssertEqual(set.measurementValue, 3.1)
        XCTAssertEqual(set.measurementUnit, "mi")
        XCTAssertEqual(set.note, "keep")
    }

    @MainActor
    func testEditorFieldsExposeLoadRepAndMeasurementFields() {
        let set = LoggedSet(
            exerciseID: "hip-airplane",
            exerciseName: "Hip Airplane",
            patternID: "mobility",
            pattern: "Mobility",
            fields: [
                .weight(id: LoggedSetField.assistanceLoadID, label: "assist", value: 10, unit: .lbs, contributesToTotalLoad: false),
                .number(id: LoggedSetField.repsID, label: "reps", value: 3),
                .number(id: LoggedSetField.firstSetRepsID, label: "first set", value: 2),
                .number(id: "rpe", label: "RPE", value: 6),
            ],
            side: .left,
            targetReps: 4,
            measurementLabel: "range",
            measurementValue: -2,
            measurementUnit: "in"
        )

        let drafts = set.editorDrafts(displayUnit: .lbs)
        let fields = set.editorFields(drafts: drafts, displayUnit: .lbs)

        XCTAssertEqual(fields.map(\.id), [
            LoggedSetEditFieldID.field(LoggedSetField.assistanceLoadID),
            LoggedSetEditFieldID.field(LoggedSetField.repsID),
            LoggedSetEditFieldID.field(LoggedSetField.firstSetRepsID),
            LoggedSetEditFieldID.measurement,
        ])
        XCTAssertEqual(drafts[LoggedSetEditFieldID.field(LoggedSetField.assistanceLoadID)], "10")
        XCTAssertEqual(drafts[LoggedSetEditFieldID.field(LoggedSetField.repsID)], "3")
        XCTAssertEqual(drafts[LoggedSetEditFieldID.field(LoggedSetField.firstSetRepsID)], "2")
        XCTAssertNil(drafts[LoggedSetEditFieldID.field("rpe")])
        XCTAssertEqual(drafts[LoggedSetEditFieldID.measurement], "-2")
    }

    /// A result missed during the workout can be added afterwards.
    @MainActor
    func testEverySessionMeasurementCanBeAddedToASetLoggedWithoutOne() {
        let set = LoggedSet(
            exerciseID: "practice-fold-check",
            exerciseName: "Fold Reach Check",
            patternID: "pike",
            pattern: "Pike",
            fields: [.number(id: LoggedSetField.repsID, label: "reps", value: 1)]
        )
        let drafts = set.editorDrafts(displayUnit: .lbs)
        XCTAssertEqual(drafts[LoggedSetEditFieldID.measurement], "")
        XCTAssertEqual(
            set.editorFields(drafts: drafts, displayUnit: .lbs).last?.id,
            LoggedSetEditFieldID.measurement
        )

        set.applyEdit(fieldDrafts: [LoggedSetEditFieldID.measurement: "9"], displayUnit: .lbs)
        XCTAssertEqual(set.measurementValue, 5, "clamped to the 1-5 scale")
        XCTAssertEqual(set.measurementLabel, "Fold Reach")
        XCTAssertEqual(set.measurementUnit, "1-5")

        set.applyEdit(fieldDrafts: [LoggedSetEditFieldID.measurement: ""], displayUnit: .lbs)
        XCTAssertNil(set.measurementValue, "an emptied result is taken away, not kept behind an empty field")
    }

    @MainActor
    func testCatalogLoadedTempoSetCanAddMissingWeightAfterCompletion() {
        let set = LoggedSet(
            exerciseID: "practice-upper-back-arch",
            exerciseName: "Shoulder Blade Raise",
            patternID: "scapular",
            pattern: "Scapular",
            fields: [
                .number(id: LoggedSetField.repsID, label: "reps", value: 6),
            ],
            side: .left,
            targetReps: 6
        )

        let drafts = set.editorDrafts(displayUnit: .lbs)
        let fields = set.editorFields(drafts: drafts, displayUnit: .lbs)

        XCTAssertEqual(fields.map(\.id), [
            LoggedSetEditFieldID.field(LoggedSetField.totalLoadID),
            LoggedSetEditFieldID.field(LoggedSetField.repsID),
        ])
        XCTAssertEqual(fields.first?.label, "load (lb)")
        XCTAssertEqual(fields.first?.valueText, "-")
        XCTAssertEqual(drafts[LoggedSetEditFieldID.field(LoggedSetField.totalLoadID)], "")

        set.applyEdit(
            fieldDrafts: [
                LoggedSetEditFieldID.field(LoggedSetField.totalLoadID): "5",
                LoggedSetEditFieldID.field(LoggedSetField.repsID): "6",
            ],
            displayUnit: .lbs
        )

        XCTAssertEqual(set.totalLoad(in: .lbs), 5, accuracy: 0.01)
        XCTAssertEqual(set.reps, 6)
        XCTAssertTrue(set.hasEditableLoadField)
    }
}
