import XCTest
@testable import WorkoutFlow
@testable import WorkoutCore

/// A rest cut short is not a skipped exercise, in a workout logged today or
/// years ago: the stored flag stays as it was written, the kind decides.
@MainActor
final class SkippedRestTests: XCTestCase {
    private var calendar: Calendar { HeldTimeFixtures.calendar }
    private var monday: Date { calendar.date(from: DateComponents(year: 2026, month: 1, day: 5, hour: 12))! }

    private func state(of session: WorkoutSession) -> ShowingUpDayState? {
        showingUpDays(
            for: monday, sessions: [session], anchorDate: monday, now: monday.addingTimeInterval(3 * 86_400),
            isRestDay: { _ in false }
        ).first?.state
    }

    func testAWholeWorkoutWithEveryRestSkippedSkippedNothing() throws {
        let driver = ScenarioDriver(anchorDate: monday, calendar: calendar, programID: "bodybuilding-starter")
        XCTAssertTrue(driver.startTodaysWorkout())
        try driveSetsBySets(driver)
        XCTAssertTrue(driver.endSession())
        let session = try XCTUnwrap(driver.fetchSessions().first)
        XCTAssertGreaterThan(session.activityTimings.filter { $0.skipped && $0.kind == .rest }.count, 5, "the raw record keeps its flag")
        XCTAssertEqual(session.skippedExerciseNames, [])
        XCTAssertEqual(state(of: session), .done)
    }

    func testEndingBeforeTheLastSetOfAnExerciseSkippedNoExercise() throws {
        let session = WorkoutSession(date: monday, planID: "bb-push", workoutName: "Push", workoutCategory: .strength, planVersion: 1)
        session.isComplete = true
        for (index, skipped) in [false, false, true].enumerated() {
            let timing = WorkoutActivityTiming(activityIndex: index, kind: .exercise, label: "Press", startedAt: monday)
            timing.finish(at: monday, skipped: skipped)
            session.activityTimings.append(timing)
        }
        XCTAssertEqual(session.skippedExerciseNames, [])
        XCTAssertEqual(state(of: session), .done)
    }

    func testASkippedExerciseIsNamedOnceHoweverManySetsItHad() throws {
        let session = WorkoutSession(date: monday, planID: "bb-push", workoutName: "Push", workoutCategory: .strength, planVersion: 1)
        session.isComplete = true
        for (index, entry) in [("Press", false, WorkoutActivityTimingKind.exercise), ("Rest", true, .rest),
                               ("Curl", true, .exercise), ("Rest", true, .rest), ("Curl", true, .exercise)].enumerated() {
            let timing = WorkoutActivityTiming(activityIndex: index, kind: entry.2, label: entry.0, startedAt: monday)
            timing.finish(at: monday, skipped: entry.1)
            session.activityTimings.append(timing)
        }
        XCTAssertEqual(session.skippedExerciseNames, ["Curl"])
        XCTAssertEqual(state(of: session), .skipped)
    }
}
