import XCTest
@testable import WorkoutFlow
@testable import WorkoutCore

/// The tempo autopilot contract, on the pure reducer: per-side counts
/// double into total passes and every side actually runs (alternating
/// pass-by-pass, blocked side-by-side); adjustable phases auto-select
/// their prescribed maximum; blocked side changes pause for a fresh
/// Start tap. `TempoRunner` is tick-driven, so these are fully
/// deterministic — no wall time, no gate.
@MainActor
final class TempoAutopilotTests: XCTestCase {

    private func makeAlternating(repetitionsPerSide: Int, sides: SideMode = .alternating) -> Exercise {
        Exercise(
            id: "test-alternating-hold",
            name: "Test Alternating Hold",
            pattern: "Test",
            category: .mobility,
            cue: "Hold each side.",
            tempo: ExerciseTempo(steps: [.fixed("Hold", seconds: 1)], repetitions: repetitionsPerSide),
            sides: sides
        )
    }

    /// Drives a started tempo to completion on pure ticks, recording the
    /// side label at every pass boundary.
    private func runToCompletion(_ exercise: Exercise, maxTicks: Int = 500) -> (state: TempoState, sides: [String]) {
        var state = TempoRunner.initialState(for: exercise)
        var effects = TempoRunner.start(&state, exercise: exercise)
        if state.mode == .awaitingRepCount {
            effects += TempoRunner.confirmRepCount(&state, exercise: exercise)
        }
        var sides: [String] = []
        func noteSide() {
            if let side = TempoRunner.sideLabel(pass: state.pass, totalPasses: state.totalPasses, sides: exercise.sides),
               sides.last != side {
                sides.append(side)
            }
        }
        noteSide()
        var ticks = 0
        while state.mode != .complete, ticks < maxTicks {
            ticks += 1
            switch state.mode {
            case .speaking:
                _ = TempoRunner.spokenFinished(&state, exercise: exercise)
            case .running:
                _ = TempoRunner.tick(&state, exercise: exercise)
            case .paused:
                _ = TempoRunner.resume(&state, exercise: exercise)
            default:
                return (state, sides)
            }
            if state.mode != .complete {
                noteSide()
            }
        }
        _ = effects
        return (state, sides)
    }

    /// A single timed hold authored as `repetitions: 1` per side should
    /// pause before the second side, giving the athlete a Start affordance
    /// instead of silently beginning the right side.
    func testAlternatingSingleHoldWithRepetitionsOnePausesBeforeSecondSide() {
        let exercise = makeAlternating(repetitionsPerSide: 1)
        var state = TempoRunner.initialState(for: exercise)

        XCTAssertEqual(TempoRunner.start(&state, exercise: exercise), [.announce(text: "Left, rep 1. Hold", short: "Hold", budgetSeconds: 1)])
        XCTAssertEqual(TempoRunner.tick(&state, exercise: exercise), [.sideSwitch(side: "R")])
        XCTAssertEqual(state.mode, .paused)
        XCTAssertEqual(state.totalPasses, 2, "one hold per side doubles to exactly 2 total passes, not 1")
        XCTAssertEqual(TempoRunner.sideLabel(pass: state.pass, totalPasses: state.totalPasses, sides: exercise.sides), "R")

        XCTAssertEqual(TempoRunner.resume(&state, exercise: exercise), [.announce(text: "Right, rep 1. Hold", short: "Hold", budgetSeconds: 1)])
        XCTAssertEqual(TempoRunner.tick(&state, exercise: exercise), [.announce(text: "Done", short: nil, budgetSeconds: nil), .completed])
        XCTAssertEqual(state.mode, .complete)
    }

    func testCalfLeanWaitsForStartBeforeTheRightLeg() throws {
        let exercise = try XCTUnwrap(Catalog.exercise(id: "practice-calf-lean"))
        XCTAssertEqual(exercise.sides, .alternating)
        XCTAssertEqual(exercise.tempo?.repetitions, 1)
        XCTAssertEqual(exercise.tempo?.steps.map(\.label), ["Enter", "Hold"])

        var state = TempoRunner.initialState(for: exercise)
        XCTAssertEqual(
            TempoRunner.start(&state, exercise: exercise),
            [.announce(text: "Left, rep 1. Enter", short: "Enter", budgetSeconds: 1)]
        )
        state.remainingInStep = 1
        XCTAssertEqual(
            TempoRunner.tick(&state, exercise: exercise),
            [.announce(text: "Hold", short: "Hold", budgetSeconds: 47)]
        )
        state.remainingInStep = 1
        XCTAssertEqual(TempoRunner.tick(&state, exercise: exercise), [.sideSwitch(side: "R")])
        XCTAssertEqual(state.mode, .paused)
        XCTAssertEqual(TempoRunner.currentStep(state, exercise: exercise)?.label, "Enter")

        XCTAssertEqual(
            TempoRunner.resume(&state, exercise: exercise),
            [.announce(text: "Right, rep 1. Enter", short: "Enter", budgetSeconds: 1)]
        )
        XCTAssertEqual(state.mode, .running)
    }

    /// `repetitions: 4` per side must run 8 total passes, alternating
    /// every pass.
    func testAlternatingDrillWithFourRepsPerSideRunsEightPassesAlternating() {
        let (state, sides) = runToCompletion(makeAlternating(repetitionsPerSide: 4))
        XCTAssertEqual(state.mode, .complete)
        XCTAssertEqual(state.totalPasses, 8, "4 reps per side doubles to 8 total passes")
        XCTAssertEqual(sides, ["L", "R", "L", "R", "L", "R", "L", "R"], "alternates every single pass")
    }

    /// `.blocked` sides must run every pass on one side, then pause at
    /// the side switch until the athlete taps Start again.
    func testBlockedOrderingPausesAtTheSideSwitchUntilRestarted() {
        let exercise = makeAlternating(repetitionsPerSide: 3, sides: .blocked)
        var state = TempoRunner.initialState(for: exercise)
        XCTAssertEqual(TempoRunner.start(&state, exercise: exercise), [.announce(text: "Left, rep 1. Hold", short: "Hold", budgetSeconds: 1)])

        XCTAssertEqual(TempoRunner.tick(&state, exercise: exercise), [.announce(text: "Left, rep 2. Hold", short: "Hold", budgetSeconds: 1)])
        XCTAssertEqual(TempoRunner.tick(&state, exercise: exercise), [.announce(text: "Left, rep 3. Hold", short: "Hold", budgetSeconds: 1)])
        let switchEffects = TempoRunner.tick(&state, exercise: exercise)

        XCTAssertEqual(switchEffects, [.sideSwitch(side: "R")])
        XCTAssertEqual(state.mode, .paused)
        XCTAssertEqual(state.pass, 4)
        XCTAssertEqual(TempoRunner.sideLabel(pass: state.pass, totalPasses: state.totalPasses, sides: exercise.sides), "R")

        let resumeEffects = TempoRunner.resume(&state, exercise: exercise)
        XCTAssertEqual(resumeEffects, [.announce(text: "Right, rep 1. Hold", short: "Hold", budgetSeconds: 1)])
        XCTAssertEqual(state.mode, .running)
    }

    /// A bilateral exercise must NOT be doubled — `repetitions` is
    /// already the total, and no side is ever reported.
    func testNonAlternatingSpecRepetitionsAreNotDoubled() {
        let exercise = Exercise(
            id: "test-non-alternating",
            name: "Test Non-Alternating",
            pattern: "Test",
            category: .mobility,
            cue: "Hold both sides at once.",
            tempo: ExerciseTempo(steps: [.fixed("Hold", seconds: 1)], repetitions: 3)
        )
        let (state, sides) = runToCompletion(exercise)
        XCTAssertEqual(state.mode, .complete)
        XCTAssertEqual(state.totalPasses, 3, "no per-side mode, so the total pass count is exactly what's authored")
        XCTAssertTrue(sides.isEmpty, "a bilateral exercise never reports a side")
    }

    func testLoadedButterflyRunsLowerHoldLiftForEveryRep() throws {
        let exercise = try XCTUnwrap(Catalog.exercise(id: "practice-butterfly-press"))
        var state = TempoRunner.initialState(for: exercise)
        var enteredPhases: [String] = []

        _ = TempoRunner.start(&state, exercise: exercise)
        while state.mode != .complete {
            let phase = try XCTUnwrap(TempoRunner.currentStep(state, exercise: exercise)?.label)
            if enteredPhases.last != "\(state.pass):\(phase)" {
                enteredPhases.append("\(state.pass):\(phase)")
            }
            _ = TempoRunner.tick(&state, exercise: exercise)
        }

        let expected = (1...5).flatMap { rep in
            ["\(rep):Lower", "\(rep):Hold", "\(rep):Lift"]
        }
        XCTAssertEqual(enteredPhases, expected)
    }

    func testLoadedTempoWaitsForExplicitConfirmationAfterNaturalCompletion() throws {
        SessionStateStore.clear()
        defer { SessionStateStore.clear() }
        let engine = SessionEngine()
        let pose = try XCTUnwrap(Catalog.exercise(id: "practice-butterfly-press"))
        let item = PlannedItem(
            id: "loaded-butterfly-r1",
            round: 1,
            role: .work,
            slotID: "loaded-butterfly",
            exerciseID: pose.id,
            exerciseName: pose.name,
            prescription: .tempo
        )
        let plan = SessionPlan(
            dayID: "loaded-tempo-confirmation",
            dayName: "Loaded Tempo Confirmation",
            category: .mobility,
            wave: 1,
            isTestWeek: false,
            roundStyle: .circuit,
            items: [item]
        )
        XCTAssertTrue(engine.start(plan: plan))

        engine.mutateState { state in
            var entry = state[entry: item.id]
            var tempo = entry.tempo!
            tempo.mode = .complete
            tempo.pass = tempo.totalPasses
            entry.tempo = tempo
            state[entry: item.id] = entry
        }
        engine.handle(effects: [.completed], item: item, exercise: pose)

        XCTAssertEqual(engine.currentItem?.id, item.id, "loaded tempo must remain visible for weight entry")
        XCTAssertEqual(engine.entry(for: item.id).tempo?.mode, .complete)

        engine.setLoad(10, field: LoggedSetField.totalLoadID, for: item.id)
        engine.completeTempoItem(item)
        XCTAssertNil(engine.currentItem)
        engine.reset()
    }

    /// The forward-fold check is measured every session. Its timer ending
    /// must not walk past it: the session screen asks for the result, and
    /// confirming that is what logs and advances.
    func testMeasuredDrillWaitsForItsResultAfterNaturalCompletion() throws {
        SessionStateStore.clear()
        defer { SessionStateStore.clear() }
        let engine = SessionEngine()
        let fold = try XCTUnwrap(Catalog.exercise(id: "practice-fold-check"))
        let item = PlannedItem(
            id: "fold-r1", round: 1, role: .work, slotID: "fold",
            exerciseID: fold.id, exerciseName: fold.name, prescription: .tempo
        )
        let plan = SessionPlan(
            dayID: "measured-drill", dayName: "Measured Drill", category: .mobility,
            wave: 1, isTestWeek: false, roundStyle: .circuit, items: [item]
        )
        XCTAssertTrue(engine.start(plan: plan))
        XCTAssertNil(engine.itemAwaitingResultID, "nothing to ask for before the hold is done")

        engine.mutateState { state in
            var entry = state[entry: item.id]
            var tempo = entry.tempo!
            tempo.mode = .complete
            tempo.pass = tempo.totalPasses
            entry.tempo = tempo
            state[entry: item.id] = entry
        }
        engine.handle(effects: [.completed], item: item, exercise: fold)

        XCTAssertEqual(engine.currentItem?.id, item.id)
        XCTAssertEqual(engine.itemAwaitingResultID, item.id)
        guard case .exercise(let row)? = engine.rows.first(where: {
            if case .exercise(let model) = $0 { return model.itemID == item.id }
            return false
        }) else { return XCTFail("no row for the drill") }
        XCTAssertEqual(row.tempo?.resultPrompt, "Enter result")

        engine.setMeasurement("3", side: nil, for: item.id)
        engine.completeTempoItem(item)
        XCTAssertNil(engine.currentItem)
        XCTAssertNil(engine.itemAwaitingResultID)
        engine.reset()
    }

    func testUnmeasuredUnloadedDrillIsNotHeldForAResult() throws {
        SessionStateStore.clear()
        defer { SessionStateStore.clear() }
        let engine = SessionEngine()
        // Platform height is only measured in a test week.
        let hold = try XCTUnwrap(Catalog.exercise(id: "practice-hold-rear-thigh"))
        let item = PlannedItem(
            id: "hold-r1", round: 1, role: .work, slotID: "hold",
            exerciseID: hold.id, exerciseName: hold.name, prescription: .tempo
        )
        XCTAssertTrue(engine.start(plan: SessionPlan(
            dayID: "plain-drill", dayName: "Plain Drill", category: .mobility,
            wave: 1, isTestWeek: false, roundStyle: .circuit, items: [item]
        )))
        XCTAssertFalse(engine.needsResultEntry(item, exercise: hold))
        engine.reset()
    }

    func testBetweenRepRecoveryDoesNotRunAfterTheFinalRep() throws {
        let exercise = try XCTUnwrap(Catalog.exercise(id: "practice-hip-turn-lying"))
        let recovery = try XCTUnwrap(exercise.tempo?.steps.last)
        XCTAssertEqual(recovery.label, "Rest")
        XCTAssertTrue(recovery.betweenRepsOnly)
        XCTAssertEqual(exercise.tempo?.totalTargetSeconds, 68, "four reps need only three between-rep rests")

        var state = TempoRunner.initialState(for: exercise)
        _ = TempoRunner.start(&state, exercise: exercise)
        var restsEntered = 0
        var ticks = 0
        var previousStepIndex = -1
        while state.mode != .complete, ticks < 200 {
            if state.stepIndex != previousStepIndex {
                if TempoRunner.currentStep(state, exercise: exercise)?.label == "Rest" {
                    restsEntered += 1
                }
                previousStepIndex = state.stepIndex
            }
            _ = TempoRunner.tick(&state, exercise: exercise)
            ticks += 1
        }

        XCTAssertEqual(state.mode, .complete)
        XCTAssertEqual(restsEntered, 3, "four reps have three between-rep rests and no trailing rest")
    }

    func testSeatedHipTurnAlsoMarksItsRestAsBetweenRepsOnly() throws {
        let exercise = try XCTUnwrap(Catalog.exercise(id: "practice-hip-turn-seated"))
        XCTAssertEqual(exercise.tempo?.steps.last?.label, "Rest")
        XCTAssertEqual(exercise.tempo?.steps.last?.betweenRepsOnly, true)
        XCTAssertEqual(exercise.tempo?.totalTargetSeconds, 37, "six lifts need five between-rep rests")
    }

    /// Autopilot: an `.adjustable` phase auto-selects the prescribed
    /// maximum and logs exactly that — the run never stops to ask.
    func testAdjustablePhaseAutoAdvancesWithoutEverPausingForInput() {
        let exercise = Exercise(
            id: "test-adjustable",
            name: "Test Adjustable",
            pattern: "Test",
            category: .mobility,
            cue: "Auto-advancing hold.",
            tempo: ExerciseTempo(steps: [.adjustable("Hold", min: 1, max: 3)], repetitions: 2)
        )
        let (state, _) = runToCompletion(exercise)
        XCTAssertEqual(state.mode, .complete, "the exercise must finish on its own after a single start, both reps, no taps")
        XCTAssertEqual(state.recordedDurations, [3, 3], "the prescribed maximum is auto-selected and logged for every adjustable phase")
    }

    func testBladeRaiseStartsWithLiftAnnouncement() throws {
        let exercise = try XCTUnwrap(Catalog.exercise(id: "practice-blade-raise"))
        var state = TempoRunner.initialState(for: exercise)

        XCTAssertEqual(TempoRunner.start(&state, exercise: exercise), [])
        XCTAssertEqual(state.mode, .awaitingRepCount)

        let effects = TempoRunner.confirmRepCount(&state, exercise: exercise)

        XCTAssertEqual(effects, [.announce(text: "Left, rep 1. Lift", short: "Lift", budgetSeconds: 1)])
        XCTAssertEqual(TempoRunner.currentStep(state, exercise: exercise)?.label, "Lift")
    }

    func testInnerThighFlyStartsOpenAndRunBilaterally() throws {
        let exercise = try XCTUnwrap(Catalog.exercise(id: "practice-inner-thigh-fly"))
        XCTAssertEqual(exercise.sides, .bilateral)
        XCTAssertEqual(exercise.tempo?.repRange, 9...14)
        var state = TempoRunner.initialState(for: exercise)

        XCTAssertEqual(TempoRunner.start(&state, exercise: exercise), [])
        XCTAssertEqual(state.mode, .awaitingRepCount)

        let effects = TempoRunner.confirmRepCount(&state, exercise: exercise)

        XCTAssertEqual(effects, [.announce(text: "Open", short: "Open", budgetSeconds: 1)])
        XCTAssertEqual(TempoRunner.currentStep(state, exercise: exercise)?.label, "Open")
        XCTAssertEqual(state.totalPasses, 9)
    }

    func testHipSwitchIsOneAlternatingHoldPerSideWithStartBeforeRight() throws {
        let exercise = try XCTUnwrap(Catalog.exercise(id: "practice-rest-hip-switch"))
        XCTAssertEqual(exercise.sides, .alternating)
        XCTAssertEqual(exercise.tempo?.repetitions, 1)
        XCTAssertEqual(exercise.tempo?.steps.count, 1)

        var state = TempoRunner.initialState(for: exercise)
        XCTAssertEqual(state.totalPasses, 2)

        XCTAssertEqual(TempoRunner.start(&state, exercise: exercise), [.announce(text: "Left, rep 1. Hold", short: "Hold", budgetSeconds: 47)])
        XCTAssertEqual(TempoRunner.tick(&state, exercise: exercise), [])
        state.remainingInStep = 1
        XCTAssertEqual(TempoRunner.tick(&state, exercise: exercise), [.sideSwitch(side: "R")])
        XCTAssertEqual(state.mode, .paused)

        XCTAssertEqual(TempoRunner.resume(&state, exercise: exercise), [.announce(text: "Right, rep 1. Hold", short: "Hold", budgetSeconds: 47)])
        state.remainingInStep = 1
        XCTAssertEqual(TempoRunner.tick(&state, exercise: exercise), [.announce(text: "Done", short: nil, budgetSeconds: nil), .completed])
        XCTAssertEqual(state.mode, .complete)
    }

    func testSlowCalfRaiseHasStructuredRepRangeAndStartsWithLift() throws {
        let exercise = try XCTUnwrap(Catalog.exercise(id: "practice-slow-calf-raise"))
        XCTAssertEqual(exercise.category, .strength)
        XCTAssertEqual(exercise.tempo?.repRange, 11...17)
        var state = TempoRunner.initialState(for: exercise)

        XCTAssertEqual(TempoRunner.start(&state, exercise: exercise), [])
        XCTAssertEqual(state.mode, .awaitingRepCount)

        let effects = TempoRunner.confirmRepCount(&state, exercise: exercise)

        XCTAssertEqual(effects, [.announce(text: "Lift", short: "Lift", budgetSeconds: 1)])
        XCTAssertEqual(TempoRunner.currentStep(state, exercise: exercise)?.label, "Lift")
        XCTAssertEqual(state.totalPasses, 11)
    }

    /// Spoken phases interleaved with THREE
    /// adjustable phases per rep, per side) — every phase of both sides
    /// runs after the required Start at the side boundary.
    func testAPhaseMixedDrillCompletesAllPhasesOnBothSides() {
        let exercise = Exercise(
            id: "test-phase-mix",
            name: "Test Phase Mix",
            pattern: "Fold",
            category: .mobility,
            cue: "Phase mix.",
            tempo: ExerciseTempo(
                steps: [
                    .spoken("Set Up"),
                    .adjustable("Reach Out", min: 1, max: 1),
                    .adjustable("Float Up", min: 1, max: 1),
                    .spoken("Reset"),
                    .adjustable("Breathe Out", min: 1, max: 1),
                    .spoken("Finish"),
                ],
                repetitions: 1
            ),
            sides: .alternating
        )
        let (state, _) = runToCompletion(exercise)
        XCTAssertEqual(state.mode, .complete)
        XCTAssertEqual(state.recordedDurations.count, 6, "three adjustable phases per pass, two passes, all auto-run")
    }

    func testFoldLiftAnnouncementsResetToFourRepsOnTheSecondSide() throws {
        let exercise = try XCTUnwrap(Catalog.exercise(id: "practice-fold-lift"))
        XCTAssertEqual(exercise.sides, .blocked)
        XCTAssertEqual(exercise.tempo?.repetitions, 4)

        var state = TempoRunner.initialState(for: exercise)
        state.mode = .paused
        state.pass = 5
        XCTAssertEqual(
            TempoRunner.resume(&state, exercise: exercise),
            [.announceAndAwait(text: "Right, rep 1. Set Up")]
        )

        state.mode = .paused
        state.pass = 8
        state.stepIndex = 0
        state.remainingInStep = 0
        XCTAssertEqual(
            TempoRunner.resume(&state, exercise: exercise),
            [.announceAndAwait(text: "Right, rep 4. Set Up")]
        )
    }
}
