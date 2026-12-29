import XCTest
@testable import WorkoutFlow
@testable import WorkoutCore

/// `SessionEngine.liveActivitySnapshot` is the ONE data shape the app's
/// `LiveActivityCoordinator` and the `WorkoutWidgets` extension read — these prove it tracks the actual
/// session state (nil outside a session, the right `Kind`/fields for
/// rest/timed/working) using the exact same properties the in-app rail
/// rows read, rather than a parallel computation that could drift.
final class LiveActivitySnapshotTests: XCTestCase {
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
    func testNoSnapshotOutsideAnActiveSession() {
        let monday = date(year: 2026, month: 1, day: 5)
        let driver = ScenarioDriver(anchorDate: monday, calendar: utcCalendar)
        XCTAssertNil(driver.engine.liveActivitySnapshot, "no session started yet — nothing to show")
    }

    @MainActor
    func testWorkingSnapshotDuringAStrengthExerciseStep() {
        let monday = date(year: 2026, month: 1, day: 5) // squat day
        let driver = ScenarioDriver(anchorDate: monday, calendar: utcCalendar)
        XCTAssertTrue(driver.startTodaysWorkout())

        let snapshot = try? XCTUnwrap(driver.engine.liveActivitySnapshot)
        XCTAssertEqual(snapshot?.kind, .working, "a strength day's superset step has no rest/timed countdown to show")
        XCTAssertNil(snapshot?.secondsRemaining, "a working step shows no countdown")
    }

    /// The engine reads its HR provider live on every snapshot build —
    /// no tick loop needed for the preview fields.
    @MainActor
    func testTimedSnapshotCarriesTitleZoneAndCountdown() throws {
        let engine = SessionEngine()
        engine.heartRateProvider = SyntheticHeartRateProvider(currentHeartRate: 200)
        let ride = ProgramBlueprints.sunday.plan(at: ProgramClock(anchorDate: .now).position(on: .now))
        XCTAssertTrue(engine.start(plan: ride))
        XCTAssertEqual(engine.phase, .timed, "sanity check — the base ride opens on a timed exercise")

        let snapshot = try XCTUnwrap(engine.liveActivitySnapshot)
        XCTAssertEqual(snapshot.kind, .timed)
        XCTAssertNotNil(snapshot.secondsRemaining)
        XCTAssertNotNil(snapshot.totalSeconds)
        XCTAssertNil(snapshot.countdownEndsAt, "an idle timed exercise must not appear to count down")
        XCTAssertEqual(snapshot.liveHeartRate, 200)

        engine.startTimedExercise()
        let running = try XCTUnwrap(engine.liveActivitySnapshot)
        XCTAssertNotNil(running.countdownRange)
        XCTAssertEqual(
            running.countdownEndsAt?.timeIntervalSince(running.countdownStartedAt ?? .distantPast),
            TimeInterval(engine.timedTotalSeconds)
        )
    }

    @MainActor
    func testRestSnapshotNamesTheNextStation() throws {
        let monday = date(year: 2026, month: 1, day: 5)
        let tuesday = date(year: 2026, month: 1, day: 6)
        let driver = ScenarioDriver(anchorDate: monday, today: tuesday, calendar: utcCalendar)
        XCTAssertTrue(driver.startTodaysWorkout())

        // Walk past the bike and round 1's two primary drills to land on the between-round
        // rest — `advanceExercise()` is a plain skip, fine for this test
        // since it only asserts the snapshot's shape, not logged history.
        for _ in 0..<3 { driver.advanceExercise() }
        XCTAssertEqual(driver.engine.phase, .rest, "sanity check — round 1 must be followed by a rest before round 2")

        let snapshot = try XCTUnwrap(driver.engine.liveActivitySnapshot)
        XCTAssertEqual(snapshot.kind, .rest)
        XCTAssertNotNil(snapshot.secondsRemaining)
        XCTAssertNotNil(snapshot.nextStationName, "round 2's first exercise must be named as what's next")
        XCTAssertNotNil(snapshot.countdownRange, "rest must give WidgetKit an absolute timer interval")
        XCTAssertEqual(
            snapshot.countdownEndsAt?.timeIntervalSince(snapshot.countdownStartedAt ?? .distantPast),
            TimeInterval(driver.engine.restTotalSeconds)
        )
    }

    @MainActor
    func testSuspendedRestReconcilesOnlyWhenAppReturns() throws {
        let monday = date(year: 2026, month: 1, day: 5)
        let tuesday = date(year: 2026, month: 1, day: 6)
        let driver = ScenarioDriver(anchorDate: monday, today: tuesday, calendar: utcCalendar)
        XCTAssertTrue(driver.startTodaysWorkout())
        for _ in 0..<3 { driver.advanceExercise() }
        XCTAssertEqual(driver.engine.phase, .rest)
        let deadline = try XCTUnwrap(driver.engine.liveActivitySnapshot?.countdownEndsAt)

        driver.setClock(to: deadline.addingTimeInterval(2))
        XCTAssertEqual(driver.engine.phase, .rest)

        driver.engine.applicationDidBecomeActive()
        XCTAssertNotEqual(driver.engine.phase, .rest)
    }

    @MainActor
    func testRunningTempoSnapshotUsesTheAudioPhaseDeadline() throws {
        let tuesday = date(year: 2026, month: 1, day: 6)
        let driver = ScenarioDriver(anchorDate: tuesday, calendar: utcCalendar)
        XCTAssertTrue(driver.startTodaysWorkout())
        if driver.engine.phase == .timed { driver.advanceExercise() }
        let item = try XCTUnwrap(driver.engine.currentItem)
        driver.engine.toggleTempo(for: item)

        let audio = try XCTUnwrap(driver.engine.tempoAudioSchedule)
        let snapshot = try XCTUnwrap(driver.engine.liveActivitySnapshot)
        XCTAssertEqual(snapshot.kind, .tempo)
        XCTAssertEqual(snapshot.countdownStartedAt, audio.phaseStartedAt)
        XCTAssertEqual(snapshot.countdownEndsAt, audio.deadline)
        XCTAssertNotNil(snapshot.subtitle)
    }

    @MainActor
    func testSnapshotGoesNilAfterSessionEnds() {
        let monday = date(year: 2026, month: 1, day: 5)
        let driver = ScenarioDriver(anchorDate: monday, calendar: utcCalendar)
        XCTAssertTrue(driver.startTodaysWorkout())
        XCTAssertNotNil(driver.engine.liveActivitySnapshot)

        XCTAssertTrue(driver.discardSession())
        XCTAssertNil(driver.engine.liveActivitySnapshot, "the activity must have nothing to show once the session is gone")
    }
}
