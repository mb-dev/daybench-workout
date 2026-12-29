import XCTest
import WorkoutFlow
@testable import WorkoutApp

final class WorkoutMomentPolicyTests: XCTestCase {
    private let baseline = WorkoutMomentState(
        setCompletionSequence: 1,
        liveWinSequence: 1,
        restSecondsRemaining: 10,
        phase: .exercise
    )

    func testOrdinarySetGetsTheQuietWorkoutCue() {
        var next = baseline
        next.setCompletionSequence += 1
        XCTAssertEqual(WorkoutMomentPolicy.moment(from: baseline, to: next), .setCompleted)
    }

    func testPersonalWinSuppressesSimultaneousSetCue() {
        var next = baseline
        next.setCompletionSequence += 1
        next.liveWinSequence += 1
        XCTAssertEqual(WorkoutMomentPolicy.moment(from: baseline, to: next), .personalWin)
    }

    func testWorkoutCompletionHasHighestPriority() {
        var next = baseline
        next.setCompletionSequence += 1
        next.liveWinSequence += 1
        next.phase = .complete
        XCTAssertEqual(WorkoutMomentPolicy.moment(from: baseline, to: next), .workoutCompleted)
    }

    func testOnlyTheIntervalBoundaryProducesARestCue() {
        var ticking = baseline
        ticking.restSecondsRemaining = 9
        XCTAssertNil(WorkoutMomentPolicy.moment(from: baseline, to: ticking))

        var finished = baseline
        finished.restSecondsRemaining = 0
        XCTAssertEqual(WorkoutMomentPolicy.moment(from: baseline, to: finished), .intervalCompleted)
    }
}
