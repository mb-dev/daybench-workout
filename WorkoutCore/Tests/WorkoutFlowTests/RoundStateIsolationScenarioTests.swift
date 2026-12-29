import XCTest
@testable import WorkoutFlow
@testable import WorkoutCore

/// Round-boundary integrity for a strength day, engine edition. The
/// original suite pinned `prepareSlotsForNextRound` reset semantics on a
/// single shared slots array; the plan model makes that bug structurally
/// impossible (every round's station is its own `PlannedItem` with its
/// own entry), so these pin the surviving user-level contracts:
/// per-round persistence, advancement into the between-round rest stretch,
/// auto-complete on the last confirm, the explicit partial-round path,
/// and a crash-free finish for every session shape.
final class RoundStateIsolationScenarioTests: XCTestCase {
    private var utcCalendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        calendar.firstWeekday = 2
        return calendar
    }

    private func date(year: Int, month: Int, day: Int) -> Date {
        utcCalendar.date(from: DateComponents(year: year, month: month, day: day))!
    }

    /// Completing round 1 fully must persist exactly one set per station
    /// tagged `roundNumber == 1`, leave round 2's items freshly pending,
    /// and advance into the between-round rest stretch — never stall.
    @MainActor
    func testCompletingOneRoundPersistsItAndStartsTheRest() throws {
        let monday = date(year: 2026, month: 1, day: 5)
        let driver = ScenarioDriver(anchorDate: monday, calendar: utcCalendar)
        XCTAssertTrue(driver.startTodaysWorkout())

        let round1Items = driver.currentSession().stationItems
        XCTAssertGreaterThan(round1Items.count, 0, "sanity check — Monday's giant set has stations")
        for (index, item) in round1Items.enumerated() {
            driver.logSet(slot: index, load: plausibleLoad(for: item, in: driver), reps: 6)
        }
        driver.completeRound()

        let round1Sets = driver.fetchLoggedSets().filter { $0.round?.roundNumber == 1 }
        XCTAssertEqual(round1Sets.count, round1Items.count, "round 1 must persist exactly one set per station")

        XCTAssertEqual(driver.currentSession().phase, .exercise, "must advance into the rest-stretch step, not stay on round 1")
        XCTAssertEqual(driver.engine.currentItem?.role, .restStretch, "the programmed between-round limbering stretch must actually be current")
        XCTAssertEqual(driver.currentSession().currentExercise?.id, "practice-rest-chest")

        // Round 2's items are distinct plan items with their own entries —
        // they must read freshly pending, never pre-completed by round 1.
        driver.completeExercise()
        for item in driver.currentSession().stationItems {
            XCTAssertEqual(driver.engine.entry(for: item.id).status, .pending, "round 2 must start fresh, never pre-completed by round 1's confirm")
        }
    }

    /// Editing an already-persisted earlier round in place must land on
    /// the right persisted set and never touch the live round's entries.
    @MainActor
    func testEditingAnEarlierPersistedRoundNeverTouchesTheLiveRound() throws {
        let monday = date(year: 2026, month: 1, day: 5)
        let driver = ScenarioDriver(anchorDate: monday, calendar: utcCalendar)
        XCTAssertTrue(driver.startTodaysWorkout())

        let items = driver.currentSession().stationItems
        let firstExerciseID = try XCTUnwrap(items.first?.exerciseID)
        for (index, item) in items.enumerated() {
            driver.logSet(slot: index, load: plausibleLoad(for: item, in: driver), reps: 6)
        }
        driver.completeRound()
        driver.completeExercise()

        let liveStatusesBefore = driver.currentSession().stationItems.map { driver.engine.entry(for: $0.id).status }

        driver.editLoggedSet(round: 1, exerciseID: firstExerciseID, load: 999, reps: 3)

        let liveStatusesAfter = driver.currentSession().stationItems.map { driver.engine.entry(for: $0.id).status }
        XCTAssertEqual(liveStatusesAfter, liveStatusesBefore, "editing round 1's persisted set must not flip anything on round 2's live entries")
        let editedSet = try XCTUnwrap(driver.fetchLoggedSets().first { $0.round?.roundNumber == 1 && $0.exerciseID == firstExerciseID })
        XCTAssertEqual(editedSet.totalLoad(in: .current), 999, "the edit itself must still land on the right persisted set")
    }

    /// The owner's live repro shape: work rounds confirmed one after
    /// another. Every round boundary must advance into the programmed
    /// one-minute rest-stretch window
    /// and the next round must start fresh, all the way to `.complete`.
    @MainActor
    func testFreshSessionAdvancesThroughEveryWorkRoundBoundary() throws {
        let monday = date(year: 2026, month: 1, day: 5)
        let driver = ScenarioDriver(anchorDate: monday, calendar: utcCalendar)
        XCTAssertTrue(driver.startTodaysWorkout())
        XCTAssertEqual(driver.engine.phase, .superset)
        XCTAssertTrue(driver.fetchLoggedSets().isEmpty, "fresh strength sessions log no sets before round 1 entries")

        let totalWorkRounds = try XCTUnwrap(driver.engine.plan?.workRounds.count)
        XCTAssertGreaterThan(totalWorkRounds, 1, "Monday's giant set must have more than one work round for a boundary to even exist")

        for workRound in 1...totalWorkRounds {
            XCTAssertEqual(driver.engine.phase, .superset, "round \(workRound) must be live and confirmable")
            let items = driver.currentSession().stationItems
            for (index, item) in items.enumerated() {
                driver.logSet(slot: index, load: plausibleLoad(for: item, in: driver), reps: 6)
            }
            driver.completeRound()

            let roundSets = driver.fetchLoggedSets().filter { $0.round?.roundNumber == workRound }
            XCTAssertEqual(roundSets.count, items.count, "round \(workRound) must persist exactly one set per station before advancing")

            if workRound < totalWorkRounds {
                XCTAssertEqual(driver.engine.phase, .exercise, "round \(workRound)→\(workRound + 1) boundary must advance into rest stretch")
                XCTAssertEqual(driver.engine.currentItem?.role, .restStretch, "round \(workRound)→\(workRound + 1): the rest-stretch item must be current, not stalled")
                XCTAssertEqual(driver.currentSession().currentExercise?.id, "practice-rest-chest")
                driver.completeExercise()
                XCTAssertEqual(driver.engine.phase, .superset, "round \(workRound + 1) must become current and confirmable after rest")
                for item in driver.currentSession().stationItems {
                    XCTAssertEqual(driver.engine.entry(for: item.id).status, .pending, "round \(workRound + 1) must start with every station fresh")
                }
            } else {
                XCTAssertEqual(driver.engine.phase, .complete, "the final round must flow straight to complete, never stall")
            }
        }
    }

    /// Confirming the round's LAST station auto-completes the round — no
    /// separate button press needed. Second exposure so `confirmTarget`
    /// has a real computed target.
    @MainActor
    func testConfirmingTheLastStationAutoCompletesTheRoundWithoutAnExplicitButton() throws {
        let monday = date(year: 2026, month: 1, day: 5)
        let driver = ScenarioDriver(anchorDate: monday, calendar: utcCalendar)
        XCTAssertTrue(driver.startTodaysWorkout())
        driveCurrentWorkoutToCompletion(driver)
        XCTAssertTrue(driver.endSession())

        driver.advance(days: 7)
        XCTAssertTrue(driver.startTodaysWorkout())

        let items = driver.currentSession().stationItems
        XCTAssertGreaterThan(items.count, 1, "sanity check — a boundary needs more than one station")

        for index in 0..<(items.count - 1) {
            driver.confirmTarget(slot: index)
            XCTAssertEqual(driver.engine.phase, .superset, "the round must stay live until the LAST station is confirmed")
        }

        driver.confirmTarget(slot: items.count - 1)

        XCTAssertNotEqual(driver.engine.phase, .superset, "confirming the final station must auto-advance the round — no button press required")
        let sessionID = try XCTUnwrap(driver.fetchSessions().last?.id)
        let round1Sets = driver.fetchLoggedSets().filter { $0.round?.roundNumber == 1 && $0.round?.session?.id == sessionID }
        XCTAssertEqual(round1Sets.count, items.count, "auto-completing must still persist exactly one set per station")
    }

    /// The explicit "End round early" path must work for a genuinely
    /// PARTIAL round: some stations confirmed never auto-advances, and
    /// the explicit call persists only what was confirmed.
    @MainActor
    func testPartialRoundNeverAutoCompletesAndTheExplicitPathPersistsOnlyWhatWasConfirmed() throws {
        let monday = date(year: 2026, month: 1, day: 5)
        let driver = ScenarioDriver(anchorDate: monday, calendar: utcCalendar)
        XCTAssertTrue(driver.startTodaysWorkout())

        let items = driver.currentSession().stationItems
        XCTAssertGreaterThan(items.count, 1)

        for (index, item) in items.enumerated() where index < items.count - 1 {
            driver.logSet(slot: index, load: plausibleLoad(for: item, in: driver), reps: 6)
        }
        XCTAssertEqual(driver.engine.phase, .superset, "a partial round must never auto-complete on its own")

        driver.endRoundEarly()
        let round1Sets = driver.fetchLoggedSets().filter { $0.round?.roundNumber == 1 }
        XCTAssertEqual(round1Sets.count, items.count - 1, "ending early must persist exactly the confirmed stations, no more")
        XCTAssertNotEqual(driver.engine.phase, .superset, "ending early must still advance the round")
    }

    /// The between-round rest uses the programmed limbering stretch when
    /// present, and completing it advances into the next round.
    @MainActor
    func testBetweenRoundRestUsesProgrammedStretch() throws {
        let monday = date(year: 2026, month: 1, day: 5)
        let driver = ScenarioDriver(anchorDate: monday, calendar: utcCalendar)
        XCTAssertTrue(driver.startTodaysWorkout())
        for (index, item) in driver.currentSession().stationItems.enumerated() {
            driver.logSet(slot: index, load: plausibleLoad(for: item, in: driver), reps: 6)
        }
        driver.completeRound()

        XCTAssertEqual(driver.engine.phase, .exercise)
        let rest = try XCTUnwrap(driver.engine.currentItem)
        XCTAssertEqual(rest.role, .restStretch)
        XCTAssertEqual(rest.exerciseID, "practice-rest-chest")
        XCTAssertEqual(driver.currentSession().currentExercise?.tempo?.totalTargetSeconds, 35)
        XCTAssertEqual(driver.currentSession().currentExercise?.sides, .alternating)

        driver.completeExercise()
        XCTAssertEqual(driver.engine.phase, .superset, "completing the rest stretch must still advance into round 2")
    }

    /// Finish must never crash, for a cleanly walked session, mid-ramp,
    /// or with a duplicate/phantom set injected into a round — the
    /// summary accessors read every shape honestly.
    @MainActor
    func testFinishingNeverTrapsForAnySessionShape() throws {
        let monday = date(year: 2026, month: 1, day: 5)

        // Clean full walk.
        let driver = ScenarioDriver(anchorDate: monday, calendar: utcCalendar)
        XCTAssertTrue(driver.startTodaysWorkout())
        driveCurrentWorkoutToCompletion(driver)
        XCTAssertEqual(driver.engine.phase, .complete)
        _ = driver.engine.completedSessionSummary
        _ = driver.engine.completedWorkoutWins
        XCTAssertTrue(driver.endSession())

        // Mid-round finish.
        let midRound = ScenarioDriver(anchorDate: monday, calendar: utcCalendar)
        XCTAssertTrue(midRound.startTodaysWorkout())
        XCTAssertEqual(midRound.engine.phase, .superset, "still mid-round — never confirmed")
        XCTAssertTrue(midRound.endSession(), "Finish must succeed even mid-round, never crash")

        // Duplicate phantom set in a persisted round.
        let phantomDriver = ScenarioDriver(anchorDate: monday, calendar: utcCalendar)
        XCTAssertTrue(phantomDriver.startTodaysWorkout())
        for (index, item) in phantomDriver.currentSession().stationItems.enumerated() {
            phantomDriver.logSet(slot: index, load: plausibleLoad(for: item, in: phantomDriver), reps: 6)
        }
        phantomDriver.completeRound()
        let session = try XCTUnwrap(phantomDriver.fetchSessions().first)
        let round1 = try XCTUnwrap(session.rounds.first { $0.roundNumber == 1 })
        let original = try XCTUnwrap(round1.sets.first)
        let phantom = LoggedSet(
            date: original.date,
            exerciseID: original.exerciseID,
            exerciseName: original.exerciseName,
            patternID: original.patternID,
            pattern: original.pattern,
            fields: original.fields
        )
        phantom.round = round1
        round1.sets.append(phantom)
        phantomDriver.modelContext.insert(phantom)
        try phantomDriver.modelContext.save()

        driveCurrentWorkoutToCompletion(phantomDriver)
        _ = phantomDriver.engine.completedSessionSummary
        _ = phantomDriver.engine.completedWorkoutWins
        XCTAssertTrue(phantomDriver.endSession(), "Finish must still succeed with a duplicated set in one round")
    }
}
