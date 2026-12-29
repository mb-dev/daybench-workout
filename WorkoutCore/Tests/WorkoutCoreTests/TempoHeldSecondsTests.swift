import XCTest
@testable import WorkoutCore

/// The tempo runner's measured held time: only seconds a countdown step
/// actually ran, attributed to the side being worked, surviving crash
/// restore.
final class TempoHeldSecondsTests: XCTestCase {
    private func exercise(
        steps: [TempoStep],
        repetitions: Int = 1,
        sides: SideMode = .bilateral
    ) -> Exercise {
        Exercise(
            id: "test-hold",
            name: "Test Hold",
            pattern: "Test",
            category: .mobility,
            tempo: ExerciseTempo(steps: steps, repetitions: repetitions),
            sides: sides
        )
    }

    func testSpokenStepsPausesAndIdleTimeAreNotHeld() {
        let drill = exercise(steps: [.spoken("Get set"), .fixed("Hold", seconds: 5)])
        var state = TempoRunner.initialState(for: drill)
        XCTAssertEqual(TempoRunner.tick(&state, exercise: drill), [], "idle ticks do nothing")
        XCTAssertEqual(state.heldSeconds, 0)

        _ = TempoRunner.start(&state, exercise: drill)
        XCTAssertEqual(state.mode, .speaking)
        XCTAssertEqual(state.heldSeconds, 0, "speech time is not hold time")
        _ = TempoRunner.spokenFinished(&state, exercise: drill)

        _ = TempoRunner.tick(&state, exercise: drill)
        _ = TempoRunner.tick(&state, exercise: drill)
        TempoRunner.pause(&state)
        _ = TempoRunner.tick(&state, exercise: drill)
        _ = TempoRunner.tick(&state, exercise: drill)
        XCTAssertEqual(state.heldSeconds, 2, "ticks while paused add nothing")

        _ = TempoRunner.resume(&state, exercise: drill)
        while state.mode == .running { _ = TempoRunner.tick(&state, exercise: drill) }
        XCTAssertEqual(state.mode, .complete)
        XCTAssertEqual(state.heldSeconds, 5, "the 5-second step counts exactly 5 seconds, announcement and count-in included")
    }

    func testHeldSecondsAreAttributedToTheSideBeingWorked() {
        let drill = exercise(steps: [.fixed("Hold", seconds: 4)], sides: .alternating)
        var state = TempoRunner.initialState(for: drill)
        _ = TempoRunner.start(&state, exercise: drill)
        while state.mode == .running { _ = TempoRunner.tick(&state, exercise: drill) }
        XCTAssertEqual(state.mode, .paused, "one rep per side waits at the side switch")
        XCTAssertEqual(state.heldSeconds(side: .left), 4)
        XCTAssertEqual(state.heldSeconds(side: .right), 0)

        _ = TempoRunner.resume(&state, exercise: drill)
        while state.mode == .running { _ = TempoRunner.tick(&state, exercise: drill) }
        XCTAssertEqual(state.heldSeconds(side: .left), 4)
        XCTAssertEqual(state.heldSeconds(side: .right), 4)
        XCTAssertEqual(state.heldSeconds, 8)
    }

    func testRestartingADrillDiscardsThePreviousRunsHeldTime() {
        let drill = exercise(steps: [.fixed("Hold", seconds: 3)])
        var state = TempoRunner.initialState(for: drill)
        _ = TempoRunner.start(&state, exercise: drill)
        while state.mode == .running { _ = TempoRunner.tick(&state, exercise: drill) }
        XCTAssertEqual(state.heldSeconds, 3)
        _ = TempoRunner.start(&state, exercise: drill)
        XCTAssertEqual(state.heldSeconds, 0)
    }

    func testHeldTimeSurvivesCrashRestoreRoundTrip() throws {
        let drill = exercise(steps: [.fixed("Hold", seconds: 9)], sides: .alternating)
        var state = TempoRunner.initialState(for: drill)
        _ = TempoRunner.start(&state, exercise: drill)
        for _ in 0..<4 { _ = TempoRunner.tick(&state, exercise: drill) }

        let decoded = try JSONDecoder().decode(TempoState.self, from: JSONEncoder().encode(state))
        XCTAssertEqual(decoded, state)
        XCTAssertEqual(decoded.heldSeconds(side: .left), 4)
    }

    func testStateSavedBeforeHeldTimeExistedDecodesAsNothingHeld() throws {
        let drill = exercise(steps: [.fixed("Hold", seconds: 9)])
        var state = TempoRunner.initialState(for: drill)
        _ = TempoRunner.start(&state, exercise: drill)
        _ = TempoRunner.tick(&state, exercise: drill)

        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(state)) as? [String: Any])
        XCTAssertNotNil(json.removeValue(forKey: "heldSecondsBySide"), "the field must be encoded under this key")
        let legacy = try JSONSerialization.data(withJSONObject: json)

        let decoded = try JSONDecoder().decode(TempoState.self, from: legacy)
        XCTAssertEqual(decoded.heldSeconds, 0)
        XCTAssertEqual(decoded.stepIndex, state.stepIndex)
        XCTAssertEqual(decoded.remainingInStep, state.remainingInStep)
    }
}
