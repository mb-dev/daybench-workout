import SwiftData
import XCTest
@testable import WorkoutCore
@testable import WorkoutFlow

/// What a person logged stays: after a restart, and until they remove it.
@MainActor
final class KeepLoggedSetsTests: XCTestCase {
    private var calendar: Calendar { HeldTimeFixtures.calendar }

    private func monday() -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 1, day: 5, hour: 12))!
    }

    private func setsBySets() throws -> ScenarioDriver {
        let driver = ScenarioDriver(anchorDate: monday(), calendar: calendar, programID: "bodybuilding-starter")
        XCTAssertTrue(driver.startTodaysWorkout())
        return driver
    }

    private func log(_ driver: ScenarioDriver, load: Double = 60, reps: Double = 8) throws -> PlannedItem {
        let engine = driver.engine
        while engine.phase == .rest { engine.skipCurrentStep() }
        let item = try XCTUnwrap(engine.currentItem)
        for field in engine.targets.loadFields(for: item, exercise: engine.exercise(for: item)) {
            engine.setLoad(load, field: field.id, for: item.id)
        }
        engine.setEffort(reps, for: item.id)
        engine.confirmEntry(for: item)
        return item
    }

    /// "End workout" on the question after a restart, reached the same way
    /// the app reaches it, without the one shared slot tests also write.
    private func endAfterRestart(_ driver: ScenarioDriver) throws -> SessionReapResult {
        driver.engine.reapInFlight(state: try XCTUnwrap(driver.engine.state))
    }

    // MARK: - After a restart

    func testEndingAfterARestartKeepsTheOneLoggedSet() throws {
        let driver = try setsBySets()
        _ = try log(driver, load: 60, reps: 9)
        guard case .finalizedPartial = try endAfterRestart(driver) else { return XCTFail("the set was dropped") }

        let session = try XCTUnwrap(driver.fetchSessions().first)
        XCTAssertTrue(session.isComplete)
        XCTAssertEqual(session.loggedSets.map(\.reps), [9])
        XCTAssertTrue(session.endedEarly)
    }

    /// A circuit writes its round when the last station is done. A set
    /// confirmed before that lives only in the saved state.
    func testASetOfAnUnfinishedRoundIsKeptToo() throws {
        let driver = ScenarioDriver(anchorDate: monday(), calendar: calendar)
        XCTAssertTrue(driver.startTodaysWorkout())
        while driver.engine.phase != .superset { driver.engine.skipCurrentStep() }
        XCTAssertGreaterThan(driver.stationItems().count, 1)
        XCTAssertTrue(driver.logSet(slot: 0, load: 40, reps: 7))
        XCTAssertTrue(driver.fetchLoggedSets().isEmpty, "not written yet")

        guard case .finalizedPartial = try endAfterRestart(driver) else { return XCTFail("the set was dropped") }
        XCTAssertEqual(driver.fetchLoggedSets().map(\.reps), [7])
        let session = try XCTUnwrap(driver.fetchSessions().first)
        XCTAssertTrue(session.isComplete)
        XCTAssertEqual(session.loggedSets.count, 1)
    }

    func testAWorkoutWithNothingLoggedDisappears() throws {
        let driver = try setsBySets()
        XCTAssertEqual(try endAfterRestart(driver), .deleted)
        XCTAssertTrue(driver.fetchSessions().isEmpty)
    }

    // MARK: - The last set, in the number pad

    func testLaterExercisesOfferTheirLastSetToo() throws {
        let driver = try setsBySets()
        let first = try log(driver)
        var item = first
        while item.exerciseID == first.exerciseID { item = try log(driver, load: 70, reps: 10) }
        // `item` was the second exercise's first set.
        while driver.engine.phase == .rest { driver.engine.skipCurrentStep() }
        let next = try XCTUnwrap(driver.engine.currentItem)
        XCTAssertEqual(next.exerciseID, item.exerciseID)
        let last = try XCTUnwrap(driver.engine.entryEditorModel(for: next).presets.first { $0.id == "last-set" })
        XCTAssertEqual(last.label, "Last set")
        XCTAssertEqual(last.effort, 10)
    }

    // MARK: - Removing a set

    func testARemovedSetCanBeBroughtBackDuringTheWorkout() throws {
        let driver = try setsBySets()
        let first = try log(driver, load: 60, reps: 9)
        _ = try log(driver, load: 65, reps: 8)
        let before = driver.fetchLoggedSets().map(\.id).sorted()
        let position = driver.engine.state?.groupIndex

        XCTAssertTrue(driver.engine.removeLoggedSets(for: first))
        XCTAssertEqual(driver.fetchLoggedSets().map(\.reps), [8])
        XCTAssertEqual(driver.engine.state?.groupIndex, position, "the workout stays where it is")
        XCTAssertNil(driver.engine.loggedSet(for: first))
        XCTAssertTrue(driver.engine.canUndoRemoval)
        XCTAssertFalse(driver.engine.canUndoSkip)

        XCTAssertTrue(driver.engine.undoRemoval())
        XCTAssertFalse(driver.engine.canUndoRemoval)
        XCTAssertEqual(driver.fetchLoggedSets().map(\.id).sorted(), before)
        XCTAssertEqual(driver.engine.loggedSet(for: first)?.reps, 9)
        XCTAssertEqual(driver.engine.loggedSet(for: first)?.totalLoad(in: .lbs) ?? 0, 60, accuracy: 0.01)
        XCTAssertEqual(driver.engine.entry(for: first.id).status, .confirmed)
        XCTAssertEqual(driver.fetchSessions().count, 1)
    }

    func testTheWayBackEndsWithTheNextStep() throws {
        let driver = try setsBySets()
        let first = try log(driver)
        XCTAssertTrue(driver.engine.removeLoggedSets(for: first))
        driver.engine.skipCurrentStep()
        XCTAssertFalse(driver.engine.canUndoRemoval)
        XCTAssertFalse(driver.engine.undoRemoval())
        XCTAssertTrue(driver.fetchLoggedSets().isEmpty)
    }

    func testASetOfAFinishedWorkoutCanBeRemovedAndBroughtBack() throws {
        let driver = try setsBySets()
        try driveSetsBySets(driver)
        let session = try XCTUnwrap(driver.fetchSessions().first)
        let context = try XCTUnwrap(driver.engine.modelContext)
        let set = try XCTUnwrap(session.loggedSets.first)
        let (id, round, planned, date) = (set.id, try XCTUnwrap(set.round?.id), set.plannedItemID, set.date)
        let (sets, rounds) = (session.loggedSets.count, session.rounds.count)

        let service = LoggedSetCorrectionService(modelContext: context)
        let removed = try service.remove([set])
        XCTAssertEqual(session.loggedSets.count, sets - 1)
        XCTAssertEqual(session.rounds.count, rounds - 1, "an empty round goes with its set")
        XCTAssertTrue(session.isComplete)

        try service.restore(removed)
        let back = try XCTUnwrap(session.loggedSets.first { $0.id == id })
        XCTAssertEqual(back.round?.id, round)
        XCTAssertEqual(back.plannedItemID, planned)
        XCTAssertEqual(back.date, date)
        XCTAssertEqual(session.loggedSets.count, sets)
        XCTAssertEqual(session.rounds.count, rounds)
    }

    // MARK: - Emptied and unlikely numbers

    private func group(load: Double, reps: Double, exerciseID: String) throws -> LoggedSetEditGroup {
        let exercise = try XCTUnwrap(Catalog.exercise(id: exerciseID))
        let set = LoggedSet(
            exerciseID: exercise.id, exerciseName: exercise.name, patternID: exercise.patternID, pattern: exercise.pattern,
            fields: [
                .weight(id: LoggedSetField.totalLoadID, label: "load", value: load, unit: .lbs, contributesToTotalLoad: true),
                .number(id: LoggedSetField.repsID, label: "reps", value: reps),
            ]
        )
        return try XCTUnwrap(LoggedSetEditGroup(sets: [set], displayUnit: .lbs))
    }

    func testAnEmptiedNumberIsNotSavedAndSaysWhy() throws {
        let group = try group(load: 60, reps: 8, exerciseID: "bb-barbell-row")
        let effort = LoggedSetEditFieldID.field(LoggedSetField.repsID)
        let load = LoggedSetEditFieldID.field(LoggedSetField.totalLoadID)
        var drafts = group.editorDrafts(displayUnit: .lbs)
        XCTAssertNil(group.problem(drafts: drafts, displayUnit: .lbs))

        drafts[effort] = ""
        XCTAssertEqual(group.problem(drafts: drafts, displayUnit: .lbs), "Type the reps to save this set.")
        drafts[effort] = "0"
        XCTAssertNotNil(group.problem(drafts: drafts, displayUnit: .lbs))
        drafts[effort] = "7.5"
        XCTAssertNotNil(group.problem(drafts: drafts, displayUnit: .lbs))
        drafts[effort] = "9"
        drafts[load] = "60+"
        XCTAssertNotNil(group.problem(drafts: drafts, displayUnit: .lbs), "half a sum")
        drafts[load] = ""
        XCTAssertNotNil(group.problem(drafts: drafts, displayUnit: .lbs))
        drafts[load] = "62.5"
        XCTAssertNil(group.problem(drafts: drafts, displayUnit: .lbs))
    }

    /// Added weight on a pull-up may be taken away: then none was used.
    func testAnOptionalWeightCanBeEmptied() throws {
        let optional = try XCTUnwrap(Catalog.exercises.first {
            $0.category == .strength && $0.load.contains { $0.id == LoggedSetField.totalLoadID && $0.isOptional }
        })
        let set = LoggedSet(
            exerciseID: optional.id, exerciseName: optional.name, patternID: optional.patternID, pattern: optional.pattern,
            fields: [
                .weight(id: LoggedSetField.totalLoadID, label: "added", value: 20, unit: .lbs, contributesToTotalLoad: true),
                .number(id: LoggedSetField.repsID, label: "reps", value: 5),
            ]
        )
        let group = try XCTUnwrap(LoggedSetEditGroup(sets: [set], displayUnit: .lbs))
        var drafts = group.editorDrafts(displayUnit: .lbs)
        drafts[LoggedSetEditFieldID.field(LoggedSetField.totalLoadID)] = ""
        XCTAssertNil(group.problem(drafts: drafts, displayUnit: .lbs))
        set.applyEdit(fieldDrafts: drafts, displayUnit: .lbs)
        XCTAssertEqual(set.totalLoad(in: .lbs), 0)
        XCTAssertEqual(set.reps, 5)
    }

    // MARK: - The number that was tapped

    func testEachNumberOnTheCardBelongsToACellOfThePad() throws {
        let driver = try setsBySets()
        let item = try log(driver)
        while driver.engine.phase == .rest { driver.engine.skipCurrentStep() }
        let current = try XCTUnwrap(driver.engine.currentItem)
        XCTAssertEqual(current.exerciseID, item.exerciseID)
        let cells = Set(driver.engine.entryEditorModel(for: current).valueFields.map(\.id))
        let row = try XCTUnwrap(driver.engine.rows.compactMap { row -> ExerciseRowModel? in
            if case .exercise(let model) = row, model.itemID == current.id { return model }
            return nil
        }.first)
        XCTAssertEqual(row.pills.count, 2)
        for pill in row.pills {
            XCTAssertTrue(cells.contains(pill.editorFieldID), "\(pill.id) opens nothing in \(cells)")
        }
    }

    // MARK: - The rest

    func testARestCanBeMadeLongerAndShorter() throws {
        let driver = try setsBySets()
        _ = try log(driver)
        let engine = driver.engine
        XCTAssertEqual(engine.phase, .rest)
        let total = engine.restTotalSeconds
        engine.adjustRest(by: 30)
        XCTAssertEqual(engine.restSecondsRemaining, total + 30)
        engine.adjustRest(by: -15)
        XCTAssertEqual(engine.restSecondsRemaining, total + 15)
        while engine.phase == .rest { engine.adjustRest(by: -15) }
        XCTAssertEqual(engine.phase, .exercise, "taking away the last seconds ends it")
        _ = try log(driver)
        XCTAssertEqual(engine.restTotalSeconds, total, "the next rest is its own")
    }
}
