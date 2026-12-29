import XCTest
@testable import WorkoutCore
@testable import WorkoutFlow

/// The result-entry sheet's model: where the keypad starts, what the sheet
/// explains, and which drafts it accepts. `canConfirm` (sheet) and
/// `hasRequiredEntryValues` (engine) must never disagree.
@MainActor
final class ExerciseEntryEditorModelTests: XCTestCase {
    private let measuredID = "practice-butterfly-press"

    private func start(
        _ exerciseID: String,
        prescription: Prescription = .effort(reps: 6...8, note: nil),
        isTestWeek: Bool = false
    ) throws -> (SessionEngine, PlannedItem) {
        SessionStateStore.clear()
        let exercise = try XCTUnwrap(Catalog.exercise(id: exerciseID))
        let item = PlannedItem(
            id: "editor-\(exerciseID)",
            round: 1,
            role: .work,
            exerciseID: exercise.id,
            exerciseName: exercise.name,
            prescription: prescription
        )
        let plan = SessionPlan(
            dayID: "editor",
            dayName: "Editor",
            category: exercise.category,
            wave: 1,
            isTestWeek: isTestWeek,
            roundStyle: prescription == .tempo ? .circuit : .stations,
            items: [item]
        )
        let engine = SessionEngine()
        XCTAssertTrue(engine.start(plan: plan))
        return (engine, item)
    }

    // MARK: - Starting field

    func testStartingFieldIsTheFirstEmptyRequiredValueNeverTheLevelMenu() throws {
        let (nordic, nordicItem) = try start("band-assisted-reverse-nordic")
        XCTAssertTrue(nordic.entryEditorModel(for: nordicItem).fields.contains { !$0.options.isEmpty }, "precondition: has a level menu")
        XCTAssertEqual(nordic.entryEditorModel(for: nordicItem).selectedFieldID, ExerciseEntryEditorFieldID.effort)

        let (pullUp, pullUpItem) = try start("pull-up")
        XCTAssertEqual(pullUp.entryEditorModel(for: pullUpItem).selectedFieldID, ExerciseEntryEditorFieldID.effort,
                       "assist/added are both optional, so reps is what's missing")

        let (extensionEngine, extensionItem) = try start("back-extension-bodyweight")
        XCTAssertEqual(extensionEngine.entryEditorModel(for: extensionItem).selectedFieldID, ExerciseEntryEditorFieldID.effort)
    }

    func testStartingFieldFollowsWhatIsStillMissingOnALoadedLift() throws {
        let (engine, item) = try start("front-squat")
        let loadID = ExerciseEntryEditorFieldID.load(LoggedSetField.totalLoadID)
        XCTAssertEqual(engine.entryEditorModel(for: item).selectedFieldID, loadID)

        engine.setLoad(225, field: LoggedSetField.totalLoadID, for: item.id)
        XCTAssertEqual(engine.entryEditorModel(for: item).selectedFieldID, ExerciseEntryEditorFieldID.effort)

        engine.setEffort(5, for: item.id)
        XCTAssertEqual(engine.entryEditorModel(for: item).selectedFieldID, ExerciseEntryEditorFieldID.effort,
                       "everything filled: reps, the value that changes set to set")
    }

    func testStartingFieldWithNoEffortCellIsTheFirstValueCell() {
        let fields = [
            ExerciseEntryEditorField(id: "progressionOption", label: "level", valueText: "A", options: [.init(id: "a", label: "A")]),
            ExerciseEntryEditorField(id: "measurement", label: "m", valueText: "4"),
        ]
        XCTAssertEqual(LiveExerciseEntryEditorModel.startingFieldID(for: fields), "measurement")
    }

    func testTempoDrillWithNothingToRecordHasNoValueFields() throws {
        let (engine, item) = try start("practice-sole-roll", prescription: .tempo)
        let model = engine.entryEditorModel(for: item)
        XCTAssertTrue(model.fields.isEmpty)
        XCTAssertTrue(model.valueFields.isEmpty)
        XCTAssertTrue(model.canConfirm)
    }

    // MARK: - Measurement subtitle

    func testMeasurementIsNamedInASubtitleOnlyWhenTaken() throws {
        let measurement = try XCTUnwrap(Catalog.exercise(id: measuredID)?.measurement)
        let expected = "\(measurement.label) (\(measurement.unit)) · \(measurement.prompt)"

        let (test, testItem) = try start(measuredID, prescription: .tempo, isTestWeek: true)
        XCTAssertTrue(test.entryEditorModel(for: testItem).subtitles.contains(expected))

        let (normal, normalItem) = try start(measuredID, prescription: .tempo, isTestWeek: false)
        XCTAssertFalse(normal.entryEditorModel(for: normalItem).subtitles.contains(expected))
    }

    // MARK: - Draft validation

    func testNegativeResultsAreNotAppliedToLoadOrEffort() throws {
        let (engine, item) = try start("front-squat")
        let loadID = ExerciseEntryEditorFieldID.load(LoggedSetField.totalLoadID)
        engine.applyEntryEditorDraft(fieldID: loadID, draft: "135", for: item)
        engine.applyEntryEditorDraft(fieldID: ExerciseEntryEditorFieldID.effort, draft: "6", for: item)

        engine.applyEntryEditorDraft(fieldID: loadID, draft: "100-200", for: item)
        engine.applyEntryEditorDraft(fieldID: ExerciseEntryEditorFieldID.effort, draft: "2-5", for: item)

        let entry = engine.entry(for: item.id)
        XCTAssertEqual(entry.loads[LoggedSetField.totalLoadID], 135)
        XCTAssertEqual(entry.effort, 6)
    }

    func testEffortMustBeWholeButLoadMayBeFractional() throws {
        let (engine, item) = try start("front-squat")
        let loadID = ExerciseEntryEditorFieldID.load(LoggedSetField.totalLoadID)
        engine.applyEntryEditorDraft(fieldID: ExerciseEntryEditorFieldID.effort, draft: "7", for: item)

        engine.applyEntryEditorDraft(fieldID: ExerciseEntryEditorFieldID.effort, draft: "7.5", for: item)
        engine.applyEntryEditorDraft(fieldID: ExerciseEntryEditorFieldID.effort, draft: "15÷2", for: item)
        XCTAssertEqual(engine.entry(for: item.id).effort, 7, "non-whole results leave the previous reps")

        engine.applyEntryEditorDraft(fieldID: ExerciseEntryEditorFieldID.effort, draft: "3+3", for: item)
        XCTAssertEqual(engine.entry(for: item.id).effort, 6)
        engine.applyEntryEditorDraft(fieldID: loadID, draft: "132.5", for: item)
        XCTAssertEqual(engine.entry(for: item.id).loads[LoggedSetField.totalLoadID], 132.5)
    }

    func testFirstSetMustBeWholeAndNonNegative() throws {
        let (engine, item) = try start("front-squat", prescription: .restPause(firstSet: 8...12, total: 18...30, note: nil))
        engine.applyEntryEditorDraft(fieldID: ExerciseEntryEditorFieldID.firstSet, draft: "10", for: item)
        engine.applyEntryEditorDraft(fieldID: ExerciseEntryEditorFieldID.firstSet, draft: "10.5", for: item)
        engine.applyEntryEditorDraft(fieldID: ExerciseEntryEditorFieldID.firstSet, draft: "5-9", for: item)
        XCTAssertEqual(engine.entry(for: item.id).firstSetEffort, 10)
    }

    func testMeasurementStoresTheEvaluatedNumberNotTheExpression() throws {
        let (engine, item) = try start(measuredID, prescription: .tempo, isTestWeek: true)
        let id = ExerciseEntryEditorFieldID.measurement(nil)

        engine.applyEntryEditorDraft(fieldID: id, draft: "5+2", for: item)
        XCTAssertEqual(engine.entry(for: item.id).measurementText, "7")

        engine.applyEntryEditorDraft(fieldID: id, draft: "7+", for: item)
        XCTAssertEqual(engine.entry(for: item.id).measurementText, "7", "an unfinished expression is not applied")

        engine.applyEntryEditorDraft(fieldID: id, draft: "5÷2", for: item)
        XCTAssertEqual(engine.entry(for: item.id).measurementText, "2.5")

        engine.applyEntryEditorDraft(fieldID: id, draft: "", for: item)
        XCTAssertEqual(engine.entry(for: item.id).measurementText, "", "an empty draft clears it")
    }

    func testNegativeMeasurementsStayEnterable() throws {
        // Content has measurements with a negative minimum (e.g. -12 in).
        let (engine, item) = try start("practice-roll-down", prescription: .tempo, isTestWeek: true)
        let measurement = try XCTUnwrap(Catalog.exercise(id: item.exerciseID ?? "")?.measurement)
        XCTAssertLessThan(measurement.range.lowerBound, 0)

        engine.applyEntryEditorDraft(fieldID: ExerciseEntryEditorFieldID.measurement(nil), draft: "5-12", for: item)

        XCTAssertEqual(engine.entry(for: item.id).measurementText, "-7")
        XCTAssertNil(engine.entryEditorModel(for: item).validationMessage)
    }

    // MARK: - Validation vs. the engine

    func testOutOfRangeMeasurementBlocksConfirmAndEngineAgrees() throws {
        let (engine, item) = try start(measuredID, isTestWeek: true)
        let measurement = try XCTUnwrap(Catalog.exercise(id: measuredID)?.measurement)
        engine.setLoad(10, field: LoggedSetField.totalLoadID, for: item.id)
        engine.setEffort(5, for: item.id)

        engine.applyEntryEditorDraft(fieldID: ExerciseEntryEditorFieldID.measurement(nil), draft: "5", for: item)
        var model = engine.entryEditorModel(for: item)
        XCTAssertNil(model.validationMessage)
        XCTAssertTrue(model.canConfirm)
        XCTAssertTrue(engine.hasRequiredEntryValues(item))

        let tooHigh = Format.compact(measurement.range.upperBound + 1)
        engine.applyEntryEditorDraft(fieldID: ExerciseEntryEditorFieldID.measurement(nil), draft: tooHigh, for: item)
        model = engine.entryEditorModel(for: item)
        XCTAssertEqual(
            model.validationMessage,
            "\(measurement.label) is scored \(Format.compact(measurement.range.lowerBound))–\(Format.compact(measurement.range.upperBound))."
        )
        XCTAssertFalse(model.canConfirm)
        XCTAssertFalse(engine.hasRequiredEntryValues(item))
    }

    func testRestPauseTotalBelowFirstSetBlocksConfirmAndEngineAgrees() throws {
        let (engine, item) = try start("front-squat", prescription: .restPause(firstSet: 8...12, total: 18...30, note: nil))
        engine.setLoad(135, field: LoggedSetField.totalLoadID, for: item.id)
        engine.setFirstSetEffort(12, for: item.id)
        engine.setEffort(10, for: item.id)

        var model = engine.entryEditorModel(for: item)
        XCTAssertEqual(model.validationMessage, "RP total includes the first set, so it can't be lower.")
        XCTAssertFalse(model.canConfirm)
        XCTAssertFalse(engine.hasRequiredEntryValues(item))

        engine.setEffort(20, for: item.id)
        model = engine.entryEditorModel(for: item)
        XCTAssertNil(model.validationMessage)
        XCTAssertTrue(model.canConfirm)
        XCTAssertTrue(engine.hasRequiredEntryValues(item))
    }
}
