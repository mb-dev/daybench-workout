import XCTest
@testable import WorkoutFlow
@testable import WorkoutCore

/// The entry-sheet checkpoint: confirming a slot's computed target
/// (Layer 1's ✓) must log EXACTLY what a real computed target proposes
/// (e.g. "beat 230×6"), never a fabricated 0×0 — that contradicts the
/// entry contract's core premise ("one tap ✓ logs exactly this"). There
/// is no separate prefill-then-confirm step anymore (`confirmTarget`
/// does both in one funnel), so these prove the funnel directly:
/// `engine.target(for:)` is what would be shown, `engine.confirmTarget`
/// is what actually gets logged, and they must always agree.
final class StationSheetPrefillScenarioTests: XCTestCase {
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
    func testConfirmingAComputedTargetLogsExactlyThatTarget() throws {
        let start = date(year: 2026, month: 1, day: 5) // Monday
        let driver = ScenarioDriver(anchorDate: start, calendar: utcCalendar)

        // Week 1: log real history so week 2 has something to compute a
        // "beat" target from (day 1 of a brand-new program has none).
        XCTAssertTrue(driver.startTodaysWorkout())
        for index in driver.currentSession().stationItems.indices {
            driver.logSet(slot: index, load: 100, reps: 5)
        }
        driver.completeRound()
        for index in driver.currentSession().stationItems.indices {
            driver.logSet(slot: index, load: 100, reps: 5)
        }
        driver.completeRound()
        _ = driver.endSession()

        // Week 2: a fresh session against the same day-of-week — its
        // first round should now have a real computed target.
        driver.advance(days: 7)
        XCTAssertTrue(driver.startTodaysWorkout())
        let item = try XCTUnwrap(driver.currentSession().stationItems.first)
        XCTAssertTrue(driver.engine.hasComputedTarget(for: item), "week 2 should have history to compute a target from")

        let target = driver.engine.target(for: item)
        XCTAssertEqual(driver.engine.entry(for: item.id).effort, 0, "untouched before confirming")

        let editor = driver.engine.entryEditorModel(for: item)
        let exercise = try XCTUnwrap(driver.engine.exercise(for: item))
        let primary = try XCTUnwrap(driver.engine.targets.primaryLoadField(for: item, exercise: exercise))
        XCTAssertEqual(
            editor.fields.first { $0.id == ExerciseEntryEditorFieldID.load(primary.id) }?.valueText,
            target.loadValue.map { Format.compact($0) },
            "the entry sheet should show the same suggested load as the row"
        )
        XCTAssertEqual(
            editor.fields.first { $0.id == ExerciseEntryEditorFieldID.effort }?.valueText,
            target.effortValue.map { Format.compact($0) },
            "the entry sheet should show the suggested reps instead of an empty field"
        )

        driver.confirmTarget(slot: 0)

        let entry = driver.engine.entry(for: item.id)
        XCTAssertEqual(entry.effort, target.effortValue, "confirming must log exactly the computed target reps, not something else")
        if let targetLoad = target.loadValue,
           let primary = driver.engine.targets.primaryLoadField(for: item, exercise: driver.engine.exercise(for: item)) {
            XCTAssertEqual(entry.loads[primary.id] ?? 0, targetLoad, accuracy: 0.01, "confirming must log exactly the computed target load")
        }
        XCTAssertEqual(entry.status, .confirmed)
    }

    @MainActor
    func testDumbbellPulloverAndOtherLoadedRowsShowTheirComputedValuesAndRepGuidance() throws {
        let start = date(year: 2026, month: 1, day: 9) // Friday
        let driver = ScenarioDriver(anchorDate: start, calendar: utcCalendar)

        XCTAssertTrue(driver.startTodaysWorkout())
        let firstExposure = driver.currentSession().stationItems
        let pulloverIndex = try XCTUnwrap(firstExposure.firstIndex { $0.exerciseID == "dumbbell-pullover" })
        for index in firstExposure.indices {
            driver.logSet(slot: index, load: index == pulloverIndex ? 60 : 100, reps: 13)
        }
        _ = driver.endSession()

        driver.advance(days: 7)
        XCTAssertTrue(driver.startTodaysWorkout())
        let pullover = try XCTUnwrap(driver.currentSession().stationItems.first {
            $0.exerciseID == "dumbbell-pullover"
        })
        let exercise = try XCTUnwrap(driver.engine.exercise(for: pullover))
        let primary = try XCTUnwrap(driver.engine.targets.primaryLoadField(for: pullover, exercise: exercise))
        let input = driver.engine.targets.progressionInput(for: pullover, exercise: exercise)
        let target = driver.engine.target(for: pullover)
        let topSetItem = try XCTUnwrap(driver.engine.plan?.items.first {
            $0.role == .work && $0.slotID == pullover.slotID && $0.round == 3
        })
        let topSetTarget = driver.engine.target(for: topSetItem)
        let row = try XCTUnwrap(driver.engine.rows.compactMap { row -> ExerciseRowModel? in
            guard case .exercise(let model) = row, model.itemID == pullover.id else { return nil }
            return model
        }.first)

        XCTAssertEqual(input.loadOptions, WeightRack.standardDumbbellSizes)
        XCTAssertEqual(target.loadValue, 55, "the first ramp must also land on a physical dumbbell")
        XCTAssertEqual(topSetTarget.loadValue, 65, "60×13 should advance the top set to 65, not 62.5")
        XCTAssertEqual(
            row.pills.first { $0.id == primary.id }?.value,
            target.loadValue.map { "\(Format.compact($0)) lbs" }
        )
        XCTAssertEqual(
            row.pills.first { $0.id == "effort" }?.value,
            target.effortValue.map { Format.compact($0) }
        )
        XCTAssertTrue(row.subtitle?.contains("9–13") == true, "computed targets must not replace the prescribed rep range")
    }

    @MainActor
    func testOnlyTheTopSetCallsItsTargetABeat() throws {
        let start = date(year: 2026, month: 1, day: 5)
        let driver = ScenarioDriver(anchorDate: start, calendar: utcCalendar)

        XCTAssertTrue(driver.startTodaysWorkout())
        for index in driver.currentSession().stationItems.indices {
            driver.logSet(slot: index, load: 100, reps: 5)
        }
        _ = driver.endSession()

        driver.advance(days: 7)
        XCTAssertTrue(driver.startTodaysWorkout())
        let current = try XCTUnwrap(driver.currentSession().stationItems.first)
        let slotID = try XCTUnwrap(current.slotID)
        let rounds = try XCTUnwrap(driver.engine.plan?.items.filter {
            $0.role == .work && $0.slotID == slotID
        })

        XCTAssertEqual(rounds.count, 4)
        XCTAssertFalse(driver.engine.targetText(for: rounds[0]).hasPrefix("beat "))
        XCTAssertFalse(driver.engine.targetText(for: rounds[1]).hasPrefix("beat "))
        XCTAssertTrue(driver.engine.targetText(for: rounds[2]).hasPrefix("beat "))
        XCTAssertFalse(driver.engine.targetText(for: rounds[3]).hasPrefix("beat "))
    }

    @MainActor
    func testHardestCompletedSetBecomesTopSetWhenSessionStopsAfterTwoRounds() throws {
        let start = date(year: 2026, month: 1, day: 5)
        let driver = ScenarioDriver(anchorDate: start, calendar: utcCalendar)

        XCTAssertTrue(driver.startTodaysWorkout())
        for index in driver.currentSession().stationItems.indices {
            driver.logSet(slot: index, load: 100, reps: 6)
        }
        driver.completeRound()
        driver.advanceExercise() // skip the between-round limbering stretch
        for index in driver.currentSession().stationItems.indices {
            driver.logSet(slot: index, load: 115, reps: 5)
        }
        driver.completeRound()
        XCTAssertTrue(driver.endSession())

        driver.advance(days: 7)
        XCTAssertTrue(driver.startTodaysWorkout())
        let item = try XCTUnwrap(driver.currentSession().stationItems.first)
        let input = driver.engine.targets.progressionInput(
            for: item,
            exercise: driver.engine.exercise(for: item)
        )

        XCTAssertEqual(input.history.first?.loadValue, 115)
        XCTAssertEqual(input.history.first?.effortValue, 5)
    }

    /// An entry the athlete already dialed in by hand before ever
    /// confirming must not be silently overwritten back to the computed
    /// target — `confirmTarget` only prefills an untouched (`effort == 0`)
    /// entry.
    @MainActor
    func testConfirmingNeverOverwritesAnAlreadyEditedEntry() throws {
        let start = date(year: 2026, month: 1, day: 5) // Monday
        let driver = ScenarioDriver(anchorDate: start, calendar: utcCalendar)
        XCTAssertTrue(driver.startTodaysWorkout())
        for index in driver.currentSession().stationItems.indices {
            driver.logSet(slot: index, load: 100, reps: 5)
        }
        driver.completeRound()
        for index in driver.currentSession().stationItems.indices {
            driver.logSet(slot: index, load: 100, reps: 5)
        }
        driver.completeRound()
        _ = driver.endSession()

        driver.advance(days: 7)
        XCTAssertTrue(driver.startTodaysWorkout())
        let item = try XCTUnwrap(driver.currentSession().stationItems.first)

        // The athlete deliberately dials in their own number before ever
        // confirming (e.g. via a quick-step pill) — confirming afterward
        // must leave it alone.
        driver.engine.setEffort(12, for: item.id)
        driver.confirmTarget(slot: 0)
        XCTAssertEqual(driver.engine.entry(for: item.id).effort, 12, "an already-edited entry must never be silently reset back to the target")
    }

    /// A brand-new exercise with no computed target (day one) must leave
    /// `confirmTarget` a no-op — nothing to prefill, nothing logged.
    @MainActor
    func testFirstExposureItemWithNoComputedTargetIsLeftAlone() throws {
        let start = date(year: 2026, month: 1, day: 5) // Monday
        let driver = ScenarioDriver(anchorDate: start, calendar: utcCalendar)
        XCTAssertTrue(driver.startTodaysWorkout())
        let item = try XCTUnwrap(driver.currentSession().stationItems.first)

        XCTAssertFalse(driver.engine.hasComputedTarget(for: item), "day 1 of a brand-new program has no history to compute from")
        driver.confirmTarget(slot: 0)
        let entry = driver.engine.entry(for: item.id)
        XCTAssertEqual(entry.effort, 0, "nothing to prefill — never a fabricated number")
        XCTAssertNotEqual(entry.status, .confirmed, "nothing computed to confirm")
    }

    /// With no prior history there are no computed round targets to
    /// preserve, so set 1 becomes the starting value for later sets.
    @MainActor
    func testEditingFirstExposurePrefillsFutureRounds() throws {
        let start = date(year: 2026, month: 1, day: 5) // Monday
        let driver = ScenarioDriver(anchorDate: start, calendar: utcCalendar)
        XCTAssertTrue(driver.startTodaysWorkout())

        let source = try XCTUnwrap(driver.currentSession().stationItems.first)
        let slotID = try XCTUnwrap(source.slotID)
        let future = try XCTUnwrap(driver.engine.plan?.items.first {
            $0.role == .work && $0.slotID == slotID && $0.round > source.round
        })
        let primary = try XCTUnwrap(driver.engine.targets.primaryLoadField(for: source, exercise: driver.engine.exercise(for: source)))

        driver.engine.setLoad(135, field: primary.id, for: source.id)
        driver.engine.setEffort(6, for: source.id)

        let sourceEntry = driver.engine.entry(for: source.id)
        let futureEntry = driver.engine.entry(for: future.id)
        XCTAssertEqual(sourceEntry.loads[primary.id], 135)
        XCTAssertEqual(sourceEntry.effort, 6)
        XCTAssertEqual(futureEntry.loads[primary.id, default: 0], 135)
        XCTAssertEqual(futureEntry.effort, 6)
        XCTAssertEqual(futureEntry.status, .pending, "prefill must not silently confirm future rounds")
    }

    @MainActor
    func testRackBarbellUsesTheRackInventoryAndPublishesCurrentPlateLayout() throws {
        let start = date(year: 2026, month: 1, day: 5)
        let driver = ScenarioDriver(anchorDate: start, calendar: utcCalendar)
        XCTAssertTrue(driver.startTodaysWorkout())

        let item = try XCTUnwrap(driver.currentSession().stationItems.first)
        let exercise = try XCTUnwrap(driver.engine.exercise(for: item))
        XCTAssertEqual(exercise.id, "bb-landmine-squat")
        let primary = try XCTUnwrap(driver.engine.targets.primaryLoadField(for: item, exercise: exercise))
        let input = driver.engine.targets.progressionInput(for: item, exercise: exercise)

        XCTAssertEqual(input.loadStep, 5)
        XCTAssertEqual(input.roundLoadStep, 5)
        XCTAssertEqual(input.minimumLoad, 45)
        XCTAssertEqual(input.loadOptions, BarbellPlateLayout.Inventory.rack.loadOptions)
        XCTAssertEqual(input.minimumRampStep, 5)

        driver.engine.setLoad(105, field: primary.id, for: item.id)
        let row = try XCTUnwrap(driver.engine.rows.compactMap { row -> ExerciseRowModel? in
            guard case .exercise(let model) = row, model.itemID == item.id else { return nil }
            return model
        }.first)
        let layout = try XCTUnwrap(row.barbellPlateLayout)

        XCTAssertEqual(layout.leftPlates, [5, 25])
        XCTAssertEqual(layout.rightPlates, [25, 5])
    }

    @MainActor
    func testNextBarbellRoundKeepsConfirmedPlatesAndAddsToThem() throws {
        let start = date(year: 2026, month: 1, day: 5)
        let driver = ScenarioDriver(anchorDate: start, calendar: utcCalendar)
        XCTAssertTrue(driver.startTodaysWorkout())

        let firstRound = driver.currentSession().stationItems
        let squatIndex = try XCTUnwrap(firstRound.firstIndex { $0.exerciseID == "bb-landmine-squat" })
        for index in firstRound.indices {
            driver.logSet(slot: index, load: index == squatIndex ? 95 : 50, reps: 6)
        }
        driver.advanceExercise()

        let squat = try XCTUnwrap(driver.currentSession().stationItems.first {
            $0.exerciseID == "bb-landmine-squat"
        })
        let primary = try XCTUnwrap(driver.engine.targets.primaryLoadField(
            for: squat,
            exercise: driver.engine.exercise(for: squat)
        ))
        driver.engine.setLoad(115, field: primary.id, for: squat.id)

        let row = try XCTUnwrap(driver.engine.rows.compactMap { row -> ExerciseRowModel? in
            guard case .exercise(let model) = row, model.itemID == squat.id else { return nil }
            return model
        }.first)
        let layout = try XCTUnwrap(row.barbellPlateLayout)

        XCTAssertEqual(layout.leftPlates, [10, 25])
        XCTAssertEqual(layout.rightPlates, [25, 10])
    }

    @MainActor
    func testHeavySplitSquatEntrySheetCanLogTotalLoad() throws {
        let start = date(year: 2026, month: 1, day: 5)
        let driver = ScenarioDriver(anchorDate: start, calendar: utcCalendar)
        driver.advance(days: 42) // absolute wave 2 fronts mon-a1's third variant
        XCTAssertTrue(driver.startTodaysWorkout())

        let item = try XCTUnwrap(driver.currentSession().stationItems.first)
        XCTAssertEqual(item.exerciseID, "bb-hack-squat")
        let model = driver.engine.entryEditorModel(for: item)
        XCTAssertTrue(model.fields.contains { $0.id == ExerciseEntryEditorFieldID.load(LoggedSetField.totalLoadID) })

        driver.engine.applyEntryEditorDraft(
            fieldID: ExerciseEntryEditorFieldID.load(LoggedSetField.totalLoadID),
            draft: "45+35×2+5×2",
            for: item
        )
        XCTAssertEqual(driver.engine.entry(for: item.id).loads[LoggedSetField.totalLoadID], 125)
        XCTAssertEqual(driver.engine.entry(for: item.id).effort, 0, "plate math entered in load must not leak into reps")
    }

    @MainActor
    func testDipProgressionHoldsAssistanceUntilEverySetReachesTheCeiling() throws {
        let start = date(year: 2026, month: 1, day: 7) // Wednesday
        let driver = ScenarioDriver(anchorDate: start, calendar: utcCalendar)
        XCTAssertTrue(driver.startTodaysWorkout())

        // Straight-set relative strength: sets at the ceiling do not
        // erase the fatigued final set. All four must reach nine.
        let repsByRound = [9.0, 9.0, 9.0, 7.0]
        for (round, dipReps) in repsByRound.enumerated() {
            let items = driver.currentSession().stationItems
            let dipIndex = try XCTUnwrap(items.firstIndex { $0.exerciseID == "dip" })
            for index in items.indices {
                driver.logSet(slot: index, load: index == dipIndex ? 100 : 50, reps: index == dipIndex ? dipReps : 9)
            }
            driver.completeRound()
            if round < repsByRound.count - 1 {
                driver.advanceExercise() // between-round mobility drill
            }
        }
        XCTAssertTrue(driver.endSession())

        driver.advance(days: 7)
        XCTAssertTrue(driver.startTodaysWorkout())
        let dipItems = try XCTUnwrap(driver.engine.state?.plan.items.filter {
            $0.role == .work && $0.exerciseID == "dip"
        })
        XCTAssertEqual(dipItems.count, 4)

        let targets = dipItems.map { driver.engine.target(for: $0) }
        XCTAssertEqual(targets.map(\.loadValue), [100, 100, 100, 100])
        XCTAssertEqual(targets.map(\.effortValue), [8, 8, 8, 8], "weakest set (7) + one step; load holds because the gate was not earned")
        XCTAssertEqual(driver.engine.targetText(for: dipItems[3]), "assist 100 lbs × 8 reps")

        driver.engine.confirmTarget(for: dipItems[3])
        XCTAssertEqual(
            driver.engine.entry(for: dipItems[3].id).loads[LoggedSetField.assistanceLoadID],
            100,
            "one-tap confirmation must hold assistance until all sets qualify"
        )
    }

    @MainActor
    func testReverseNordicDropdownRevealsAndPersistsWeightOnlyForWeightedLevel() throws {
        let start = date(year: 2026, month: 1, day: 9) // Friday
        let driver = ScenarioDriver(anchorDate: start, calendar: utcCalendar)
        driver.advance(days: 42) // absolute wave 2 selects Reverse Nordic
        XCTAssertTrue(driver.startTodaysWorkout())

        let items = driver.currentSession().stationItems
        let nordicIndex = try XCTUnwrap(items.firstIndex { $0.exerciseID == "band-assisted-reverse-nordic" })
        let nordic = items[nordicIndex]

        let initial = driver.engine.entryEditorModel(for: nordic)
        let progression = try XCTUnwrap(initial.fields.first {
            $0.id == ExerciseEntryEditorFieldID.progressionOption
        })
        XCTAssertEqual(progression.options.count, 6)
        XCTAssertEqual(initial.progressionOptionID, "band-high-heavy")
        XCTAssertNil(initial.fields.first { $0.id == ExerciseEntryEditorFieldID.load(LoggedSetField.totalLoadID) })

        driver.engine.setProgressionOption("weighted", for: nordic)
        driver.engine.setEffort(8, for: nordic.id)
        let weightedWithoutLoad = driver.engine.entryEditorModel(for: nordic)
        XCTAssertFalse(weightedWithoutLoad.canConfirm)
        XCTAssertEqual(
            weightedWithoutLoad.fields.first {
                $0.id == ExerciseEntryEditorFieldID.load(LoggedSetField.totalLoadID)
            }?.isRequired,
            true
        )

        let futureNordic = try XCTUnwrap(driver.engine.plan?.items.first {
            $0.exerciseID == nordic.exerciseID && $0.round > nordic.round
        })
        XCTAssertEqual(driver.engine.entry(for: futureNordic.id).progressionOptionID, "weighted")

        driver.engine.setLoad(10, field: LoggedSetField.totalLoadID, for: nordic.id)
        XCTAssertTrue(driver.engine.entryEditorModel(for: nordic).canConfirm)
        driver.engine.confirmEntry(for: nordic)
        for index in items.indices where index != nordicIndex {
            XCTAssertTrue(driver.logSet(slot: index, load: 50, reps: 8))
        }
        driver.completeRound()

        let logged = try XCTUnwrap(driver.fetchLoggedSets().first {
            $0.exerciseID == "band-assisted-reverse-nordic"
        })
        XCTAssertEqual(logged.progressionOptionID, "weighted")
        XCTAssertEqual(logged.progressionOptionLabel, "Weighted — Plate at Chest")
        XCTAssertEqual(logged.totalLoad(in: .lbs), 10, accuracy: 0.001)

        driver.engine.setProgressionOption("bodyweight-arms-overhead", for: futureNordic)
        let bodyweight = driver.engine.entry(for: futureNordic.id)
        XCTAssertNil(bodyweight.loads[LoggedSetField.totalLoadID])
        XCTAssertNil(driver.engine.entryEditorModel(for: futureNordic).fields.first {
            $0.id == ExerciseEntryEditorFieldID.load(LoggedSetField.totalLoadID)
        })

        XCTAssertTrue(driver.endSession())
        driver.advance(days: 7)
        XCTAssertTrue(driver.startTodaysWorkout())
        let nextNordic = try XCTUnwrap(driver.currentSession().stationItems.first {
            $0.exerciseID == "band-assisted-reverse-nordic"
        })
        XCTAssertTrue(driver.engine.hasComputedTarget(for: nextNordic))
        driver.engine.confirmTarget(for: nextNordic)
        let inherited = driver.engine.entry(for: nextNordic.id)
        XCTAssertEqual(inherited.progressionOptionID, "weighted")
        XCTAssertEqual(inherited.loads[LoggedSetField.totalLoadID], 10)
        XCTAssertEqual(inherited.status, .confirmed)
    }
}
