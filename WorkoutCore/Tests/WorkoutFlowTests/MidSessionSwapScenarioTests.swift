import XCTest
@testable import WorkoutFlow
@testable import WorkoutCore

/// Swapping a slot's exercise mid-session (the same control the giant-set
/// card's "Swap" button exposes) and then logging/completing the round
/// must persist the *swapped-to* exercise, not the one the slot started
/// the session with.
final class MidSessionSwapScenarioTests: XCTestCase {
    override func tearDown() {
        SessionStateStore.clear()
        super.tearDown()
    }

    private var utcCalendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        calendar.firstWeekday = 2
        return calendar
    }

    private func date(year: Int, month: Int, day: Int) -> Date {
        utcCalendar.date(from: DateComponents(year: year, month: month, day: day))!
    }

    @MainActor
    func testFirstSetValuesPrefillLaterSetsWithoutPriorHistory() throws {
        let driver = ScenarioDriver(anchorDate: date(year: 2026, month: 1, day: 5), calendar: utcCalendar)
        XCTAssertTrue(driver.startTodaysWorkout())
        let first = try XCTUnwrap(driver.currentSession().stationItems.first)
        let slotID = try XCTUnwrap(first.slotID)
        let later = try XCTUnwrap(
            driver.engine.plan?.items.first { item in
                item.role == .work && item.slotID == slotID && item.round > first.round
            }
        )

        driver.engine.setLoad(165, field: LoggedSetField.totalLoadID, for: first.id)
        driver.engine.setEffort(8, for: first.id)

        XCTAssertEqual(driver.engine.entry(for: later.id).loads[LoggedSetField.totalLoadID], 165)
        XCTAssertEqual(driver.engine.entry(for: later.id).effort, 8)
    }

    @MainActor
    func testCorrectingCompletedSetExerciseChangesLaterSetsInThatSlot() throws {
        let driver = ScenarioDriver(anchorDate: date(year: 2026, month: 1, day: 5), calendar: utcCalendar)
        XCTAssertTrue(driver.startTodaysWorkout())
        let source = try XCTUnwrap(driver.currentSession().stationItems.first)
        let slotID = try XCTUnwrap(source.slotID)
        let replacementID = try XCTUnwrap(source.swapPool.first { $0 != source.exerciseID })

        for index in driver.currentSession().stationItems.indices {
            driver.logSet(slot: index, load: 100, reps: 5)
        }
        driver.completeRound()
        let loggedSet = try XCTUnwrap(driver.engine.loggedSet(for: source))
        let correction = LoggedSetCorrection(
            fieldDrafts: loggedSet.editorDrafts(displayUnit: .lbs),
            displayUnit: .lbs,
            note: loggedSet.note ?? "",
            exerciseID: replacementID
        )
        XCTAssertTrue(driver.engine.correctLoggedSets([loggedSet], for: source, correction: correction))

        let correctedPlan = try XCTUnwrap(driver.engine.plan)
        let correctedSource = try XCTUnwrap(correctedPlan.items.first { $0.id == source.id })
        XCTAssertEqual(correctedSource.exerciseID, replacementID)
        XCTAssertEqual(driver.engine.loggedSet(for: correctedSource)?.id, loggedSet.id)
        let correctedRow = try XCTUnwrap(driver.engine.rows.compactMap { row -> ExerciseRowModel? in
            guard case .exercise(let model) = row, model.itemID == source.id else { return nil }
            return model
        }.first)
        XCTAssertEqual(correctedRow.exerciseID, replacementID)
        XCTAssertEqual(correctedRow.editableSetID, loggedSet.id)
        let laterItems = correctedPlan.items.filter {
            $0.role == .work && $0.slotID == slotID && $0.round > source.round
        }
        XCTAssertFalse(laterItems.isEmpty)
        XCTAssertTrue(laterItems.allSatisfy { $0.exerciseID == replacementID })
    }

    @MainActor
    func testCorrectionSurvivesActiveSessionRestore() throws {
        let driver = ScenarioDriver(anchorDate: date(year: 2026, month: 1, day: 5), calendar: utcCalendar)
        XCTAssertTrue(driver.startTodaysWorkout())
        let source = try XCTUnwrap(driver.currentSession().stationItems.first)
        let replacementID = try XCTUnwrap(source.swapPool.first { $0 != source.exerciseID })
        for index in driver.currentSession().stationItems.indices {
            driver.logSet(slot: index, load: 100, reps: 5)
        }
        driver.completeRound()
        let set = try XCTUnwrap(driver.engine.loggedSet(for: source))
        let correction = LoggedSetCorrection(
            fieldDrafts: set.editorDrafts(displayUnit: .lbs),
            displayUnit: .lbs,
            note: "",
            exerciseID: replacementID
        )
        XCTAssertTrue(driver.engine.correctLoggedSets([set], for: source, correction: correction))
        driver.engine.tickTask?.cancel()

        let restored = SessionEngine(
            clock: driver.clock,
            programStore: driver.programStore,
            announcer: SilentAnnouncer()
        )
        restored.modelContext = driver.modelContext
        XCTAssertTrue(restored.restoreActiveSessionIfNeeded(calendar: utcCalendar))

        let restoredSource = try XCTUnwrap(restored.plan?.items.first { $0.id == source.id })
        XCTAssertEqual(restoredSource.exerciseID, replacementID)
        XCTAssertEqual(restored.loggedSet(for: restoredSource)?.id, set.id)
        restored.tickTask?.cancel()
    }

    @MainActor
    func testCorrectionRejectsIncompatibleEffortAndLoadSchemas() throws {
        let driver = ScenarioDriver(anchorDate: date(year: 2026, month: 1, day: 5), calendar: utcCalendar)
        XCTAssertTrue(driver.startTodaysWorkout())
        let source = try XCTUnwrap(driver.currentSession().stationItems.first)
        for index in driver.currentSession().stationItems.indices {
            driver.logSet(slot: index, load: 100, reps: 5)
        }
        driver.completeRound()
        let set = try XCTUnwrap(driver.engine.loggedSet(for: source))

        for incompatibleID in ["bb-plank", "assisted-chin-up"] {
            let correction = LoggedSetCorrection(
                fieldDrafts: set.editorDrafts(displayUnit: .lbs),
                displayUnit: .lbs,
                note: "",
                exerciseID: incompatibleID
            )
            XCTAssertFalse(driver.engine.correctLoggedSets([set], for: source, correction: correction))
            XCTAssertEqual(driver.engine.plan?.items.first { $0.id == source.id }?.exerciseID, source.exerciseID)
            XCTAssertEqual(set.exerciseID, source.exerciseID)
        }
    }

    @MainActor
    func testCorrectionPersistenceFailureRollsBackHistoryAndLivePlan() throws {
        struct ExpectedFailure: Error {}
        let driver = ScenarioDriver(anchorDate: date(year: 2026, month: 1, day: 5), calendar: utcCalendar)
        XCTAssertTrue(driver.startTodaysWorkout())
        let source = try XCTUnwrap(driver.currentSession().stationItems.first)
        let replacementID = try XCTUnwrap(source.swapPool.first { $0 != source.exerciseID })
        for index in driver.currentSession().stationItems.indices {
            driver.logSet(slot: index, load: 100, reps: 5)
        }
        driver.completeRound()
        let set = try XCTUnwrap(driver.engine.loggedSet(for: source))
        driver.engine.recorder.saveOperation = { _ in throw ExpectedFailure() }
        let correction = LoggedSetCorrection(
            fieldDrafts: set.editorDrafts(displayUnit: .lbs),
            displayUnit: .lbs,
            note: "",
            exerciseID: replacementID
        )

        XCTAssertFalse(driver.engine.correctLoggedSets([set], for: source, correction: correction))

        XCTAssertEqual(driver.engine.plan?.items.first { $0.id == source.id }?.exerciseID, source.exerciseID)
        let persisted = try XCTUnwrap(driver.fetchLoggedSets().first { $0.id == set.id })
        XCTAssertEqual(persisted.exerciseID, source.exerciseID)
    }

    @MainActor
    func testSwappingASlotPersistsTheSwappedExerciseNotTheOriginal() throws {
        let calendar = utcCalendar
        let start = date(year: 2026, month: 1, day: 5) // Monday
        let driver = ScenarioDriver(anchorDate: start, calendar: calendar)

        XCTAssertTrue(driver.startTodaysWorkout())
        let originalItem = try XCTUnwrap(driver.currentSession().stationItems.first)
        let originalExerciseID = try XCTUnwrap(originalItem.exerciseID)

        // Pick a genuinely different option to swap to — the swap pool
        // always includes the slot's own current exercise, so this only
        // proves the scenario if there's a real alternative on offer.
        let swapTarget = try XCTUnwrap(
            originalItem.swapPool.first { $0 != originalExerciseID },
            "slot 0 should offer at least one real alternative to swap to"
        )

        driver.swapExercise(slot: 0, to: swapTarget)
        let afterSwap = try XCTUnwrap(driver.currentSession().stationItems.first)
        XCTAssertEqual(afterSwap.exerciseID, swapTarget)
        XCTAssertNotEqual(afterSwap.exerciseID, originalExerciseID)

        // Log every slot (the swapped one included) and finish the day
        // normally through the same controls every other scenario uses.
        driveCurrentWorkoutToCompletion(driver)
        XCTAssertTrue(driver.endSession())

        let loggedSets = driver.fetchLoggedSets()
        XCTAssertTrue(
            loggedSets.contains { $0.exerciseID == swapTarget },
            "the swapped-to exercise should show up in logged history"
        )
        XCTAssertFalse(
            loggedSets.contains { $0.exerciseID == originalExerciseID },
            "the pre-swap exercise should never have been logged this session"
        )
    }

    @MainActor
    func testSwappingMixedUnitSlotAlsoReplacesItsPrescription() throws {
        let driver = ScenarioDriver(anchorDate: date(year: 2026, month: 1, day: 5), calendar: utcCalendar)
        XCTAssertTrue(driver.startTodaysWorkout())
        let carry = try XCTUnwrap(driver.currentSession().stationItems.first { $0.slotID == "mon-a5" })
        guard case .effort(let carryRange, _) = carry.prescription else {
            return XCTFail("carry should use an effort range")
        }
        XCTAssertEqual(carryRange, 35...50)

        let slotIndex = try XCTUnwrap(driver.currentSession().stationItems.firstIndex { $0.slotID == "mon-a5" })
        driver.swapExercise(slot: slotIndex, to: "suitcase-hold-carry")
        let loaded = try XCTUnwrap(driver.currentSession().stationItems.first { $0.slotID == "mon-a5" })
        guard case .effort(let loadedRange, let loadedNote) = loaded.prescription else {
            return XCTFail("the loaded carry should use an effort range")
        }
        XCTAssertEqual(loadedRange, 20...35)
        XCTAssertEqual(loadedNote, "seconds")

        driver.swapExercise(slot: slotIndex, to: "bb-cable-crunch")
        let crunch = try XCTUnwrap(driver.currentSession().stationItems.first { $0.slotID == "mon-a5" })
        guard case .effort(let crunchRange, let crunchNote) = crunch.prescription else {
            return XCTFail("the crunch should use an effort range")
        }
        XCTAssertEqual(crunchRange, 11...15)
        XCTAssertEqual(crunchNote, "practice note")
    }
}
