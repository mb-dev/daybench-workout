import XCTest
@testable import WorkoutCore
@testable import WorkoutFlow

final class MeasurementEntryPeriodTests: XCTestCase {
    private let measuredExerciseID = "practice-butterfly-press"

    @MainActor
    private func makeStartedEngine(isTestWeek: Bool) throws -> (SessionEngine, PlannedItem) {
        SessionStateStore.clear()
        let exercise = try XCTUnwrap(Catalog.exercise(id: measuredExerciseID))
        let item = PlannedItem(
            id: "measured-tempo",
            round: 1,
            role: .work,
            exerciseID: exercise.id,
            exerciseName: exercise.name,
            prescription: .tempo
        )
        let plan = SessionPlan(
            dayID: isTestWeek ? "test-week" : "normal-week",
            dayName: isTestWeek ? "Test Week" : "Normal Week",
            category: .mobility,
            wave: 1,
            isTestWeek: isTestWeek,
            roundStyle: .circuit,
            items: [item]
        )
        let engine = SessionEngine()
        XCTAssertTrue(engine.start(plan: plan))
        return (engine, item)
    }

    @MainActor
    func testNormalWeekEntryEditorOmitsMeasurementFields() throws {
        let (engine, item) = try makeStartedEngine(isTestWeek: false)

        let fieldIDs = engine.entryEditorModel(for: item).fields.map(\.id)

        XCTAssertFalse(fieldIDs.contains(ExerciseEntryEditorFieldID.measurement(nil)))
        XCTAssertFalse(fieldIDs.contains(ExerciseEntryEditorFieldID.measurement(.left)))
        XCTAssertFalse(fieldIDs.contains(ExerciseEntryEditorFieldID.measurement(.right)))
    }

    @MainActor
    func testTestWeekEntryEditorIncludesMeasurementFields() throws {
        let (engine, item) = try makeStartedEngine(isTestWeek: true)

        let fieldIDs = engine.entryEditorModel(for: item).fields.map(\.id)

        XCTAssertTrue(fieldIDs.contains(ExerciseEntryEditorFieldID.measurement(nil)))
    }

    @MainActor
    func testNormalWeekMeasurementMutationsAreIgnored() throws {
        let (engine, item) = try makeStartedEngine(isTestWeek: false)

        engine.setMeasurement("7", side: nil, for: item.id)

        XCTAssertEqual(engine.entry(for: item.id).measurementText, "")
    }

    @MainActor
    func testTestWeekMeasurementMutationsAreAccepted() throws {
        let (engine, item) = try makeStartedEngine(isTestWeek: true)

        engine.setMeasurement("7", side: nil, for: item.id)

        XCTAssertEqual(engine.entry(for: item.id).measurementText, "7")
    }
}
