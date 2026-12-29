import XCTest
@testable import WorkoutFlow
@testable import WorkoutCore

/// Bike controls actuals (resistance/cadence/watts) reach
/// `CardioSessionLog.readings` in the shape
/// `wattsAtHeartRate(_:tolerance:fallbackTolerance:)` expects, and that
/// they carry across `.timed` exercises within one session.
final class TimedCardioActualsScenarioTests: XCTestCase {
    private var utcCalendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        calendar.firstWeekday = 2
        return calendar
    }

    private func date(year: Int, month: Int, day: Int) -> Date {
        utcCalendar.date(from: DateComponents(year: year, month: month, day: day))!
    }

    /// A Sunday ride driven with real watts/cadence/resistance per timed exercise
    /// should yield a real `wattsAtHeartRate(130)` — the exact metric
    /// `ProgressCardioViews.CardioAerobicBaseChart` reads. This is the
    /// behavioral proof the brief asked for: driven through
    /// `SessionEngine`/`ScenarioDriver`, not constructed directly on
    /// `CardioSessionLog` the way `CardioSessionLogTests` does.
    @MainActor
    func testDrivenRideYieldsExpectedWattsAtHeartRate() throws {
        let calendar = utcCalendar
        let sunday = date(year: 2026, month: 1, day: 11) // a Sunday
        let driver = ScenarioDriver(anchorDate: sunday, calendar: calendar)
        driver.setClock(to: sunday)

        XCTAssertTrue(driver.startTodaysWorkout())
        XCTAssertEqual(driver.currentSession().phase, .timed)

        // Three timed exercises (easy start, main set, cool-down) — feed the same
        // 128bpm HR (within the default 5bpm tolerance of the 130bpm
        // target) but three different watts, so a plain "just average
        // everything" implementation and a "filter to the in-band
        // samples" implementation would disagree if wired wrong.
        driver.completeTimedExercise(heartRateBPM: 128, watts: 90, cadence: 82, resistance: 30)
        driver.completeTimedExercise(heartRateBPM: 129, watts: 145, cadence: 88, resistance: 40)
        driver.completeTimedExercise(heartRateBPM: 131, watts: 95, cadence: 80, resistance: 32)

        XCTAssertEqual(driver.currentSession().phase, .complete)
        XCTAssertTrue(driver.endSession())

        let session = try XCTUnwrap(driver.fetchSessions().first { calendar.isDate($0.date, inSameDayAs: sunday) })
        let log = try XCTUnwrap(session.cardioLogs.first)

        XCTAssertEqual(log.readings.count, 3, "one CardioMetricReading per completed timed exercise")
        let wattsAtTarget = try XCTUnwrap(log.wattsAtHeartRate(130))
        // All three readings are within the default 5bpm tolerance band,
        // so this is a plain average of the three logged watts.
        XCTAssertEqual(wattsAtTarget, (90.0 + 145.0 + 95.0) / 3.0, accuracy: 0.01)
    }

    @MainActor
    func testTimedBikeControlsRenderInBikeConsoleOrder() throws {
        let sunday = date(year: 2026, month: 1, day: 11)
        let driver = ScenarioDriver(anchorDate: sunday, calendar: utcCalendar)
        driver.setClock(to: sunday)

        XCTAssertTrue(driver.startTodaysWorkout())
        let row = try XCTUnwrap(driver.engine.rows.compactMap { row -> ExerciseRowModel? in
            guard case .exercise(let model) = row,
                  model.placement == .current,
                  model.timed != nil else { return nil }
            return model
        }.first)

        XCTAssertEqual(row.metrics.map(\.metric), [.cadence, .wattage, .resistance])
    }

    /// Riding at watts 140 into the cool-down shouldn't reset to 0.
    @MainActor
    func testTimedActualsCarryAcrossExercisesWithinASession() throws {
        let calendar = utcCalendar
        let sunday = date(year: 2026, month: 1, day: 11)
        let driver = ScenarioDriver(anchorDate: sunday, calendar: calendar)
        driver.setClock(to: sunday)

        XCTAssertTrue(driver.startTodaysWorkout())
        XCTAssertEqual(driver.engine.timedActuals.wattage, 100, "default carried wattage before any adjustment")

        driver.engine.adjustTimedMetric(.wattage, by: 40) // 100 -> 140, during the easy start
        XCTAssertEqual(driver.engine.timedActuals.wattage, 140)

        // Finish the easy-start exercise *without* passing `watts:` — the
        // driver's optional param must not clobber what's already set.
        driver.completeTimedExercise(heartRateBPM: 128)
        XCTAssertEqual(driver.currentSession().phase, .timed, "should now be in the main set")
        XCTAssertEqual(driver.engine.timedActuals.wattage, 140, "wattage must carry into the next timed exercise, not reset to the 100 default")

        driver.completeTimedExercise(heartRateBPM: 128)
        XCTAssertEqual(driver.engine.timedActuals.wattage, 140, "still carried into the cool-down")
        driver.completeTimedExercise(heartRateBPM: 128)

        XCTAssertTrue(driver.endSession())
        let session = try XCTUnwrap(driver.fetchSessions().first { calendar.isDate($0.date, inSameDayAs: sunday) })
        let log = try XCTUnwrap(session.cardioLogs.first)
        // Every reading (all three timed exercises) was captured at the same
        // carried 140w, since only the first exercise's explicit adjustment
        // ever changed it.
        XCTAssertTrue(log.readings.allSatisfy { $0.wattage == 140 })
    }

    /// A fresh session must not inherit the previous session's carried
    /// actuals — `start()` resets to the documented 30/80/100 defaults.
    @MainActor
    func testNewSessionResetsTimedActualsToDefaults() throws {
        let calendar = utcCalendar
        let sunday = date(year: 2026, month: 1, day: 11)
        let driver = ScenarioDriver(anchorDate: sunday, calendar: calendar)
        driver.setClock(to: sunday)

        XCTAssertTrue(driver.startTodaysWorkout())
        driver.engine.adjustTimedMetric(.wattage, by: 60)
        driver.engine.adjustTimedMetric(.resistance, by: 20)
        driver.engine.adjustTimedMetric(.cadence, by: 10)
        XCTAssertTrue(driver.discardSession())

        driver.advance(days: 7)
        XCTAssertTrue(driver.startTodaysWorkout())
        XCTAssertEqual(driver.engine.timedActuals.wattage, 100)
        XCTAssertEqual(driver.engine.timedActuals.resistance, 30)
        XCTAssertEqual(driver.engine.timedActuals.cadence, 80)
    }

    /// Task #18 item 3 (owner): a FRESH session's first timed exercise
    /// should prefill from what the athlete actually dialed in for THAT
    /// SAME spec last time, not a hardcoded 30/80/100 guess — unlike
    /// `testNewSessionResetsTimedActualsToDefaults` above, this session
    /// is properly ended (not discarded), so its `CardioSessionLog` is
    /// real history for the next Sunday's ride to prefill from.
    @MainActor
    func testFreshSessionPrefillsFromTheMostRecentPriorRideOfTheSameSpec() throws {
        let calendar = utcCalendar
        let sunday = date(year: 2026, month: 1, day: 11)
        let driver = ScenarioDriver(anchorDate: sunday, calendar: calendar)
        driver.setClock(to: sunday)

        XCTAssertTrue(driver.startTodaysWorkout())
        // Dial the first timed exercise of the day up
        // to a real, non-default combination before finishing it.
        driver.engine.adjustTimedMetric(.wattage, by: 55) // 100 -> 155
        driver.engine.adjustTimedMetric(.resistance, by: 12) // 30 -> 42
        driver.engine.adjustTimedMetric(.cadence, by: 8) // 80 -> 88
        let firstTimedExerciseID = try XCTUnwrap(driver.engine.currentTimedExercise?.id)
        driver.completeTimedExercise(heartRateBPM: 128)
        driver.completeTimedExercise(heartRateBPM: 128)
        driver.completeTimedExercise(heartRateBPM: 128)
        XCTAssertTrue(driver.endSession())

        driver.advance(days: 7)
        XCTAssertTrue(driver.startTodaysWorkout())
        XCTAssertEqual(driver.engine.currentTimedExercise?.id, firstTimedExerciseID, "same timed exercise as last week, so prefill should apply")
        XCTAssertEqual(driver.engine.timedActuals.wattage, 155, "prefilled from last week's ride instead of the 100 default")
        XCTAssertEqual(driver.engine.timedActuals.resistance, 42)
        XCTAssertEqual(driver.engine.timedActuals.cadence, 88)
    }

    /// The −5/−1/+1/+5 adjustment never goes negative — mirrors the old
    /// controls' implicit floor (no real bike reports negative watts).
    @MainActor
    func testTimedAdjustmentsClampAtZero() throws {
        let calendar = utcCalendar
        let sunday = date(year: 2026, month: 1, day: 11)
        let driver = ScenarioDriver(anchorDate: sunday, calendar: calendar)
        driver.setClock(to: sunday)
        XCTAssertTrue(driver.startTodaysWorkout())

        driver.engine.adjustTimedMetric(.wattage, by: -1000)
        driver.engine.adjustTimedMetric(.resistance, by: -1000)
        driver.engine.adjustTimedMetric(.cadence, by: -1000)

        XCTAssertEqual(driver.engine.timedActuals.wattage, 0)
        XCTAssertEqual(driver.engine.timedActuals.resistance, 0)
        XCTAssertEqual(driver.engine.timedActuals.cadence, 0)
    }
}
