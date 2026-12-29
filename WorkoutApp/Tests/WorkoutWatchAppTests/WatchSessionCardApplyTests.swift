import XCTest
import WorkoutCore
import WorkoutFlow
@testable import WorkoutWatchApp

@MainActor
final class WatchSessionCardApplyTests: XCTestCase {
    private func card(session: String?, heading: String = "Round 1 of 3") -> WatchSessionCard {
        WatchSessionCard(sessionID: session, heading: heading, lines: [.init(id: "a", name: "Squat", target: "135 lbs × 8")])
    }

    func testMatchingSessionApplies() {
        XCTAssertTrue(HeartRateBroadcastViewModel.shouldApplySessionCard(
            card(session: "p1"), activePhoneSessionID: "p1", state: .broadcasting))
        XCTAssertTrue(HeartRateBroadcastViewModel.shouldApplySessionCard(
            card(session: "p1"), activePhoneSessionID: "p1", state: .pausedWaitingForPhone))
    }

    func testOtherSessionDoesNotApply() {
        XCTAssertFalse(HeartRateBroadcastViewModel.shouldApplySessionCard(
            card(session: "old"), activePhoneSessionID: "p1", state: .broadcasting))
        XCTAssertFalse(HeartRateBroadcastViewModel.shouldApplySessionCard(
            card(session: nil), activePhoneSessionID: "p1", state: .broadcasting))
    }

    func testIdleStateOrUnboundSessionDoesNotApply() {
        XCTAssertFalse(HeartRateBroadcastViewModel.shouldApplySessionCard(
            card(session: "p1"), activePhoneSessionID: "p1", state: .idle))
        XCTAssertFalse(HeartRateBroadcastViewModel.shouldApplySessionCard(
            card(session: "p1"), activePhoneSessionID: nil, state: .broadcasting))
    }

    func testEmptyCardForTheActiveSessionApplies() {
        let empty = WatchSessionCard.empty(sessionID: "p1")
        XCTAssertTrue(empty.isEmpty)
        XCTAssertTrue(HeartRateBroadcastViewModel.shouldApplySessionCard(
            empty, activePhoneSessionID: "p1", state: .broadcasting))
    }
}
