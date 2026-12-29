import XCTest
import SwiftData
@testable import WorkoutCore
@testable import WorkoutFlow

/// Contract coverage for every entry shape used by the live catalog. More
/// specialized suites cover barbell plates, Keiser steps, carries,
/// rest-pause, tempo execution, and measurements; this suite locks the
/// shared card/sheet behavior and the unloaded/relative-strength edges.
@MainActor
final class EntryProgressionMatrixTests: XCTestCase {
    private func plan(
        exercise: Exercise,
        prescription: Prescription = .effort(reps: 6...8, note: nil),
        round: Int = 3,
        isTestWeek: Bool = false,
        grip: ExerciseGrip? = nil
    ) -> SessionPlan {
        SessionPlan(
            dayID: "entry-matrix",
            dayName: "Entry Matrix",
            category: exercise.category,
            wave: 1,
            isTestWeek: isTestWeek,
            roundStyle: prescription == .tempo ? .circuit : .stations,
            items: [PlannedItem(
                id: "entry-matrix-r\(round)-\(exercise.id)",
                round: round,
                role: .work,
                exerciseID: exercise.id,
                exerciseName: exercise.name,
                grip: grip,
                prescription: prescription
            )]
        )
    }

    private func makeEngine(context: ModelContext, clock: ManualClock) -> SessionEngine {
        let store = ProgramProgressStore(backing: InMemoryProgramProgressBacking(), clock: clock)
        let engine = SessionEngine(clock: clock, programStore: store, announcer: SilentAnnouncer())
        engine.modelContext = context
        return engine
    }

    private func allSetsPlan(exercise: Exercise, setCount: Int = 3, reps: ClosedRange<Int> = 4...8) -> SessionPlan {
        let items = (1...setCount).map { round in
            PlannedItem(
                id: "all-sets-\(exercise.id)-r\(round)",
                round: round,
                role: .work,
                slotID: "all-sets-\(exercise.id)",
                exerciseID: exercise.id,
                exerciseName: exercise.name,
                prescription: .effort(reps: reps, note: nil),
                progressionGate: .allSets,
                progressionSetCount: setCount
            )
        }
        return SessionPlan(
            dayID: "all-sets",
            dayName: "All Sets",
            category: .strength,
            wave: 1,
            isTestWeek: false,
            roundStyle: .stations,
            items: items
        )
    }

    private func logAssistedAllSetsSession(
        exercise: Exercise,
        context: ModelContext,
        clock: ManualClock,
        reps: [Double]
    ) throws {
        let engine = makeEngine(context: context, clock: clock)
        let plan = allSetsPlan(exercise: exercise, setCount: reps.count)
        XCTAssertTrue(engine.start(plan: plan))
        for (item, effort) in zip(plan.items, reps) {
            engine.setLoad(100, field: LoggedSetField.assistanceLoadID, for: item.id)
            engine.setEffort(effort, for: item.id)
            engine.confirmEntry(for: item)
        }
        XCTAssertTrue(engine.finish())
        clock.advance(by: 86_400)
    }

    @discardableResult
    private func logStation(
        exercise: Exercise,
        context: ModelContext,
        clock: ManualClock,
        loads: [String: Double],
        effort: Double,
        grip: ExerciseGrip? = nil
    ) throws -> SessionEngine {
        let engine = makeEngine(context: context, clock: clock)
        XCTAssertTrue(engine.start(plan: plan(exercise: exercise, grip: grip)))
        let item = try XCTUnwrap(engine.plan?.items.first)
        for (field, value) in loads {
            engine.setLoad(value, field: field, for: item.id)
        }
        engine.setEffort(effort, for: item.id)
        engine.confirmEntry(for: item)
        XCTAssertEqual(engine.phase, .complete)
        XCTAssertTrue(engine.finish())
        clock.advance(by: 86_400)
        return engine
    }

    func testPatternFallbackRecommendationRespectsTheNewExercisesRepRange() throws {
        SessionStateStore.clear()
        let source = try XCTUnwrap(Catalog.exercise(id: "barbell-back-squat"))
        let exercise = try XCTUnwrap(Catalog.exercise(id: "front-squat"))
        let context = ModelContext(makeInMemoryModelContainer())
        let clock = ManualClock(now: Date(timeIntervalSince1970: 1_800_000_000))
        try logStation(
            exercise: source,
            context: context,
            clock: clock,
            loads: [LoggedSetField.totalLoadID: 95],
            effort: 8
        )

        let engine = makeEngine(context: context, clock: clock)
        XCTAssertTrue(engine.start(plan: plan(exercise: exercise, prescription: .effort(reps: 4...6, note: nil))))
        let item = try XCTUnwrap(engine.plan?.items.first)
        let input = engine.targets.progressionInput(for: item, exercise: exercise)
        XCTAssertTrue(input.history.isEmpty)
        XCTAssertEqual(input.fallback.effortValue, 8)
        XCTAssertEqual(engine.target(for: item).source, .bestPattern)
        XCTAssertEqual(engine.target(for: item).effortValue, 6)
        let proposed = try XCTUnwrap(engine.entryEditorModel(for: item).presets.first { $0.id == "proposed" })
        XCTAssertEqual(proposed.effort, 6, "Recommended must honor the new prescription, not copy the source's eight reps")
        XCTAssertEqual(engine.targets.effortRangeHint(for: item), "4–6")
        engine.confirmTarget(for: item)
        XCTAssertEqual(engine.entry(for: item.id).effort, 6)
        XCTAssertEqual(engine.history.lastExposure(exerciseID: source.id)?.reps, 8, "the actual source set is unchanged")
    }

    func testStandardLoadedEntryOffersLastAndProposedPresets() throws {
        SessionStateStore.clear()
        let exercise = try XCTUnwrap(Catalog.exercise(id: "incline-dumbbell-press"))
        let context = ModelContext(makeInMemoryModelContainer())
        let clock = ManualClock(now: Date(timeIntervalSince1970: 1_800_000_000))
        try logStation(
            exercise: exercise,
            context: context,
            clock: clock,
            loads: [LoggedSetField.totalLoadID: 60],
            effort: 7
        )

        let engine = makeEngine(context: context, clock: clock)
        XCTAssertTrue(engine.start(plan: plan(exercise: exercise)))
        let item = try XCTUnwrap(engine.plan?.items.first)
        let model = engine.entryEditorModel(for: item)
        let last = try XCTUnwrap(model.presets.first { $0.id == "last" })
        let proposed = try XCTUnwrap(model.presets.first { $0.id == "proposed" })

        XCTAssertEqual(last.label, "Previous workout")
        XCTAssertEqual(last.loads[LoggedSetField.totalLoadID], 60)
        XCTAssertEqual(last.effort, 7)
        XCTAssertEqual(proposed.label, "Recommended")
        XCTAssertEqual(proposed.loads[LoggedSetField.totalLoadID], 60)
        XCTAssertEqual(proposed.effort, 8)
        XCTAssertTrue(model.canConfirm, "the displayed proposal is a complete confirmable entry")

        engine.applyEntryReference(last, for: item)
        XCTAssertEqual(engine.entry(for: item.id).effort, 7)
        engine.applyEntryReference(proposed, for: item)
        XCTAssertEqual(engine.entry(for: item.id).effort, 8)

        let row = try XCTUnwrap(engine.rows.compactMap { row -> ExerciseRowModel? in
            guard case .exercise(let model) = row, model.itemID == item.id else { return nil }
            return model
        }.first)
        XCTAssertTrue(row.baseline?.contains("Last:") == true)

        engine.confirmEntry(for: item)
        let completed = try XCTUnwrap(engine.rows.compactMap { row -> ExerciseRowModel? in
            guard case .exercise(let model) = row, model.itemID == item.id else { return nil }
            return model
        }.first)
        XCTAssertEqual(completed.subtitle, engine.plan?.guidanceText(for: item), "completed sets retain their rep guidance")
    }

    func testLaterSetOffersTheActualLastSetSeparatelyFromWorkoutHistoryAndRecommendation() throws {
        SessionStateStore.clear()
        let exercise = try XCTUnwrap(Catalog.exercise(id: "incline-dumbbell-press"))
        let context = ModelContext(makeInMemoryModelContainer())
        let clock = ManualClock(now: Date(timeIntervalSince1970: 1_800_050_000))
        try logStation(
            exercise: exercise,
            context: context,
            clock: clock,
            loads: [LoggedSetField.totalLoadID: 60],
            effort: 7
        )

        let items = (1...2).map { round in
            PlannedItem(
                id: "last-set-r\(round)",
                round: round,
                role: .work,
                slotID: "bench",
                exerciseID: exercise.id,
                exerciseName: exercise.name,
                prescription: .effort(reps: 6...8, note: nil)
            )
        }
        let engine = makeEngine(context: context, clock: clock)
        XCTAssertTrue(engine.start(plan: SessionPlan(
            dayID: "last-set",
            dayName: "Last Set",
            category: .strength,
            wave: 1,
            isTestWeek: false,
            roundStyle: .stations,
            ordering: .slotMajor,
            items: items
        )))

        engine.setLoad(65, field: LoggedSetField.totalLoadID, for: items[0].id)
        engine.setEffort(6, for: items[0].id)
        engine.confirmEntry(for: items[0])
        XCTAssertEqual(engine.currentItem?.id, items[1].id)

        let presets = engine.entryEditorModel(for: items[1]).presets
        let lastSet = try XCTUnwrap(presets.first { $0.id == "last-set" })
        let previousWorkout = try XCTUnwrap(presets.first { $0.id == "last" })
        let recommended = try XCTUnwrap(presets.first { $0.id == "proposed" })

        XCTAssertEqual(presets.map(\.id), ["last-set", "last", "proposed"])
        XCTAssertEqual(lastSet.label, "Last set")
        XCTAssertEqual(lastSet.loads[LoggedSetField.totalLoadID], 65)
        XCTAssertEqual(lastSet.effort, 6)
        XCTAssertEqual(previousWorkout.loads[LoggedSetField.totalLoadID], 60)
        XCTAssertEqual(previousWorkout.effort, 7)
        XCTAssertEqual(recommended.label, "Recommended")

        engine.applyEntryReference(lastSet, for: items[1])
        XCTAssertEqual(engine.entry(for: items[1].id).loads[LoggedSetField.totalLoadID], 65)
        XCTAssertEqual(engine.entry(for: items[1].id).effort, 6)
    }

    func testFirstLoadedExposureRequiresLoadAndEffort() throws {
        SessionStateStore.clear()
        let exercise = try XCTUnwrap(Catalog.exercise(id: "incline-dumbbell-press"))
        let context = ModelContext(makeInMemoryModelContainer())
        let clock = ManualClock(now: Date(timeIntervalSince1970: 1_800_100_000))
        let engine = makeEngine(context: context, clock: clock)
        XCTAssertTrue(engine.start(plan: plan(exercise: exercise)))
        let item = try XCTUnwrap(engine.plan?.items.first)

        XCTAssertTrue(engine.entryEditorModel(for: item).presets.isEmpty)
        XCTAssertFalse(engine.entryEditorModel(for: item).canConfirm)
        engine.setEffort(6, for: item.id)
        XCTAssertFalse(engine.entryEditorModel(for: item).canConfirm)
        engine.setLoad(40, field: LoggedSetField.totalLoadID, for: item.id)
        XCTAssertTrue(engine.entryEditorModel(for: item).canConfirm)
    }

    func testUnloadedBackExtensionIsValidAndProgressesIntoAddedLoad() throws {
        SessionStateStore.clear()
        let exercise = try XCTUnwrap(Catalog.exercise(id: "back-extension-bodyweight"))
        let load = try XCTUnwrap(exercise.load.first)
        XCTAssertTrue(load.isOptional)
        let context = ModelContext(makeInMemoryModelContainer())
        let clock = ManualClock(now: Date(timeIntervalSince1970: 1_800_200_000))
        let first = makeEngine(context: context, clock: clock)
        XCTAssertTrue(first.start(plan: plan(exercise: exercise)))
        let firstItem = try XCTUnwrap(first.plan?.items.first)
        first.setEffort(8, for: firstItem.id)
        XCTAssertTrue(first.entryEditorModel(for: firstItem).canConfirm, "unloaded is a valid load state")
        first.confirmEntry(for: firstItem)
        XCTAssertTrue(first.finish())
        clock.advance(by: 86_400)

        let second = makeEngine(context: context, clock: clock)
        XCTAssertTrue(second.start(plan: plan(exercise: exercise)))
        let item = try XCTUnwrap(second.plan?.items.first)
        let target = second.target(for: item)
        XCTAssertEqual(target.loadValue, 2.5)
        XCTAssertEqual(target.loadFieldID, LoggedSetField.totalLoadID)
        XCTAssertEqual(target.effortValue, 6)
        let last = try XCTUnwrap(second.entryEditorModel(for: item).presets.first { $0.id == "last" })
        XCTAssertEqual(last.loads[LoggedSetField.totalLoadID], 0)

        second.applyEntryReference(last, for: item)
        let selectedLast = second.entryEditorModel(for: item)
        XCTAssertEqual(
            selectedLast.fields.first { $0.id == ExerciseEntryEditorFieldID.load(LoggedSetField.totalLoadID) }?.valueText,
            "-",
            "choosing unloaded Last must suppress the heavier proposal"
        )
        second.confirmTarget(for: item)
        XCTAssertEqual(second.entry(for: item.id).loads[LoggedSetField.totalLoadID], 0)
    }

    func testRelativeStrengthCrossesAssistanceBodyweightAndAddedLoad() throws {
        SessionStateStore.clear()
        let exercise = try XCTUnwrap(Catalog.exercise(id: "pull-up"))
        let context = ModelContext(makeInMemoryModelContainer())
        let clock = ManualClock(now: Date(timeIntervalSince1970: 1_800_300_000))

        try logStation(
            exercise: exercise,
            context: context,
            clock: clock,
            loads: [LoggedSetField.assistanceLoadID: 5],
            effort: 8,
            grip: .pronated
        )

        let bodyweightEngine = makeEngine(context: context, clock: clock)
        XCTAssertTrue(bodyweightEngine.start(plan: plan(exercise: exercise, grip: .neutral)))
        let bodyweightItem = try XCTUnwrap(bodyweightEngine.plan?.items.first)
        var target = bodyweightEngine.target(for: bodyweightItem)
        XCTAssertNil(target.loadValue)
        XCTAssertNil(target.loadFieldID)
        XCTAssertEqual(target.effortValue, 6)
        XCTAssertTrue(bodyweightEngine.targetText(for: bodyweightItem).contains("bodyweight"))
        let bodyweightProposal = try XCTUnwrap(
            bodyweightEngine.entryEditorModel(for: bodyweightItem).presets.first { $0.id == "proposed" }
        )
        XCTAssertEqual(bodyweightProposal.loads[LoggedSetField.assistanceLoadID], 0)
        XCTAssertEqual(bodyweightProposal.loads[LoggedSetField.totalLoadID], 0)
        XCTAssertTrue(bodyweightEngine.entryEditorModel(for: bodyweightItem).canConfirm)

        bodyweightEngine.applyEntryReference(
            TargetEntryReference(id: "bodyweight", label: "Bodyweight", detail: "bodyweight × 8", loads: [:], effort: 8),
            for: bodyweightItem
        )
        bodyweightEngine.confirmEntry(for: bodyweightItem)
        XCTAssertTrue(bodyweightEngine.finish())
        clock.advance(by: 86_400)

        let addedEngine = makeEngine(context: context, clock: clock)
        XCTAssertTrue(addedEngine.start(plan: plan(exercise: exercise, grip: .supinated)))
        let addedItem = try XCTUnwrap(addedEngine.plan?.items.first)
        target = addedEngine.target(for: addedItem)
        XCTAssertEqual(target.loadFieldID, LoggedSetField.totalLoadID)
        XCTAssertEqual(target.loadValue, 5)
        XCTAssertEqual(target.effortValue, 6)
        XCTAssertTrue(addedEngine.targetText(for: addedItem).contains("added 5"))

        let bodyweightLast = try XCTUnwrap(
            addedEngine.entryEditorModel(for: addedItem).presets.first { $0.id == "last" }
        )
        addedEngine.applyEntryReference(bodyweightLast, for: addedItem)
        XCTAssertEqual(
            addedEngine.entryEditorModel(for: addedItem).fields
                .filter { $0.id.hasPrefix("load:") }
                .map(\.valueText),
            ["-", "-"],
            "choosing bodyweight Last must not visually reapply the added-load proposal"
        )
        addedEngine.confirmTarget(for: addedItem)
        XCTAssertEqual(addedEngine.entry(for: addedItem.id).loads[LoggedSetField.totalLoadID], 0)

        addedEngine.setLoad(10, field: LoggedSetField.assistanceLoadID, for: addedItem.id)
        addedEngine.setLoad(5, field: LoggedSetField.totalLoadID, for: addedItem.id)
        XCTAssertNil(addedEngine.entry(for: addedItem.id).loads[LoggedSetField.assistanceLoadID])
        XCTAssertEqual(addedEngine.entry(for: addedItem.id).loads[LoggedSetField.totalLoadID], 5)
    }

    func testAssistedPullUpProgressionUsesRealMachineSelectorPositions() throws {
        SessionStateStore.clear()
        let exercise = try XCTUnwrap(Catalog.exercise(id: "pull-up"))
        let context = ModelContext(makeInMemoryModelContainer())
        let clock = ManualClock(now: Date(timeIntervalSince1970: 1_800_350_000))

        try logStation(
            exercise: exercise,
            context: context,
            clock: clock,
            loads: [LoggedSetField.assistanceLoadID: 55],
            effort: 8,
            grip: .pronated
        )

        let items = (1...3).map { round in
            PlannedItem(
                id: "pull-up-r\(round)",
                round: round,
                role: .work,
                exerciseID: exercise.id,
                exerciseName: exercise.name,
                grip: .neutral,
                prescription: .effort(reps: 4...8, note: nil)
            )
        }
        let nextPlan = SessionPlan(
            dayID: "machine-options",
            dayName: "Machine Options",
            category: .strength,
            wave: 1,
            isTestWeek: false,
            roundStyle: .stations,
            items: items
        )
        let engine = makeEngine(context: context, clock: clock)
        XCTAssertTrue(engine.start(plan: nextPlan))

        let targets = items.map { engine.target(for: $0) }
        XCTAssertEqual(targets.map(\.loadValue), [65, 55, 50])
        XCTAssertEqual(targets.map(\.effortValue), [4, 4, 4])

        let options = try XCTUnwrap(engine.gyms.usualGym.loadOptions(
            for: exercise,
            fieldID: LoggedSetField.assistanceLoadID,
            unit: .current
        ))
        XCTAssertTrue(targets.compactMap(\.loadValue).allSatisfy(options.contains))
        XCTAssertEqual(engine.targetText(for: items[2]), "beat assist 50 lbs × 4 reps")
    }

    func testAdductionProgressionUsesRealMachineSelectorPositions() throws {
        SessionStateStore.clear()
        let exercise = try XCTUnwrap(Catalog.exercise(id: "hip-abduction-machine"))
        let context = ModelContext(makeInMemoryModelContainer())
        let clock = ManualClock(now: Date(timeIntervalSince1970: 1_800_375_000))

        try logStation(
            exercise: exercise,
            context: context,
            clock: clock,
            loads: [LoggedSetField.totalLoadID: 135],
            effort: 8
        )

        let items = (1...3).map { round in
            PlannedItem(
                id: "adduction-r\(round)",
                round: round,
                role: .work,
                exerciseID: exercise.id,
                exerciseName: exercise.name,
                prescription: .effort(reps: 6...8, note: nil)
            )
        }
        let nextPlan = SessionPlan(
            dayID: "adduction-machine-options",
            dayName: "Adduction Machine Options",
            category: .strength,
            wave: 1,
            isTestWeek: false,
            roundStyle: .stations,
            items: items
        )
        let engine = makeEngine(context: context, clock: clock)
        XCTAssertTrue(engine.start(plan: nextPlan))

        let targets = items.map { engine.target(for: $0) }
        XCTAssertEqual(targets.map(\.loadValue), [120, 125, 140])
        XCTAssertEqual(targets.map(\.effortValue), [6, 6, 6])

        let options = try XCTUnwrap(engine.gyms.usualGym.loadOptions(
            for: exercise,
            fieldID: LoggedSetField.totalLoadID,
            unit: .current
        ))
        XCTAssertTrue(targets.compactMap(\.loadValue).allSatisfy(options.contains))
        XCTAssertEqual(engine.targetText(for: items[2]), "beat 140×6")
    }

    func testRelativeJudgmentUsesLoadAndRepsTogether() throws {
        SessionStateStore.clear()
        let exercise = try XCTUnwrap(Catalog.exercise(id: "dip"))
        let context = ModelContext(makeInMemoryModelContainer())
        let clock = ManualClock(now: Date(timeIntervalSince1970: 1_800_400_000))
        try logStation(
            exercise: exercise,
            context: context,
            clock: clock,
            loads: [LoggedSetField.assistanceLoadID: 50],
            effort: 6
        )

        let engine = makeEngine(context: context, clock: clock)
        XCTAssertTrue(engine.start(plan: plan(exercise: exercise)))
        let item = try XCTUnwrap(engine.plan?.items.first)
        let target = engine.target(for: item)
        engine.setLoad(target.loadValue ?? 0, field: target.loadFieldID ?? LoggedSetField.assistanceLoadID, for: item.id)
        engine.setEffort((target.effortValue ?? 0) - 1, for: item.id)
        XCTAssertEqual(engine.judgmentIgnoringStatus(for: item), .missed)
        engine.setEffort(target.effortValue ?? 0, for: item.id)
        XCTAssertEqual(engine.judgmentIgnoringStatus(for: item), .matched)
    }

    func testAssistedAllSetsHoldsAssistanceUntilEverySetReachesEight() throws {
        SessionStateStore.clear()
        let exercise = try XCTUnwrap(Catalog.exercise(id: "dip"))
        let context = ModelContext(makeInMemoryModelContainer())
        let clock = ManualClock(now: Date(timeIntervalSince1970: 1_800_450_000))
        try logAssistedAllSetsSession(
            exercise: exercise,
            context: context,
            clock: clock,
            reps: [8, 8, 6]
        )

        let engine = makeEngine(context: context, clock: clock)
        let plan = allSetsPlan(exercise: exercise)
        XCTAssertTrue(engine.start(plan: plan))

        let targets = plan.items.map { engine.target(for: $0) }
        XCTAssertEqual(targets.map(\.loadValue), [100, 100, 100])
        XCTAssertEqual(targets.map(\.effortValue), [7, 7, 7], "weakest set (6) + one step; load holds because the gate was not earned")
        XCTAssertEqual(
            plan.items.map { engine.targets.lastReference(for: $0, exercise: exercise)?.effort },
            [8, 8, 6]
        )
        XCTAssertEqual(engine.targetText(for: plan.items[2]), "assist 100 lbs × 7 reps")
    }

    func testAssistedAllSetsAdvancesToNextRealMachineOptionAfterThreeByEight() throws {
        SessionStateStore.clear()
        let exercise = try XCTUnwrap(Catalog.exercise(id: "dip"))
        let context = ModelContext(makeInMemoryModelContainer())
        let clock = ManualClock(now: Date(timeIntervalSince1970: 1_800_475_000))
        try logAssistedAllSetsSession(
            exercise: exercise,
            context: context,
            clock: clock,
            reps: [8, 8, 8]
        )

        let engine = makeEngine(context: context, clock: clock)
        let plan = allSetsPlan(exercise: exercise)
        XCTAssertTrue(engine.start(plan: plan))

        let targets = plan.items.map { engine.target(for: $0) }
        XCTAssertEqual(targets.map(\.loadValue), [95, 95, 95])
        XCTAssertEqual(targets.map(\.effortValue), [4, 4, 4])
        XCTAssertEqual(engine.targetText(for: plan.items[2]), "assist 95 lbs × 4 reps")
    }

    func testAssistedAllSetsDoesNotTreatTwoLoggedSetsAsThreeCompletedSets() throws {
        SessionStateStore.clear()
        let exercise = try XCTUnwrap(Catalog.exercise(id: "dip"))
        let context = ModelContext(makeInMemoryModelContainer())
        let clock = ManualClock(now: Date(timeIntervalSince1970: 1_800_490_000))
        try logAssistedAllSetsSession(
            exercise: exercise,
            context: context,
            clock: clock,
            reps: [8, 8]
        )

        let engine = makeEngine(context: context, clock: clock)
        let plan = allSetsPlan(exercise: exercise)
        XCTAssertTrue(engine.start(plan: plan))
        XCTAssertEqual(plan.items.map { engine.target(for: $0).loadValue }, [100, 100, 100])
        XCTAssertEqual(plan.items.map { engine.target(for: $0).effortValue }, [8, 8, 8])
    }

    func testTempoEntryUsesRunnerForRepsAndHonorsOptionalLoad() throws {
        SessionStateStore.clear()
        let optional = try XCTUnwrap(Catalog.exercise(id: "practice-slow-calf-raise"))
        let required = try XCTUnwrap(Catalog.exercise(id: "practice-butterfly-press"))
        let context = ModelContext(makeInMemoryModelContainer())
        let clock = ManualClock(now: Date(timeIntervalSince1970: 1_800_500_000))

        let optionalEngine = makeEngine(context: context, clock: clock)
        XCTAssertTrue(optionalEngine.start(plan: plan(exercise: optional, prescription: .tempo, round: 1)))
        let optionalItem = try XCTUnwrap(optionalEngine.currentItem)
        let optionalModel = optionalEngine.entryEditorModel(for: optionalItem)
        XCTAssertFalse(optionalModel.fields.contains { $0.id == ExerciseEntryEditorFieldID.effort })
        XCTAssertTrue(optionalModel.canConfirm)

        let requiredEngine = makeEngine(context: ModelContext(makeInMemoryModelContainer()), clock: clock)
        XCTAssertTrue(requiredEngine.start(plan: plan(exercise: required, prescription: .tempo, round: 1)))
        let requiredItem = try XCTUnwrap(requiredEngine.currentItem)
        let requiredModel = requiredEngine.entryEditorModel(for: requiredItem)
        XCTAssertFalse(requiredModel.fields.contains { $0.id == ExerciseEntryEditorFieldID.effort })
        XCTAssertFalse(requiredModel.canConfirm)
    }

    func testRestPauseLastIsCompleteWhileProposalLeavesTheActualFirstSetOpen() throws {
        SessionStateStore.clear()
        let exercise = try XCTUnwrap(Catalog.exercise(id: "bb-barbell-bench-press"))
        let prescription = Prescription.restPause(firstSet: 8...12, total: 18...30, note: nil)
        let context = ModelContext(makeInMemoryModelContainer())
        let clock = ManualClock(now: Date(timeIntervalSince1970: 1_800_600_000))

        let first = makeEngine(context: context, clock: clock)
        XCTAssertTrue(first.start(plan: plan(exercise: exercise, prescription: prescription, round: 1)))
        let firstItem = try XCTUnwrap(first.plan?.items.first)
        first.setLoad(85, field: LoggedSetField.totalLoadID, for: firstItem.id)
        first.setFirstSetEffort(9, for: firstItem.id)
        first.setEffort(18, for: firstItem.id)
        first.confirmEntry(for: firstItem)
        XCTAssertTrue(first.finish())
        clock.advance(by: 86_400)

        let second = makeEngine(context: context, clock: clock)
        XCTAssertTrue(second.start(plan: plan(exercise: exercise, prescription: prescription, round: 1)))
        let item = try XCTUnwrap(second.plan?.items.first)
        let model = second.entryEditorModel(for: item)
        let last = try XCTUnwrap(model.presets.first { $0.id == "last" })
        let proposed = try XCTUnwrap(model.presets.first { $0.id == "proposed" })
        XCTAssertEqual(last.firstSetEffort, 9)
        XCTAssertNil(proposed.firstSetEffort, "the next first mini-set is an outcome, not a fabricated target")

        second.applyEntryReference(proposed, for: item)
        XCTAssertFalse(second.entryEditorModel(for: item).canConfirm)
        second.applyEntryReference(last, for: item)
        XCTAssertTrue(second.entryEditorModel(for: item).canConfirm)
    }

    func testBelowRangeHistoryReturnsToTheAuthoredFloor() {
        let input = SlotProgressionInput(
            kind: .rangedEffort(6...8),
            hasLoad: true,
            history: [SlotExposureRecord(date: .now, loadValue: 50, effortValue: 2)]
        )
        XCTAssertEqual(SlotTargetEngine.target(for: input).effortValue, 6)
    }

    // MARK: - All-sets gate: working load and weakest set

    private let wideRange = 8...12
    private let day: TimeInterval = 86_400

    /// Logs one straight-set session: set `i` at `loads[i]` for `reps[i]`.
    private func logAllSetsSession(
        exercise: Exercise,
        context: ModelContext,
        clock: ManualClock,
        loads: [Double],
        reps: [Double],
        range: ClosedRange<Int>? = nil,
        setCount: Int = 3
    ) throws {
        let engine = makeEngine(context: context, clock: clock)
        let plan = allSetsPlan(exercise: exercise, setCount: setCount, reps: range ?? wideRange)
        XCTAssertTrue(engine.start(plan: plan))
        for (index, item) in plan.items.enumerated() where index < reps.count {
            engine.setLoad(loads[index], field: LoggedSetField.totalLoadID, for: item.id)
            engine.setEffort(reps[index], for: item.id)
            engine.confirmEntry(for: item)
            clock.advance(by: 90) // real sets have distinct timestamps; "latest set" depends on it
        }
        XCTAssertTrue(engine.finish())
        clock.advance(by: day)
    }

    /// The targets the next all-sets session would open with, one per set.
    private func nextAllSetsTargets(
        exercise: Exercise,
        context: ModelContext,
        clock: ManualClock
    ) -> [SlotTarget] {
        let engine = makeEngine(context: context, clock: clock)
        let plan = allSetsPlan(exercise: exercise, reps: wideRange)
        XCTAssertTrue(engine.start(plan: plan))
        return plan.items.map { engine.target(for: $0) }
    }

    private func allSetsTargets(loads: [Double], reps: [Double]) throws -> [SlotTarget] {
        SessionStateStore.clear()
        let exercise = try XCTUnwrap(Catalog.exercise(id: "dumbbell-shoulder-press"))
        let context = ModelContext(makeInMemoryModelContainer())
        let clock = ManualClock(now: Date(timeIntervalSince1970: 1_800_600_000))
        try logAllSetsSession(exercise: exercise, context: context, clock: clock, loads: loads, reps: reps)
        return nextAllSetsTargets(exercise: exercise, context: context, clock: clock)
    }

    func testAllSetsWithEveryRepShortOfTheTopAsksOneMoreRepAtTheSameLoad() throws {
        let targets = try allSetsTargets(loads: [40, 40, 40], reps: [8, 8, 8])
        XCTAssertEqual(targets.map(\.loadValue), [40, 40, 40])
        XCTAssertEqual(targets.map(\.effortValue), [9, 9, 9], "8,8,8 asks 9, not the top of the range")
    }

    func testAllSetsWeakestSetPacesTheTargetAndClampsToTheRangeBottom() throws {
        let targets = try allSetsTargets(loads: [40, 40, 40], reps: [9, 9, 4])
        XCTAssertEqual(targets.map(\.loadValue), [40, 40, 40])
        XCTAssertEqual(targets.map(\.effortValue), [8, 8, 8], "4+1 is below the range, so the range bottom")
    }

    func testAllSetsWorkingLoadIsTheLoadMostSetsUsedNotTheFirstSet() throws {
        let targets = try allSetsTargets(loads: [90, 65, 65], reps: [4, 8, 8])
        XCTAssertEqual(targets.map(\.loadValue), [65, 65, 65], "one heavy opener does not redefine the working load")
        XCTAssertEqual(targets.map(\.effortValue), [9, 9, 9], "paced by the weakest set at 65, not the opener")
    }

    func testAllSetsWorkingLoadTieGoesToTheLatestSet() throws {
        // Four required sets: two at 50, two at 40 - a tie.
        SessionStateStore.clear()
        let exercise = try XCTUnwrap(Catalog.exercise(id: "dumbbell-shoulder-press"))
        let context = ModelContext(makeInMemoryModelContainer())
        let clock = ManualClock(now: Date(timeIntervalSince1970: 1_800_600_000))
        try logAllSetsSession(
            exercise: exercise, context: context, clock: clock,
            loads: [50, 50, 40, 40], reps: [8, 8, 10, 10], setCount: 4
        )
        let engine = makeEngine(context: context, clock: clock)
        let plan = allSetsPlan(exercise: exercise, setCount: 4, reps: wideRange)
        XCTAssertTrue(engine.start(plan: plan))
        let target = engine.target(for: plan.items[0])
        XCTAssertEqual(target.loadValue, 40, "tie: the load of the latest set wins")
        XCTAssertEqual(target.effortValue, 11)
    }

    func testAllSetsGateEarnedProgressesLoadAndRestartsAtTheBottom() throws {
        let targets = try allSetsTargets(loads: [40, 40, 40], reps: [12, 12, 12])
        XCTAssertEqual(targets.map(\.loadValue), [45, 45, 45])
        XCTAssertEqual(targets.map(\.effortValue), [8, 8, 8])
    }

    func testAllSetsWithTooFewSetsLoggedNeverProgressesLoad() throws {
        let targets = try allSetsTargets(loads: [40, 40], reps: [12, 12])
        XCTAssertEqual(targets.map(\.loadValue), [40, 40, 40], "two of three required sets cannot earn the load")
        XCTAssertEqual(targets.map(\.effortValue), [12, 12, 12])
    }

    func testAllSetsAssistedWorkingLoadAndWeakestSetApplyToRelativeStrength() throws {
        SessionStateStore.clear()
        let exercise = try XCTUnwrap(Catalog.exercise(id: "dip"))
        let context = ModelContext(makeInMemoryModelContainer())
        let clock = ManualClock(now: Date(timeIntervalSince1970: 1_800_450_000))
        // Assistance 100/100/100 with 7,5,7 reps in a 4-8 range: same load,
        // weakest is 5, so the target is 6 — not the top of the range.
        try logAssistedAllSetsSession(exercise: exercise, context: context, clock: clock, reps: [7, 5, 7])
        let engine = makeEngine(context: context, clock: clock)
        let plan = allSetsPlan(exercise: exercise)
        XCTAssertTrue(engine.start(plan: plan))
        let targets = plan.items.map { engine.target(for: $0) }
        XCTAssertEqual(targets.map(\.loadValue), [100, 100, 100])
        XCTAssertEqual(targets.map(\.effortValue), [6, 6, 6])
    }

    // MARK: - Set below the range bottom (top-set gate)

    func testTopSetBelowTheRangeBottomHoldsLoadAndAsksTheBottom() throws {
        SessionStateStore.clear()
        let exercise = try XCTUnwrap(Catalog.exercise(id: "front-squat"))
        let context = ModelContext(makeInMemoryModelContainer())
        let clock = ManualClock(now: Date(timeIntervalSince1970: 1_800_700_000))
        try logStation(
            exercise: exercise, context: context, clock: clock,
            loads: [LoggedSetField.totalLoadID: 135], effort: 5
        )
        let engine = makeEngine(context: context, clock: clock)
        XCTAssertTrue(engine.start(plan: plan(exercise: exercise, prescription: .effort(reps: 8...10, note: nil))))
        let target = engine.target(for: try XCTUnwrap(engine.plan?.items.first))
        XCTAssertEqual(target.loadValue, 135)
        XCTAssertEqual(target.effortValue, 8)
    }

    // MARK: - Ramp rounds

    func testRampRoundsAreFullSetsAtTheRangeBottomAndNextTopSetStillComesFromRoundThree() throws {
        SessionStateStore.clear()
        let exercise = try XCTUnwrap(Catalog.exercise(id: "front-squat"))
        let context = ModelContext(makeInMemoryModelContainer())
        let clock = ManualClock(now: Date(timeIntervalSince1970: 1_800_700_000))
        try logStation(
            exercise: exercise, context: context, clock: clock,
            loads: [LoggedSetField.totalLoadID: 135], effort: 8
        )
        let rampPlan = SessionPlan(
            dayID: "ramp", dayName: "Ramp", category: .strength, wave: 1, isTestWeek: false,
            roundStyle: .stations,
            items: (1...4).map { round in
                PlannedItem(
                    id: "ramp-r\(round)", round: round, role: .work, slotID: "ramp",
                    exerciseID: exercise.id, exerciseName: exercise.name,
                    prescription: .effort(reps: 8...10, note: nil)
                )
            }
        )
        let engine = makeEngine(context: context, clock: clock)
        XCTAssertTrue(engine.start(plan: rampPlan))
        let targets = rampPlan.items.map { engine.target(for: $0) }
        XCTAssertEqual(targets.map(\.effortValue), [8, 8, 9, 9], "ramps at the bottom; round 3 is the real target; backoff keeps it")
        XCTAssertEqual(targets.prefix(3).map(\.loadValue), [115, 125, 135], "rack ramp: each step is reachable by adding plates")

        // Judgment is per round against that round's own target.
        let first = rampPlan.items[0]
        engine.setLoad(115, field: LoggedSetField.totalLoadID, for: first.id)
        engine.setEffort(8, for: first.id)
        XCTAssertEqual(engine.judgmentIgnoringStatus(for: first), .matched)
    }

    // MARK: - Layoff

    private func layoffTarget(
        exerciseID: String,
        logLoads: [String: Double],
        logEffort: Double,
        range: ClosedRange<Int> = 6...8,
        gapDays: Int
    ) throws -> (SessionEngine, PlannedItem, SlotTarget) {
        SessionStateStore.clear()
        let exercise = try XCTUnwrap(Catalog.exercise(id: exerciseID))
        let context = ModelContext(makeInMemoryModelContainer())
        let clock = ManualClock(now: Date(timeIntervalSince1970: 1_800_800_000))
        try logStation(exercise: exercise, context: context, clock: clock, loads: logLoads, effort: logEffort)
        clock.advance(by: Double(gapDays - 1) * day) // logStation already advanced one day
        let engine = makeEngine(context: context, clock: clock)
        XCTAssertTrue(engine.start(plan: plan(exercise: exercise, prescription: .effort(reps: range, note: nil))))
        let item = try XCTUnwrap(engine.plan?.items.first)
        return (engine, item, engine.target(for: item))
    }

    func testRecentLoggedWorkProgressesNormally() throws {
        let (_, _, target) = try layoffTarget(
            exerciseID: "dumbbell-shoulder-press",
            logLoads: [LoggedSetField.totalLoadID: 40], logEffort: 7, gapDays: 10
        )
        XCTAssertEqual(target.loadValue, 40)
        XCTAssertEqual(target.effortValue, 8)
    }

    func testAFewWeeksAwayHoldsTheLoadAndRestartsAtTheRangeBottom() throws {
        let (_, _, target) = try layoffTarget(
            exerciseID: "dumbbell-shoulder-press",
            logLoads: [LoggedSetField.totalLoadID: 40], logEffort: 8, gapDays: 30
        )
        XCTAssertEqual(target.loadValue, 40, "topped the range, but a month away must not add load")
        XCTAssertEqual(target.effortValue, 6)
        XCTAssertEqual(target.source, .doubleProgression)
    }

    func testTwoMonthsAwayStopsPrescribingButHistoryIsNotAFirstTime() throws {
        let (engine, item, target) = try layoffTarget(
            exerciseID: "dumbbell-shoulder-press",
            logLoads: [LoggedSetField.totalLoadID: 40], logEffort: 8, gapDays: 70
        )
        XCTAssertEqual(target, SlotTarget(loadValue: nil, effortValue: nil, source: .empty))
        XCTAssertFalse(engine.targets.hasComputedTarget(for: item, exercise: engine.exercise(for: item)))
        XCTAssertNotNil(engine.targets.lastReferenceText(for: item, exercise: engine.exercise(for: item)),
                        "the Last: reference still shows after a long layoff")
        XCTAssertFalse(engine.history.priorSets(exerciseID: "dumbbell-shoulder-press").isEmpty,
                       "history says the exercise has been done; a layoff is not a first exposure")
    }

    func testLongLayoffOnAnUnloadedRangedSlotStopsPrescribing() throws {
        let (_, _, target) = try layoffTarget(
            exerciseID: "back-extension-bodyweight",
            logLoads: [:], logEffort: 12, range: 8...12, gapDays: 77
        )
        XCTAssertEqual(target, SlotTarget(loadValue: nil, effortValue: nil, source: .empty))
    }

    func testRelativeStrengthLayoffHoldsAssistanceThenStopsPrescribing() throws {
        let held = try layoffTarget(
            exerciseID: "dip",
            logLoads: [LoggedSetField.assistanceLoadID: 100], logEffort: 8, gapDays: 30
        ).2
        XCTAssertEqual(held.loadFieldID, LoggedSetField.assistanceLoadID)
        XCTAssertEqual(held.loadValue, 100, "topped the range, but no progression after a month away")
        XCTAssertEqual(held.effortValue, 6)

        let reset = try layoffTarget(
            exerciseID: "dip",
            logLoads: [LoggedSetField.assistanceLoadID: 100], logEffort: 8, gapDays: 70
        ).2
        XCTAssertEqual(reset, SlotTarget(loadValue: nil, effortValue: nil, source: .empty))
    }
}
