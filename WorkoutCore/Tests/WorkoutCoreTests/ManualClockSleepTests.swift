import XCTest
@testable import WorkoutCore

/// `ManualClock.sleep` is what lets every engine loop (rest/timed
/// tickers, tempo countdowns) be DRIVEN by a test's `advance` instead of
/// racing real time. Broken wake semantics either hang a driven loop
/// (sleeper never resumes) or un-gate it early (resumes before its
/// deadline) — both corrupt every suite built on top.
@MainActor
final class ManualClockSleepTests: XCTestCase {
    func testSleepWakesExactlyWhenTheClockCrossesItsDeadline() async {
        let clock = ManualClock(now: Date(timeIntervalSince1970: 0))
        var woke = false
        let wokeUp = expectation(description: "sleeper resumed")
        Task { @MainActor in
            try? await clock.sleep(seconds: 10)
            woke = true
            wokeUp.fulfill()
        }
        // Let the sleeper register its deadline before time moves — a
        // sleep measures from the clock at the moment of the call.
        for _ in 0..<5 { await Task.yield() }

        clock.advance(by: 9)
        for _ in 0..<10 { await Task.yield() }
        XCTAssertFalse(woke, "9s of a 10s sleep must still be suspended")

        clock.advance(by: 1)
        await fulfillment(of: [wokeUp], timeout: 2)
    }

    func testSetPastTheDeadlineWakesASleeper() async {
        let clock = ManualClock(now: Date(timeIntervalSince1970: 0))
        let wokeUp = expectation(description: "sleeper resumed")
        Task { @MainActor in
            try? await clock.sleep(seconds: 60)
            wokeUp.fulfill()
        }
        for _ in 0..<5 { await Task.yield() }

        clock.set(Date(timeIntervalSince1970: 61))
        await fulfillment(of: [wokeUp], timeout: 2)
    }

    func testNonPositiveSleepReturnsImmediately() async throws {
        let clock = ManualClock(now: Date(timeIntervalSince1970: 0))
        try await clock.sleep(seconds: 0)
        try await clock.sleep(seconds: -5)
    }

    func testCancellingTheTaskEndsItsSleepWithoutAnAdvance() async {
        let clock = ManualClock(now: Date(timeIntervalSince1970: 0))
        let ended = expectation(description: "sleep threw on cancel")
        let task = Task { @MainActor in
            do {
                try await clock.sleep(seconds: 3600)
                XCTFail("an un-advanced sleep must never resume normally")
            } catch {
                ended.fulfill()
            }
        }
        for _ in 0..<5 { await Task.yield() }

        task.cancel()
        await fulfillment(of: [ended], timeout: 2)
    }
}
