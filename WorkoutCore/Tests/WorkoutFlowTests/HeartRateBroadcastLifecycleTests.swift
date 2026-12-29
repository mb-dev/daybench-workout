import XCTest
@testable import WorkoutCore
@testable import WorkoutFlow

/// Tracker #49 (watch as a workout-agnostic HR broadcaster): the watch
/// only ever executes two verbs, "start broadcasting" and "stop
/// broadcasting". Start is exclusively an iPhone auto-launch; Stop can come
/// from either device. Both entry points must be idempotent — a duplicate
/// launch hint must never stack two broadcasts, and a stop signal arriving
/// after the broadcast already ended must be a silent no-op, never a
/// user-facing error. `HeartRateSession` (the `HKWorkoutSession` wrapper)
/// and `HeartRateBroadcastViewModel` (the watch screen) both gate their
/// `start()`/`end()` on these two enums' `canStart`/`canStop`/
/// `needsTeardown`, so testing the enums here exercises the actual
/// guards production code runs, not a parallel restatement of them.
final class HeartRateBroadcastLifecycleTests: XCTestCase {
    // MARK: - HeartRateBroadcastState (the watch screen's view model)

    func testBroadcastCanStartOnlyFromIdleOrFailed() {
        XCTAssertTrue(HeartRateBroadcastState.idle.canStart, "idle must accept an iPhone auto-launch hint")
        XCTAssertTrue(HeartRateBroadcastState.failed("HealthKit denied").canStart, "a failed attempt must be retryable")
        XCTAssertFalse(HeartRateBroadcastState.preparing.canStart, "a launch hint arriving mid-start must not stack a second session")
        XCTAssertFalse(HeartRateBroadcastState.broadcasting.canStart, "a launch hint arriving while already live must be a no-op")
        XCTAssertFalse(HeartRateBroadcastState.pausedWaitingForPhone.canStart, "a paused broadcast still owns its workout session")
    }

    func testBroadcastCanStopOnlyWhilePreparingOrBroadcasting() {
        XCTAssertTrue(HeartRateBroadcastState.preparing.canStop, "a Stop tap while a session is opening must still tear it down")
        XCTAssertTrue(HeartRateBroadcastState.broadcasting.canStop, "the ordinary case: stop a live broadcast")
        XCTAssertTrue(HeartRateBroadcastState.pausedWaitingForPhone.canStop, "a heartbeat-paused broadcast must remain stoppable")
        XCTAssertFalse(HeartRateBroadcastState.idle.canStop, "a redundant stop relay after the broadcast already ended must be silent")
        XCTAssertFalse(HeartRateBroadcastState.failed("x").canStop, "nothing was ever running after a failed start — stop is a no-op")
    }

    // MARK: - HeartRateSessionLifecycleState (the HKWorkoutSession wrapper)

    func testSessionCanStartFromIdleEndedOrFailedOnly() {
        for startable: HeartRateSessionLifecycleState in [.idle, .ended, .failed("x")] {
            XCTAssertTrue(startable.canStart, "\(startable) must accept a fresh start() call")
        }
        for notStartable: HeartRateSessionLifecycleState in [.preparing, .running, .stopping] {
            XCTAssertFalse(notStartable.canStart, "\(notStartable) is already opening/open/closing — start() must be a no-op")
        }
    }

    func testSessionNeedsTeardownOnlyWhileOpeningOpenOrClosing() {
        for open: HeartRateSessionLifecycleState in [.preparing, .running, .stopping] {
            XCTAssertTrue(open.needsTeardown, "\(open) has real HealthKit machinery to tear down")
        }
        for closedOrNeverOpened: HeartRateSessionLifecycleState in [.idle, .ended, .failed("x")] {
            XCTAssertFalse(
                closedOrNeverOpened.needsTeardown,
                "\(closedOrNeverOpened) — end() must be a silent no-op, never a user-facing error about a missing session"
            )
        }
    }

    // MARK: - Wire contract stays workout-agnostic

    func testStopBroadcastCommandCarriesNoPhoneSessionIdentity() throws {
        // The one message the phone ever sends the watch is a bare verb —
        // no session id, no exercise/block reference — so the watch has
        // nothing session-shaped to go stale or mismatch against.
        let message = WatchControlMessage(command: .stopBroadcast)
        let data = try XCTUnwrap(WatchControlMessageCodec.encode(message))
        let json = try XCTUnwrap(String(data: data, encoding: .utf8))
        XCTAssertEqual(json, #"{"command":"stopBroadcast"}"#, "the control message is exactly one field: the verb")
    }
}
