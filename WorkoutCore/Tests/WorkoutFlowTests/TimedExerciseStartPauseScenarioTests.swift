import XCTest
import SwiftData
@testable import WorkoutFlow
@testable import WorkoutCore

/// Session-wide P0: "nothing the athlete performs auto-starts; only rest
/// timers may auto-run." A timed exercise (Zone-2 spin, the Sunday ride)
/// used to start its countdown the instant it became current — these
/// prove it now renders idle until `startTimedExercise()`/`toggleTimedExerciseTimer()`
/// is called, and that pausing genuinely freezes served time rather than
/// just the on-screen number.
final class TimedExerciseStartPauseScenarioTests: XCTestCase {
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
    private func setClockAndTick(_ driver: ScenarioDriver, to date: Date) {
        driver.setClock(to: date)
        driver.engine.tick()
    }

    @MainActor
    private func currentTimedRow(in engine: SessionEngine) -> ExerciseRowModel? {
        engine.rows.compactMap { row -> ExerciseRowModel? in
            guard case .exercise(let model) = row,
                  model.placement == .current,
                  model.timed != nil else { return nil }
            return model
        }.first
    }

    @MainActor
    func testATimedExerciseDoesNotRunUntilStarted() {
        let start = date(year: 2026, month: 1, day: 11) // Sunday
        let driver = ScenarioDriver(anchorDate: start, calendar: utcCalendar)
        XCTAssertTrue(driver.startTodaysWorkout())

        XCTAssertEqual(driver.engine.timedState, .idle, "a freshly-entered timed exercise must not auto-start")
        XCTAssertEqual(driver.engine.timedSecondsRemaining, driver.engine.timedTotalSeconds, "no countdown progress before the athlete starts it")

        // Time passing on its own (no start tapped) must not move the
        // countdown — unlike a rest timer, which does auto-run.
        driver.setClock(to: start.addingTimeInterval(45))
        XCTAssertEqual(driver.engine.timedSecondsRemaining, driver.engine.timedTotalSeconds, "idle means idle — no wall-clock drift while unstarted")
    }

    @MainActor
    func testStartingBeginsTheCountdownAndPauseFreezesServedTime() {
        let start = date(year: 2026, month: 1, day: 11)
        let driver = ScenarioDriver(anchorDate: start, calendar: utcCalendar)
        XCTAssertTrue(driver.startTodaysWorkout())
        let total = driver.engine.timedTotalSeconds

        driver.startTimedExercise()
        XCTAssertEqual(driver.engine.timedState, .running)

        setClockAndTick(driver, to: start.addingTimeInterval(20))
        XCTAssertEqual(driver.engine.timedSecondsRemaining, total - 20, "running counts down in real time")

        driver.pauseTimedExercise()
        XCTAssertEqual(driver.engine.timedState, .paused)
        let remainingAtPause = driver.engine.timedSecondsRemaining

        // Wall time passing while paused must not move the countdown at
        // all — this is the actual bug: paused time silently counting as
        // ride time.
        setClockAndTick(driver, to: start.addingTimeInterval(90))
        XCTAssertEqual(driver.engine.timedSecondsRemaining, remainingAtPause, "paused time must not count as ride time")

        // Resuming continues counting down from exactly where it paused,
        // not from where wall-clock time would put it.
        driver.startTimedExercise()
        setClockAndTick(driver, to: start.addingTimeInterval(100))
        XCTAssertEqual(driver.engine.timedSecondsRemaining, remainingAtPause - 10, "resuming picks back up from the paused remainder, plus only the time actually run since")
    }

    @MainActor
    func testTimedRowCountdownRefreshesOnlyAfterTheEngineTick() throws {
        let start = date(year: 2026, month: 1, day: 11)
        let driver = ScenarioDriver(anchorDate: start, calendar: utcCalendar)
        XCTAssertTrue(driver.startTodaysWorkout())
        let total = driver.engine.timedTotalSeconds

        driver.startTimedExercise()
        XCTAssertEqual(try XCTUnwrap(currentTimedRow(in: driver.engine)?.timed).secondsRemaining, total)

        driver.setClock(to: start.addingTimeInterval(5))
        XCTAssertEqual(
            try XCTUnwrap(currentTimedRow(in: driver.engine)?.timed).secondsRemaining,
            total,
            "row countdowns must be driven by the engine's observed tick, not raw clock reads"
        )

        driver.engine.tick()
        XCTAssertEqual(try XCTUnwrap(currentTimedRow(in: driver.engine)?.timed).secondsRemaining, total - 5)
    }

    @MainActor
    func testSuspendedTimedCountdownReconcilesWhenAppReturns() throws {
        let start = date(year: 2026, month: 1, day: 11)
        let driver = ScenarioDriver(anchorDate: start, calendar: utcCalendar)
        XCTAssertTrue(driver.startTodaysWorkout())
        let originalExerciseID = driver.engine.currentTimedExercise?.id
        driver.startTimedExercise()
        let deadline = try XCTUnwrap(driver.engine.liveActivitySnapshot?.countdownEndsAt)

        // While suspended the system-owned timer reaches zero, but workout
        // state intentionally remains untouched until foregrounding.
        driver.setClock(to: deadline.addingTimeInterval(2))
        XCTAssertEqual(driver.engine.currentTimedExercise?.id, originalExerciseID)

        driver.engine.applicationDidBecomeActive()
        XCTAssertNotEqual(driver.engine.currentTimedExercise?.id, originalExerciseID)
    }

    @MainActor
    func testPausedTimeIsExcludedFromWhatGetsLoggedAsServed() throws {
        let start = date(year: 2026, month: 1, day: 11)
        let driver = ScenarioDriver(anchorDate: start, calendar: utcCalendar)
        XCTAssertTrue(driver.startTodaysWorkout())

        driver.startTimedExercise()
        driver.setClock(to: start.addingTimeInterval(30))
        driver.pauseTimedExercise() // 30s actually served

        // Sit paused for a long stretch — this must not inflate served time.
        driver.setClock(to: start.addingTimeInterval(600))

        driver.engine.recordTimedHeartRateSample(bpm: 128) // gives persistCardioLogIfNeeded a sample to average
        XCTAssertTrue(driver.endSession())

        let logs = try driver.modelContext.fetch(FetchDescriptor<CardioSessionLog>())
        let log = try XCTUnwrap(logs.first)
        XCTAssertEqual(log.totalDurationSeconds, 30, "only the genuinely-run 30s counts, not the 570s spent paused")
    }

    @MainActor
    func testPausedTimedBlockCanFinishWithPartialServedTime() throws {
        let start = date(year: 2026, month: 1, day: 11)
        let driver = ScenarioDriver(anchorDate: start, calendar: utcCalendar)
        XCTAssertTrue(driver.startTodaysWorkout())

        driver.startTimedExercise()
        driver.setClock(to: start.addingTimeInterval(120))
        driver.pauseTimedExercise()

        let pausedRow = try XCTUnwrap(currentTimedRow(in: driver.engine))
        XCTAssertEqual(pausedRow.timed?.partialFinish?.title, "Finish · 2:00")
        XCTAssertEqual(pausedRow.timed?.partialFinish?.accessibilityIdentifier, "finish-timed-partial")

        driver.finishPartialTimedExercise()
        XCTAssertEqual(driver.engine.timedState, .idle)

        XCTAssertTrue(driver.endSession())
        let log = try XCTUnwrap(try driver.modelContext.fetch(FetchDescriptor<CardioSessionLog>()).first)
        XCTAssertEqual(log.totalDurationSeconds, 120)
    }

    @MainActor
    func testToggleTimedTimerDrivesStartThenPauseThenResume() {
        let start = date(year: 2026, month: 1, day: 11)
        let driver = ScenarioDriver(anchorDate: start, calendar: utcCalendar)
        XCTAssertTrue(driver.startTodaysWorkout())

        driver.engine.toggleTimedExercise()
        XCTAssertEqual(driver.engine.timedState, .running, "one tap on the idle control starts the block")

        driver.engine.toggleTimedExercise()
        XCTAssertEqual(driver.engine.timedState, .paused, "a second tap while running pauses it")

        driver.engine.toggleTimedExercise()
        XCTAssertEqual(driver.engine.timedState, .running, "a third tap while paused resumes it")
    }
}
