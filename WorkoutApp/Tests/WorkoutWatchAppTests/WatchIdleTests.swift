import XCTest
import WorkoutCore
import WorkoutFlow
@testable import WorkoutWatchApp

/// The Watch without a workout of its own.
@MainActor
final class WatchIdleTests: XCTestCase {
    func testReconnectIsOfferedOnlyWhileThePhoneTrains() {
        let model = HeartRateBroadcastViewModel.shared
        let send = { (message: WatchCompanionMessage) in WatchCompanionCoordinator.shared.onMessage?(message) }
        send(WatchCompanionMessage(kind: .stop, timestamp: .now))
        XCTAssertFalse(model.phoneIsTraining())

        send(WatchCompanionMessage(kind: .heartbeat, sessionID: "p1", timestamp: .now))
        XCTAssertTrue(model.phoneIsTraining())
        XCTAssertFalse(model.phoneIsTraining(now: .now.addingTimeInterval(20 * 60)), "the phone fell silent")

        send(WatchCompanionMessage(kind: .stop, sessionID: "p1", timestamp: .now))
        XCTAssertFalse(model.phoneIsTraining(), "the workout ended on the phone")
    }

    /// A reconnect opens a new half on the Watch, not a new workout.
    func testTheClockCountsFromTheStartOnThePhone() {
        let model = HeartRateBroadcastViewModel.shared
        let start = Date.now.addingTimeInterval(-126)
        WatchCompanionCoordinator.shared.onMessage?(WatchCompanionMessage(
            kind: .heartbeat, sessionID: "p2", timestamp: .now.addingTimeInterval(1), workoutStartedAt: start
        ))
        XCTAssertEqual(model.clockStart, start)
        WatchCompanionCoordinator.shared.onMessage?(WatchCompanionMessage(
            kind: .stop, sessionID: "p2", timestamp: .now.addingTimeInterval(2)
        ))
    }

    func testEveryActivityThePhoneNamesHasOneHere() {
        XCTAssertEqual(HeartRateActivity(.strength), .strengthTraining)
        XCTAssertEqual(HeartRateActivity(.mobility), .flexibility)
        XCTAssertEqual(HeartRateActivity(.stairs), .stairClimbing)
    }
}
