import XCTest
@testable import WorkoutFlow
@testable import WorkoutCore

/// The logbook rail's current-exercise row has no separate "Start"
/// button — the phase chip itself is the control
/// (`SessionEngine.toggleTempo(for:)`). These tests prove the three
/// things that matter about that control: the timer stays inert until
/// explicitly toggled, toggling actually begins phase progression, and
/// manually completing an exercise that was never started still logs
/// real work (as `LoggedSet` rows, the merged ledger) rather than
/// silently advancing past it.
final class MobilityExerciseTimerControlTests: XCTestCase {
    private var utcCalendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        calendar.firstWeekday = 2
        return calendar
    }

    private func date(year: Int, month: Int, day: Int) -> Date {
        utcCalendar.date(from: DateComponents(year: year, month: month, day: day, hour: 12))!
    }

    /// Tuesday starts at the first authored circuit exercise, leaving
    /// the driver with `phase == .exercise` and a fresh, never-started
    /// tempo state.
    @MainActor
    private func startTuesdayAtFirstExercise(_ driver: ScenarioDriver) {
        XCTAssertTrue(driver.startTodaysWorkout())
        if driver.currentSession().phase == .timed {
            driver.advanceExercise() // Zone-2 Spin now precedes the mobility circuit.
        }
        XCTAssertEqual(driver.currentSession().phase, .exercise, "expected the first authored circuit exercise")
    }

    @MainActor
    private func currentExerciseRow(_ driver: ScenarioDriver) -> ExerciseRowModel? {
        driver.engine.rows.compactMap { row -> ExerciseRowModel? in
            guard case .exercise(let model) = row, model.placement == .current else { return nil }
            return model
        }.first
    }

    @MainActor
    func testSingleRepAlternatingStretchDescribesOneRepPerSideInsteadOfTwoReps() throws {
        let thursday = date(year: 2026, month: 1, day: 8)
        let driver = ScenarioDriver(anchorDate: thursday, calendar: utcCalendar)
        let calf = try XCTUnwrap(Catalog.exercise(id: "practice-break-calf-straight"))
        let plan = SessionPlan(
            dayID: "test-calf-break",
            dayName: "Calf Break",
            category: .mobility,
            purpose: "movement_break",
            wave: 1,
            isTestWeek: false,
            roundStyle: .circuit,
            items: [
                PlannedItem(
                    id: "test-calf-break-r1",
                    round: 1,
                    role: .work,
                    exerciseID: calf.id,
                    exerciseName: calf.name,
                    prescription: .tempo
                )
            ]
        )
        XCTAssertTrue(driver.engine.start(plan: plan))

        let item = try XCTUnwrap(driver.engine.currentItem)
        XCTAssertEqual(item.exerciseID, "practice-break-calf-straight")
        var row = try XCTUnwrap(currentExerciseRow(driver))
        XCTAssertEqual(row.tempo?.progressLabel, "1 rep per side")
        XCTAssertEqual(row.tempo?.sideLabel, "Left")

        driver.engine.mutateState { state in
            var entry = state[entry: item.id]
            entry.tempo?.pass = 2
            state[entry: item.id] = entry
        }
        row = try XCTUnwrap(currentExerciseRow(driver))
        XCTAssertEqual(row.tempo?.progressLabel, "1 rep per side")
        XCTAssertEqual(row.tempo?.sideLabel, "Right")
    }

    @MainActor
    func testMultiRepBlockedStretchShowsPerSideRepProgress() throws {
        let tuesday = date(year: 2026, month: 1, day: 6)
        let driver = ScenarioDriver(anchorDate: tuesday, calendar: utcCalendar)
        startTuesdayAtFirstExercise(driver)
        let item = try XCTUnwrap(driver.engine.currentItem)

        var row = try XCTUnwrap(currentExerciseRow(driver))
        XCTAssertEqual(row.tempo?.progressLabel, "Rep 1/3 per side")
        XCTAssertEqual(row.tempo?.sideLabel, "Left")

        driver.engine.mutateState { state in
            var entry = state[entry: item.id]
            entry.tempo?.pass = 3
            state[entry: item.id] = entry
        }
        row = try XCTUnwrap(currentExerciseRow(driver))
        XCTAssertEqual(row.tempo?.progressLabel, "Rep 3/3 per side")
        XCTAssertEqual(row.tempo?.sideLabel, "Left")
    }

    // MARK: - 1. Inert until started

    @MainActor
    func testAnExercisesTimerDoesNotRunUntilStarted() throws {
        let start = date(year: 2026, month: 1, day: 6) // Tuesday
        let driver = ScenarioDriver(anchorDate: start, calendar: utcCalendar)
        startTuesdayAtFirstExercise(driver)
        let item = try XCTUnwrap(driver.engine.currentItem)

        let tempo = driver.engine.entry(for: item.id).tempo
        XCTAssertEqual(tempo?.mode, .idle, "a freshly-entered exercise must not auto-start")
        XCTAssertEqual(tempo?.remainingInStep, 0)

        // Time passing on its own (no toggle) must not move the phase —
        // there is no background countdown ticking without an explicit
        // start, unlike a rest/timed countdown which runs from entry.
        driver.setClock(to: start.addingTimeInterval(30))
        XCTAssertEqual(driver.engine.entry(for: item.id).tempo?.mode, .idle)
    }

    // MARK: - 2. Starting begins phase progression

    @MainActor
    func testTogglingTheCurrentExerciseTimerStartsPhaseProgression() throws {
        let start = date(year: 2026, month: 1, day: 6)
        let driver = ScenarioDriver(anchorDate: start, calendar: utcCalendar)
        startTuesdayAtFirstExercise(driver)
        let item = try XCTUnwrap(driver.engine.currentItem)

        XCTAssertEqual(driver.engine.entry(for: item.id).tempo?.mode, .idle)
        driver.engine.toggleTempo(for: item)

        // Rack Side Stretch's tempo has no rep range to dial in first, so
        // toggling idle goes straight to running with a live countdown.
        XCTAssertEqual(driver.engine.entry(for: item.id).tempo?.mode, .running, "one tap on the idle chip must start the tempo loop")
        XCTAssertNotNil(driver.engine.tempoAudioSchedule, "a running phase must publish one sample-timed phone audio interval")

        // A second toggle while running must pause it, not restart or
        // no-op — the same chip is both controls.
        driver.engine.toggleTempo(for: item)
        XCTAssertEqual(driver.engine.entry(for: item.id).tempo?.mode, .paused)
        XCTAssertNil(driver.engine.tempoAudioSchedule, "pausing must stop the phone tempo track")

        driver.engine.toggleTempo(for: item)
        XCTAssertEqual(driver.engine.entry(for: item.id).tempo?.mode, .running, "toggling a paused timer must resume it")
    }

    @MainActor
    func testRunningTempoCatchesUpFromWallClockAfterBackgroundDelay() throws {
        let start = date(year: 2026, month: 1, day: 6)
        let driver = ScenarioDriver(anchorDate: start, calendar: utcCalendar)
        startTuesdayAtFirstExercise(driver)
        let item = try XCTUnwrap(driver.engine.currentItem)

        driver.engine.toggleTempo(for: item)
        let initial = try XCTUnwrap(driver.engine.entry(for: item.id).tempo?.remainingInStep)
        let elapsed = min(5, max(initial - 1, 1))

        driver.setClock(to: start.addingTimeInterval(TimeInterval(elapsed)))
        driver.engine.applicationDidBecomeActive()

        XCTAssertEqual(
            driver.engine.entry(for: item.id).tempo?.remainingInStep,
            initial - elapsed,
            "a delayed callback must consume elapsed wall time instead of stretching the tempo"
        )

        // Re-observing the same instant must not invent another second.
        driver.engine.tick()
        XCTAssertEqual(driver.engine.entry(for: item.id).tempo?.remainingInStep, initial - elapsed)
    }

    @MainActor
    func testTempoAudioProjectionUsesAbsoluteDatesAndSpansAutomaticPhaseBoundaries() throws {
        let start = date(year: 2026, month: 1, day: 6)
        let driver = ScenarioDriver(anchorDate: start, calendar: utcCalendar)
        startTuesdayAtFirstExercise(driver)
        let item = try XCTUnwrap(driver.engine.currentItem)
        driver.engine.toggleTempo(for: item)

        let initial = try XCTUnwrap(driver.engine.tempoAudioSchedule)
        XCTAssertEqual(initial.cues.first?.date, initial.phaseStartedAt)
        XCTAssertTrue(initial.cues.contains { $0.date >= initial.deadline })
        XCTAssertGreaterThan(initial.coverageEndsAt, initial.deadline)

        driver.setClock(to: start.addingTimeInterval(1))
        driver.engine.applicationDidBecomeActive()
        let advanced = try XCTUnwrap(driver.engine.tempoAudioSchedule)
        XCTAssertEqual(
            advanced.generation,
            initial.generation,
            "one uninterrupted run must not restart the sample timeline at each engine tick"
        )
    }

    @MainActor
    func testRunningTempoRepairsSavedUndoubledPerSidePassCount() throws {
        let start = date(year: 2026, month: 1, day: 6)
        let driver = ScenarioDriver(anchorDate: start, calendar: utcCalendar)
        startTuesdayAtFirstExercise(driver)
        let item = try XCTUnwrap(driver.engine.currentItem)
        let exercise = try XCTUnwrap(driver.engine.exercise(for: item))
        let repetitions = try XCTUnwrap(exercise.tempo?.repetitions)
        let expectedTotal = TempoRunner.totalPasses(perSideCount: repetitions, sides: exercise.sides)
        XCTAssertGreaterThan(expectedTotal, repetitions, "sanity check: this drill is per-side")

        driver.engine.toggleTempo(for: item)
        driver.engine.mutateState { state in
            var entry = state[entry: item.id]
            var tempo = try! XCTUnwrap(entry.tempo)
            tempo.totalPasses = repetitions
            entry.tempo = tempo
            state[entry: item.id] = entry
        }
        XCTAssertEqual(driver.engine.entry(for: item.id).tempo?.totalPasses, repetitions)

        driver.engine.tick()

        XCTAssertEqual(driver.engine.entry(for: item.id).tempo?.totalPasses, expectedTotal)
    }

    // MARK: - 3. Manual complete without ever starting still records

    @MainActor
    func testCompletingAnExerciseWithoutStartingStillLogsTheFullPrescribedWork() throws {
        let start = date(year: 2026, month: 1, day: 6)
        let driver = ScenarioDriver(anchorDate: start, calendar: utcCalendar)
        startTuesdayAtFirstExercise(driver)

        let item = try XCTUnwrap(driver.engine.currentItem)
        let exercise = try XCTUnwrap(driver.engine.exercise(for: item))
        XCTAssertEqual(driver.engine.entry(for: item.id).tempo?.mode, .idle, "this path must apply to an exercise that was never started")

        // ✓ with no measurement
        // filled in, timer never touched.
        driver.engine.completeTempoItem(item)

        let sets = driver.fetchLoggedSets().filter { $0.exerciseID == exercise.id }
        XCTAssertFalse(sets.isEmpty, "manually completing an unstarted exercise must still persist a LoggedSet, not silently skip it")
        // A blocked/alternating drill fans the total into an L/R set
        // each, so the credit to check is the sum across sides, not one
        // set alone. `tempo.repetitions` is a PER-SIDE count for a
        // per-side exercise — the engine doubles it into the actual
        // total passes, so full credit here is double the raw spec value
        // for a per-side exercise, not equal to it.
        let totalRepsCompleted = sets.reduce(0) { $0 + $1.reps }
        let expectedTotal = (exercise.tempo?.repetitions ?? 1) * (exercise.sides.isPerSide ? 2 : 1)
        XCTAssertEqual(totalRepsCompleted, expectedTotal, "an unstarted-but-confirmed exercise logs full credit for the prescribed reps (doubled for a per-side exercise), not zero")
    }

    /// Contrast case: an exercise that's actually skipped (not manually
    /// completed) must never log a set — only the manual ✓ path gets
    /// credit; skip still logs nothing, same as before this fix.
    @MainActor
    func testSkippingAnUnstartedExerciseStillLogsNothing() throws {
        let start = date(year: 2026, month: 1, day: 6)
        let driver = ScenarioDriver(anchorDate: start, calendar: utcCalendar)
        startTuesdayAtFirstExercise(driver)
        let item = try XCTUnwrap(driver.engine.currentItem)
        let exercise = try XCTUnwrap(driver.engine.exercise(for: item))

        driver.advanceExercise() // the Skip control

        let sets = driver.fetchLoggedSets().filter { $0.exerciseID == exercise.id }
        XCTAssertTrue(sets.isEmpty, "skip must never fabricate a logged set")
    }
}
