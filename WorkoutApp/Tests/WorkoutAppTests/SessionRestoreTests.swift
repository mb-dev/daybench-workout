import XCTest
import SwiftData
import WorkoutCore
import WorkoutFlow
@testable import WorkoutApp

/// `SessionEngine.restoreActiveSessionIfNeeded()` across a simulated
/// relaunch — a brand-new engine instance over the same
/// `ModelContext`/`SessionStateStore`, with nothing carried over in
/// memory from the interrupted one. The saved `SessionState` carries the
/// whole plan, so restore never needs a registry lookup — these plans
/// use ids no registry knows, proving that.
final class SessionRestoreTests: XCTestCase {
    override func tearDown() {
        SessionStateStore.clear()
        super.tearDown()
    }

    @MainActor
    func testRestoreMidRoundResumesSameSlotsAndStepAfterALoggedRound() throws {
        SessionStateStore.clear()
        let container = try makeTestContainer()
        let plan = TestFixture.strengthPlan

        let original = SessionEngine()
        original.modelContext = container.mainContext
        XCTAssertTrue(original.start(plan: plan))
        XCTAssertEqual(original.phase, .superset)

        confirmCurrentRound(original, load: 90, reps: 6)
        // The fixture plan is round → stretch → round — completing round
        // one lands on the between-round stretch.
        XCTAssertEqual(original.phase, .exercise)
        let restoredStepNumber = original.stepNumber
        let sessionID = try XCTUnwrap(original.activeSessionRowID)

        // Simulate the app relaunching: a fresh engine, same store, same
        // model context, nothing held over in memory.
        let restored = SessionEngine()
        restored.modelContext = container.mainContext
        XCTAssertTrue(restored.restoreActiveSessionIfNeeded())

        XCTAssertEqual(restored.workoutName, "Test Strength Workout", "on screen without the wave")
        XCTAssertEqual(restored.activeSessionRowID, sessionID)
        XCTAssertEqual(restored.stepNumber, restoredStepNumber)
        XCTAssertEqual(restored.phase, .exercise)
        XCTAssertEqual(restored.plan?.items.map(\.exerciseID), plan.items.map(\.exerciseID))
        // Round one's logged work isn't just in memory — it was persisted
        // as a `WorkoutRound` before the simulated relaunch, and restore
        // doesn't touch it.
        let session = try XCTUnwrap(container.mainContext.fetch(FetchDescriptor<WorkoutSession>()).first)
        XCTAssertEqual(session.rounds.count, 1)
        XCTAssertEqual(session.rounds.first?.sets.count, TestFixture.stationIDs.count)
    }

    @MainActor
    func testRestoreMidTimedBlockRecomputesCountdownFromElapsedClockTime() throws {
        SessionStateStore.clear()
        let container = try makeTestContainer()
        let clock = ManualClock(now: Date(timeIntervalSince1970: 1_700_000_000))
        // A custom ride under an id no registry knows — the saved state
        // carries its whole plan.
        let exerciseIDs = ["base-ride-easy-start", "base-ride-main-set", "base-ride-cooldown"]
        let plan = SessionPlan(
            dayID: "test-custom-ride",
            dayName: "Test Custom Ride",
            category: .cardio,
            wave: 1,
            isTestWeek: false,
            roundStyle: .circuit,
            items: exerciseIDs.map { exerciseID in
                PlannedItem(
                    id: "test-ride-\(exerciseID)",
                    round: 0,
                    role: .work,
                    exerciseID: exerciseID,
                    exerciseName: Catalog.exercise(id: exerciseID)?.name,
                    prescription: .timed
                )
            }
        )

        let original = SessionEngine(clock: clock)
        original.modelContext = container.mainContext
        XCTAssertTrue(original.start(plan: plan))
        XCTAssertEqual(original.phase, .timed)
        XCTAssertEqual(original.currentTimedExercise?.id, "base-ride-easy-start")
        // A timed exercise renders idle until the athlete taps ▶ (session
        // P0: nothing the athlete performs auto-starts) — this test is
        // about restore recomputing elapsed *running* time, so it has to
        // actually start the exercise first, same as a real ride.
        original.toggleTimedExercise()
        XCTAssertEqual(original.timedState, .running)

        // 90s into the 300s easy-start exercise, persist, then let another 30s
        // pass with the app "closed" (no ticking task running) before the
        // simulated relaunch — restore has to recompute from elapsed
        // clock time, not replay whatever was last written to disk.
        clock.advance(by: 90)
        // The engine persists on every mutation — nudging the actuals is
        // an honest "something persisted at 90s" marker.
        original.adjustTimedMetric(.cadence, by: 0)
        clock.advance(by: 30)

        let restored = SessionEngine(clock: clock)
        restored.modelContext = container.mainContext
        XCTAssertTrue(restored.restoreActiveSessionIfNeeded())

        XCTAssertEqual(restored.phase, .timed)
        XCTAssertEqual(restored.currentTimedExercise?.id, "base-ride-easy-start")
        XCTAssertEqual(restored.timedState, .running, "it was running when the app closed, so restore keeps it running")
        // The full 120s (90 before save + 30 with the app closed) counts
        // as served — closing the app doesn't stop a bike ride. Only an
        // explicit pause should ever freeze the countdown.
        XCTAssertEqual(restored.timedSecondsRemaining, 300 - 120)
    }

    @MainActor
    func testRestoreClearsStoreAndReturnsFalseWhenSessionAlreadyComplete() throws {
        SessionStateStore.clear()
        let container = try makeTestContainer()
        let original = SessionEngine()
        original.modelContext = container.mainContext
        XCTAssertTrue(original.start(plan: TestFixture.strengthPlan))
        confirmCurrentRound(original, load: 90, reps: 6)
        // Save (not discard) marks the session complete and clears the
        // active-session store itself — restoring afterward should be a
        // clean no-op, not a crash or a resurrected session.
        XCTAssertTrue(original.finish())

        let restored = SessionEngine()
        restored.modelContext = container.mainContext
        XCTAssertFalse(restored.restoreActiveSessionIfNeeded())
        XCTAssertEqual(restored.phase, .notStarted)
    }

    @MainActor
    func testSessionCardOnlyRestoresTheInFlightSessionItRepresents() throws {
        SessionStateStore.clear()
        let container = try makeTestContainer()
        let original = SessionEngine()
        original.modelContext = container.mainContext
        XCTAssertTrue(original.start(plan: TestFixture.strengthPlan))
        let activeID = try XCTUnwrap(original.activeSessionRowID)

        let restored = SessionEngine()
        restored.modelContext = container.mainContext
        XCTAssertFalse(restored.restoreActiveSessionIfNeeded(sessionID: "another-session"))
        XCTAssertEqual(restored.phase, .notStarted)

        XCTAssertTrue(restored.restoreActiveSessionIfNeeded(sessionID: activeID))
        XCTAssertEqual(restored.activeSessionRowID, activeID)
    }
}
