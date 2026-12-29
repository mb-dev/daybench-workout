import XCTest
@testable import WorkoutFlow
@testable import WorkoutCore

/// A timed exercise's live HR must be visible BEFORE the play control is
/// tapped — "samples visible always, counted only while running." The
/// engine reads the provider directly (no cached loop state), so the
/// preview can't die with a stalled task; counting still only happens
/// on running ticks. Runs on real wall time for the tick assertions.
@MainActor
final class TimedHeartRatePreviewTests: XCTestCase {
    override func setUpWithError() throws {
        try skipUnlessSlowTimingEnabled()
    }

    private func startRide(_ engine: SessionEngine) {
        let plan = ProgramBlueprints.sunday.plan(at: ProgramClock(anchorDate: .now).position(on: .now))
        XCTAssertTrue(engine.start(plan: plan))
    }

    func testIdleStateShowsLiveHeartRateButDoesNotCountIt() async throws {
        let engine = SessionEngine()
        engine.heartRateProvider = SyntheticHeartRateProvider(currentHeartRate: 92)
        startRide(engine)

        XCTAssertEqual(engine.timedState, .idle, "must not auto-start")
        try await Task.sleep(for: .milliseconds(1200))

        XCTAssertEqual(engine.currentTimedHeartRate, 92, "idle HR must preview live, before play is tapped")
        XCTAssertTrue(engine.state?.cardio.blockSamples.isEmpty ?? false, "an idle preview must never be counted as a served/ridden sample")
    }

    func testStartingCountsSamplesTheSameWayTheIdlePreviewShowedThem() async throws {
        let engine = SessionEngine()
        engine.heartRateProvider = SyntheticHeartRateProvider(currentHeartRate: 128)
        startRide(engine)

        engine.toggleTimedExercise()
        XCTAssertEqual(engine.timedState, .running)
        try await Task.sleep(for: .milliseconds(1200))

        XCTAssertEqual(engine.currentTimedHeartRate, 128)
        XCTAssertFalse(engine.state?.cardio.blockSamples.isEmpty ?? true, "once running, the same live HR must actually be counted")
    }

    /// The old loop-cached preview could die with a stalled task; the
    /// engine derives the preview from the provider on every read, so
    /// even with the tick task cancelled the preview stays live — and
    /// foregrounding re-arms ticking for the counting path.
    func testPreviewSurvivesAStalledTickTaskAndForegroundingReArmsCounting() async throws {
        let engine = SessionEngine()
        engine.heartRateProvider = SyntheticHeartRateProvider(currentHeartRate: 101)
        startRide(engine)
        XCTAssertEqual(engine.timedState, .idle)

        engine.tickTask?.cancel()
        engine.tickTask = nil
        XCTAssertEqual(engine.currentTimedHeartRate, 101, "the preview derives from the provider — it cannot die with a task")

        engine.toggleTimedExercise()
        engine.applicationDidBecomeActive()
        try await Task.sleep(for: .milliseconds(1200))
        XCTAssertFalse(engine.state?.cardio.blockSamples.isEmpty ?? true, "foregrounding must re-arm the tick loop so running samples count again")
    }
}
