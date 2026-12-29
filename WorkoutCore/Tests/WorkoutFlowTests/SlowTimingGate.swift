import XCTest

/// Wall-clock suites are opt-in: `RUN_SLOW_TIMING=1 swift test` runs
/// them; the default suite stays pure logic and fast enough to run
/// after every change. What keeps each suite gated differs: the year
/// walk is compute-heavy by design (gate-tier program audit), the
/// speech suites measure real synthesis on real audio hardware, and
/// the timer suites simply predate the injectable engine clock
/// (`WorkoutClock.sleep` + `ManualClock`) — those can convert to
/// advance-driven time and drop their gates whenever next touched.
extension XCTestCase {
    func skipUnlessSlowTimingEnabled() throws {
        try XCTSkipUnless(
            ProcessInfo.processInfo.environment["RUN_SLOW_TIMING"] != nil,
            "wall-clock timing suite - run with RUN_SLOW_TIMING=1"
        )
    }
}
