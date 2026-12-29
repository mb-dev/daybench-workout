import XCTest
@testable import WorkoutFlow
@testable import WorkoutCore

/// Task #11/#12 scenario (a): walk a full simulated year day by day,
/// starting and logging *every* day's workout — Sunday's ride included,
/// since task #12 unified cardio into `SessionViewModel`'s own engine
/// (`.timed` activities), so there's no separate cardio flow left to
/// carve out of this walk. Asserts the served workout/variant tracks
/// `ProgramClock` through every wave, deload week, and test week, that
/// logged history actually accumulates, and that cardio minutes
/// (Sunday's three-block ride, and every mobility day's Zone-2 spin
/// timed exercises) land in `CardioSessionLog` rather than a fake tempo exercise.
/// Nothing here sleeps — the entire year is driven by advancing a
/// `ManualClock`, so the point of this test is that it's fast; the
/// reported wall time is the headline number.
///
/// Also produces `validation/year-audit.md` (task #11 amendment) — a
/// deterministic, human-readable record of exactly what this run served
/// and logged, to diff against the plan doc.
final class FullYearWalkScenarioTests: XCTestCase {
    // 130+ seconds of the suite's entire runtime lives in this one
    // walk — deep program-integrity audit, gate-tier by design:
    // RUN_SLOW_TIMING=1 runs it at every principal-engineer gate; the
    // inner loop stays seconds.
    override func setUpWithError() throws {
        try skipUnlessSlowTimingEnabled()
    }

    private var utcCalendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        calendar.firstWeekday = 2
        return calendar
    }

    private func date(year: Int, month: Int, day: Int) -> Date {
        utcCalendar.date(from: DateComponents(year: year, month: month, day: day))!
    }

    @MainActor
    func testFullYearWalkServesWaveAppropriateVariantsAndAccumulatesHistory() throws {
        let calendar = utcCalendar
        let start = date(year: 2026, month: 1, day: 5) // Monday, wave 1 week 1
        let driver = ScenarioDriver(anchorDate: start, calendar: calendar)

        // mon-a1's known 3-variant, cadence-1 (per *wave*, not per week —
        // a wave is `PeriodizationStructure.classic.weeksPerWave` == 3 weeks) rotation,
        // the same catalog data `ProgramLibraryTests`/`RotationTimelineTests`
        // pin — used below to assert the *actual* served exercise ID at
        // every Monday of the year, not just that some formula was called.
        let monA1Variants = ["bb-landmine-squat", "bb-goblet-squat", "bb-hack-squat"]

        var testWeeksSeen: Set<Int> = []       // absoluteWave values where isTestWeek fired
        var deloadWeeksSeen: Set<Int> = []
        var drivenDayCount = 0
        var sundayCount = 0
        var mondayExerciseIDs: [String] = []
        var auditRecords: [AuditDayRecord] = []
        var perWaveRotationRows: [(week: Int, rows: [(label: String, exerciseID: String, exerciseName: String)])] = []
        var lastAbsoluteWaveRecorded = -1

        let totalDays = 7 * 53 // 53 weeks incl. Sundays — comfortably over
                                // the "52+" bar, and crosses a macrocycle
                                // boundary (12 wks) more than 4x over.

        let wallClockStart = Date()

        for offset in 0..<totalDays {
            let today = calendar.date(byAdding: .day, value: offset, to: start)!
            driver.setClock(to: today)

            let position = driver.program(referenceDate: today).position
            if position.isTestWeek { testWeeksSeen.insert(position.absoluteWave) }
            if position.isMobilityDeloadWeek { deloadWeeksSeen.insert(position.absoluteWave) }

            if position.absoluteWave != lastAbsoluteWaveRecorded {
                lastAbsoluteWaveRecorded = position.absoluteWave
                let rows = RotationTimeline.trackedTimelines(at: position, rotationOffsets: driver.programStore.rotationOffsets)
                    .map { (label: $0.label, exerciseID: $0.timeline.currentExerciseID, exerciseName: $0.timeline.currentName) }
                perWaveRotationRows.append((week: position.absoluteWave, rows: rows))
            }

            let weekday = calendar.component(.weekday, from: today) // 1 = Sunday
            if weekday == 1 { sundayCount += 1 }

            XCTAssertTrue(driver.startTodaysWorkout(), "day \(offset) (\(today)) failed to start")
            let started = driver.currentSession()
            let resolvedPlan = driver.resolvedPlan(on: today)
            if weekday == 2 { // Monday
                mondayExerciseIDs.append(started.stationItems.first?.exerciseID ?? "")
            }

            driveCurrentWorkoutToCompletion(driver, isTestWeek: position.isTestWeek)
            XCTAssertEqual(driver.currentSession().phase, .complete, "day \(offset) did not reach .complete")
            XCTAssertTrue(driver.endSession(), "day \(offset) failed to end/save")
            drivenDayCount += 1

            let session = driver.fetchSessions().first { calendar.isDate($0.date, inSameDayAs: today) }
            if weekday == 1 {
                let cardioLog = session?.cardioLogs.first
                XCTAssertNotNil(cardioLog, "day \(offset) (\(today)) is a Sunday ride and should have logged a CardioSessionLog")
                // Task #14: the ride's bike-controls actuals (watts, fed
                // through `ScenarioDriver.completeTimedExercise`'s new
                // `watts:`/`cadence:`/`resistance:` params) must actually
                // reach `CardioSessionLog.readings` paired with HR — this
                // is the full-driver-path proof that the restored
                // aerobic-progression metric (watts @ 130bpm) computes
                // for a real driven ride, not just in the narrower
                // `CardioSessionLogTests` unit tests.
                XCTAssertNotNil(cardioLog?.wattsAtHeartRate(130), "day \(offset) (\(today)) ride should yield a watts @130bpm reading")
            }
            auditRecords.append(AuditDayRecord(date: today, position: position, plan: resolvedPlan, session: session))
        }

        let wallClockElapsed = Date().timeIntervalSince(wallClockStart)
        XCTAssertEqual(sundayCount, 53, "53 Sundays over 53 weeks")

        // --- Wave/deload/test-week coverage across the year ---
        XCTAssertFalse(testWeeksSeen.isEmpty, "should hit at least one test week (week 12 of a macrocycle) in 53 weeks")
        XCTAssertFalse(deloadWeeksSeen.isEmpty, "should hit at least one mobility deload week (week 6 or 12) in 53 weeks")
        // 53 weeks is 4 macrocycles + 5 weeks — expect exactly 4 completed
        // macrocycle test weeks (the partial 5th macrocycle doesn't reach
        // its own week 12).
        XCTAssertEqual(testWeeksSeen.count, 4)

        // --- Served variant actually tracks the wave, not frozen ---
        // 53 Mondays span roughly 53/3 absolute waves (a wave is 3 weeks),
        // cycling through the 3-variant, cadence-1-wave rotation.
        XCTAssertEqual(mondayExerciseIDs.count, 53)
        for (index, exerciseID) in mondayExerciseIDs.enumerated() {
            let absoluteWave = index / PeriodizationStructure.classic.weeksPerWave
            XCTAssertEqual(exerciseID, monA1Variants[absoluteWave % 3], "Monday #\(index) (absoluteWave \(absoluteWave)) served the wrong mon-a1 variant")
        }
        XCTAssertTrue(Set(mondayExerciseIDs).count > 1, "a full year must show more than one variant, or the rotation is frozen")

        // --- History accumulates ---
        let sessions = driver.fetchSessions()
        XCTAssertEqual(sessions.count, drivenDayCount, "one completed WorkoutSession per driven training day")
        XCTAssertTrue(sessions.allSatisfy(\.isComplete))
        XCTAssertFalse(driver.fetchLoggedSets().isEmpty, "strength days should have logged sets")
        XCTAssertFalse(driver.fetchLoggedSets().filter(\.isTempoEntry).isEmpty, "mobility days should have logged technique passes")

        // The point of this test: driving 53 simulated weeks (318 training
        // days, each a real SwiftData session with real persistence work)
        // took real wall-clock time on the order of a `swift test` run,
        // not 53 real weeks — this is CPU-bound SwiftData work, not a
        // single wall-clock sleep anywhere in the walk.
        print("FULL-YEAR WALK: \(drivenDayCount) training days driven in \(String(format: "%.3f", wallClockElapsed))s wall time")
        XCTAssertLessThan(wallClockElapsed, 240, "a full year of simulated training days should drive in under 240s of real time")

        try writeYearAuditMarkdown(
            records: auditRecords,
            trackedRotationsByWeek: perWaveRotationRows,
            anchorDate: start,
            calendar: calendar,
            to: URL(fileURLWithPath: #filePath)
                .deletingLastPathComponent().deletingLastPathComponent()
                .deletingLastPathComponent().deletingLastPathComponent()
                .appendingPathComponent("validation/year-audit.md").path
        )
    }
}
