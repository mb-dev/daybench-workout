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

    func testEveryActivityThePhoneNamesHasOneHere() {
        XCTAssertEqual(HeartRateActivity(.strength), .strengthTraining)
        XCTAssertEqual(HeartRateActivity(.mobility), .flexibility)
        XCTAssertEqual(HeartRateActivity(.stairs), .stairClimbing)
    }
}
