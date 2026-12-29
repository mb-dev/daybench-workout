import XCTest
@testable import WorkoutFlow
@testable import WorkoutCore

/// Zero-touch watch HR: `SessionEngine` never imports HealthKit, so it
/// can't call `startWatchApp`/`sendToRemoteWorkoutSession` itself —
/// instead it exposes `onSessionStarted`/`onSessionEnded`
/// closures the app layer wires to the real HealthKit calls. These prove
/// the actual trigger conditions those closures fire under, independent
/// of HealthKit/the simulator: every workout category fires the launch
/// hook exactly once at `start()`, and every session-ending path (save-and-
/// finish, discard) must fire the stop hook.
final class WatchAutoLaunchScenarioTests: XCTestCase {
    private var utcCalendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        calendar.firstWeekday = 2
        return calendar
    }

    private func date(year: Int, month: Int, day: Int) -> Date {
        utcCalendar.date(from: DateComponents(year: year, month: month, day: day, hour: 12))!
    }

    @MainActor
    func testAStrengthOnlyDayFiresTheWatchLaunchHookExactlyOnce() {
        let monday = date(year: 2026, month: 1, day: 5) // Monday: squat day, no .timed item anywhere
        let driver = ScenarioDriver(anchorDate: monday, calendar: utcCalendar)
        var launchCount = 0
        driver.engine.onSessionStarted = { launchCount += 1 }

        XCTAssertTrue(driver.startTodaysWorkout())

        XCTAssertFalse(
            driver.engine.plan?.items.contains { $0.prescription == .timed } ?? true,
            "sanity check — Monday must genuinely have no .timed item for this test to mean anything"
        )
        XCTAssertEqual(launchCount, 1, "a strength-only day needs whole-workout heart rate too")
    }

    @MainActor
    func testADayWithATimedExerciseFiresTheWatchLaunchHookExactlyOnce() {
        let monday = date(year: 2026, month: 1, day: 5)
        let tuesday = date(year: 2026, month: 1, day: 6) // Tuesday: mobility day with a .timed item
        let driver = ScenarioDriver(anchorDate: monday, today: tuesday, calendar: utcCalendar)
        var launchCount = 0
        driver.engine.onSessionStarted = { launchCount += 1 }

        XCTAssertTrue(driver.startTodaysWorkout())

        XCTAssertTrue(
            driver.engine.plan?.items.contains { $0.prescription == .timed } ?? false,
            "sanity check — Tuesday must genuinely have a .timed item for this test to mean anything"
        )
        XCTAssertEqual(launchCount, 1, "a day with a timed exercise must launch the watch exactly once, at start()")
    }

    @MainActor
    func testSavingAndFinishingASessionFiresTheWatchStopHook() {
        let monday = date(year: 2026, month: 1, day: 5)
        let driver = ScenarioDriver(anchorDate: monday, calendar: utcCalendar)
        var stopCount = 0
        driver.engine.onSessionEnded = { stopCount += 1 }

        XCTAssertTrue(driver.startTodaysWorkout())
        XCTAssertTrue(driver.endSession())

        XCTAssertEqual(stopCount, 1, "ending (save & finish) a session must signal the watch to stop exactly once")
    }

    @MainActor
    func testDiscardingASessionFiresTheWatchStopHook() {
        let monday = date(year: 2026, month: 1, day: 5)
        let driver = ScenarioDriver(anchorDate: monday, calendar: utcCalendar)
        var stopCount = 0
        driver.engine.onSessionEnded = { stopCount += 1 }

        XCTAssertTrue(driver.startTodaysWorkout())
        XCTAssertTrue(driver.discardSession())

        XCTAssertEqual(stopCount, 1, "discarding a session must signal the watch to stop exactly once, same as ending one")
    }

    // MARK: - WatchControlMessage wire format

    func testWatchControlMessageRoundTripsThroughItsCodec() throws {
        let message = WatchControlMessage(command: .stopBroadcast)
        let data = try XCTUnwrap(WatchControlMessageCodec.encode(message))
        let decoded = try XCTUnwrap(WatchControlMessageCodec.decode(data))
        XCTAssertEqual(decoded, message)
    }

    func testWatchControlMessageCodecRejectsGarbage() {
        XCTAssertNil(WatchControlMessageCodec.decode(Data("not json".utf8)))
    }

    func testWatchCompanionHeartbeatRoundTripsThroughItsCodec() throws {
        let message = WatchCompanionMessage(
            kind: .heartbeat,
            sessionID: "phone-session",
            timestamp: Date(timeIntervalSince1970: 123)
        )
        let data = try XCTUnwrap(WatchCompanionMessageCodec.encode(message))
        XCTAssertEqual(WatchCompanionMessageCodec.decode(data), message)
    }

    func testWatchPermissionStatusRoundTripsThroughItsCodec() throws {
        let message = WatchCompanionMessage(
            kind: .status,
            status: .needsHealthAuthorization,
            sessionID: "phone-session"
        )
        let data = try XCTUnwrap(WatchCompanionMessageCodec.encode(message))
        XCTAssertEqual(WatchCompanionMessageCodec.decode(data), message)
    }

    func testWatchReconnectRequestRoundTripsThroughItsCodec() throws {
        let message = WatchCompanionMessage(
            kind: .reconnectRequest,
            sessionID: "phone-session",
            timestamp: Date(timeIntervalSince1970: 456)
        )
        let data = try XCTUnwrap(WatchCompanionMessageCodec.encode(message))
        XCTAssertEqual(WatchCompanionMessageCodec.decode(data), message)
    }

    func testWatchHeartbeatPolicyPausesThenEnds() {
        let policy = WatchHeartbeatPolicy(pauseAfter: 15, endAfter: 60)
        let heartbeat = Date(timeIntervalSince1970: 100)

        XCTAssertEqual(policy.action(lastHeartbeatAt: heartbeat, now: heartbeat.addingTimeInterval(14)), .healthy)
        XCTAssertEqual(policy.action(lastHeartbeatAt: heartbeat, now: heartbeat.addingTimeInterval(15)), .pause)
        XCTAssertEqual(policy.action(lastHeartbeatAt: heartbeat, now: heartbeat.addingTimeInterval(59)), .pause)
        XCTAssertEqual(policy.action(lastHeartbeatAt: heartbeat, now: heartbeat.addingTimeInterval(60)), .end)
    }

    func testDefaultWatchHeartbeatPolicyAllowsFiveMinutesOfPhoneBackgrounding() {
        let policy = WatchHeartbeatPolicy()
        let heartbeat = Date(timeIntervalSince1970: 100)

        XCTAssertEqual(policy.action(lastHeartbeatAt: heartbeat, now: heartbeat.addingTimeInterval(299)), .healthy)
        XCTAssertEqual(policy.action(lastHeartbeatAt: heartbeat, now: heartbeat.addingTimeInterval(300)), .pause)
        XCTAssertEqual(policy.action(lastHeartbeatAt: heartbeat, now: heartbeat.addingTimeInterval(1_799)), .pause)
        XCTAssertEqual(policy.action(lastHeartbeatAt: heartbeat, now: heartbeat.addingTimeInterval(1_800)), .end)
    }

    func testAStopFromBeforeThisWatchWorkoutIsIgnored() {
        let policy = WatchHeartbeatPolicy()
        let startedAt = Date(timeIntervalSince1970: 1_000)

        // The previous workout's stop, still cached in application context.
        XCTAssertFalse(policy.shouldAcceptStop(timestamp: startedAt.addingTimeInterval(-600), workoutStartedAt: startedAt))
        XCTAssertTrue(policy.shouldAcceptStop(timestamp: startedAt.addingTimeInterval(30), workoutStartedAt: startedAt))
        XCTAssertTrue(policy.shouldAcceptStop(timestamp: startedAt, workoutStartedAt: nil))
    }

    func testNewerFreshHeartbeatCanRebindAWatchFromCachedSessionContext() {
        let policy = WatchHeartbeatPolicy()
        let now = Date(timeIntervalSince1970: 1_000)
        let cachedHeartbeat = now.addingTimeInterval(-10)
        let newSessionHeartbeat = now.addingTimeInterval(-1)

        XCTAssertTrue(policy.shouldAcceptHeartbeat(timestamp: cachedHeartbeat, after: nil, now: now))
        XCTAssertTrue(
            policy.shouldAcceptHeartbeat(
                timestamp: newSessionHeartbeat,
                after: cachedHeartbeat,
                now: now
            )
        )
        XCTAssertFalse(
            policy.shouldAcceptHeartbeat(
                timestamp: cachedHeartbeat,
                after: newSessionHeartbeat,
                now: now
            )
        )
        XCTAssertFalse(
            policy.shouldAcceptHeartbeat(
                timestamp: now.addingTimeInterval(-300),
                after: nil,
                now: now
            )
        )
    }

    func testDefaultHeartRateFreshnessKeepsDelayedValueVisibleForThirtySeconds() {
        let policy = HeartRateFreshnessPolicy()
        let sample = Date(timeIntervalSince1970: 100)

        XCTAssertEqual(
            policy.freshness(sampleTimestamp: sample, sessionStartedAt: sample, now: sample.addingTimeInterval(14)),
            .recent
        )
        XCTAssertEqual(
            policy.freshness(sampleTimestamp: sample, sessionStartedAt: sample, now: sample.addingTimeInterval(15)),
            .delayed
        )
        XCTAssertEqual(
            policy.freshness(sampleTimestamp: sample, sessionStartedAt: sample, now: sample.addingTimeInterval(29)),
            .delayed
        )
        XCTAssertEqual(
            policy.freshness(sampleTimestamp: sample, sessionStartedAt: sample, now: sample.addingTimeInterval(30)),
            .unavailable
        )
        XCTAssertNil(policy.recordableValue(128, freshness: .delayed))
        XCTAssertEqual(policy.displayableValue(128, freshness: .delayed), 128)
    }

    func testHeartRateFreshnessUsesSensorSampleTime() {
        let policy = HeartRateFreshnessPolicy(delayedAfter: 5, unavailableAfter: 10)
        let startedAt = Date(timeIntervalSince1970: 100)

        XCTAssertEqual(policy.freshness(sampleTimestamp: nil, sessionStartedAt: startedAt, now: startedAt), .acquiring)
        XCTAssertEqual(
            policy.freshness(sampleTimestamp: nil, sessionStartedAt: startedAt, now: startedAt.addingTimeInterval(10)),
            .unavailable
        )
        XCTAssertEqual(
            policy.freshness(sampleTimestamp: startedAt, sessionStartedAt: startedAt, now: startedAt.addingTimeInterval(4)),
            .recent
        )
        XCTAssertEqual(
            policy.freshness(sampleTimestamp: startedAt, sessionStartedAt: startedAt, now: startedAt.addingTimeInterval(5)),
            .delayed
        )
        XCTAssertEqual(
            policy.freshness(sampleTimestamp: startedAt, sessionStartedAt: startedAt, now: startedAt.addingTimeInterval(10)),
            .unavailable
        )

        XCTAssertEqual(policy.recordableValue(128, freshness: .recent), 128)
        XCTAssertNil(policy.recordableValue(128, freshness: .delayed))
        XCTAssertEqual(policy.displayableValue(128, freshness: .delayed), 128)
        XCTAssertNil(policy.displayableValue(128, freshness: .unavailable))
    }

    func testWatchHapticScheduleRoundTripsAndSortsEvents() throws {
        let start = Date(timeIntervalSince1970: 100)
        let schedule = WatchHapticSchedule(
            sessionID: "phone-session",
            generation: "phase-1",
            events: [
                .init(date: start.addingTimeInterval(3), cue: .completion),
                .init(date: start, cue: .phase),
            ]
        )
        XCTAssertEqual(schedule.events.map(\.cue), [.phase, .completion])
        let data = try XCTUnwrap(WatchHapticScheduleCodec.encode(schedule))
        XCTAssertEqual(WatchHapticScheduleCodec.decode(data), schedule)
    }
}
