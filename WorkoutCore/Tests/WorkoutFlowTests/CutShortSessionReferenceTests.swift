import XCTest
@testable import WorkoutCore
@testable import WorkoutFlow

/// A session abandoned after one warm-up set must not become the
/// reference the next target is built from.
final class CutShortSessionReferenceTests: XCTestCase {
    private var utc: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        calendar.firstWeekday = 2
        return calendar
    }

    @MainActor
    func testOneWarmUpSetDoesNotReplaceTheLastFullSession() throws {
        let monday = utc.date(from: DateComponents(year: 2026, month: 1, day: 5))!
        let driver = ScenarioDriver(anchorDate: monday, calendar: utc)

        // Week 1: the whole session.
        XCTAssertTrue(driver.startTodaysWorkout())
        let firstExerciseID = try XCTUnwrap(driver.stationItems().first?.exerciseID)
        driver.logSet(slot: 0, load: 135, reps: 5)
        driveCurrentWorkoutToCompletion(driver)
        XCTAssertTrue(driver.endSession())

        // Week 2: one light set, then the session is ended.
        driver.setClock(to: utc.date(byAdding: .day, value: 7, to: monday)!)
        XCTAssertTrue(driver.startTodaysWorkout())
        let weekTwoItem = try XCTUnwrap(driver.stationItems().first)
        XCTAssertEqual(weekTwoItem.exerciseID, firstExerciseID)
        let weekTwoTarget = driver.engine.target(for: weekTwoItem)
        let fullReference = driver.engine.history.lastSessionExposures(exerciseID: firstExerciseID)
        XCTAssertGreaterThan(fullReference.count, 1)
        driver.logSet(slot: 0, load: 45, reps: 3)
        XCTAssertTrue(driver.endSession())

        // Week 3: the target still comes from week 1.
        driver.setClock(to: utc.date(byAdding: .day, value: 14, to: monday)!)
        XCTAssertTrue(driver.startTodaysWorkout())
        let weekThreeItem = try XCTUnwrap(driver.stationItems().first)
        XCTAssertEqual(weekThreeItem.exerciseID, firstExerciseID)
        let reference = driver.engine.history.lastSessionExposures(exerciseID: firstExerciseID)
        XCTAssertEqual(reference.map(\.id).sorted(), fullReference.map(\.id).sorted())
        XCTAssertEqual(driver.engine.target(for: weekThreeItem), weekTwoTarget)
    }

    /// With nothing better to go on, a short session is still used.
    @MainActor
    func testAShortSessionIsUsedWhenItIsTheOnlyHistory() throws {
        let monday = utc.date(from: DateComponents(year: 2026, month: 1, day: 5))!
        let driver = ScenarioDriver(anchorDate: monday, calendar: utc)
        XCTAssertTrue(driver.startTodaysWorkout())
        let exerciseID = try XCTUnwrap(driver.stationItems().first?.exerciseID)
        driver.logSet(slot: 0, load: 95, reps: 5)
        XCTAssertTrue(driver.endSession())

        driver.setClock(to: utc.date(byAdding: .day, value: 7, to: monday)!)
        XCTAssertTrue(driver.startTodaysWorkout())
        XCTAssertEqual(driver.engine.history.lastSessionExposures(exerciseID: exerciseID).count, 1)
    }

    /// The cache must never serve an answer from before the store changed.
    @MainActor
    func testHistoryAnswersFollowTheStore() throws {
        let monday = utc.date(from: DateComponents(year: 2026, month: 1, day: 5))!
        let driver = ScenarioDriver(anchorDate: monday, calendar: utc)
        XCTAssertTrue(driver.startTodaysWorkout())
        let exerciseID = try XCTUnwrap(driver.stationItems().first?.exerciseID)
        XCTAssertTrue(driver.engine.history.lastSessionExposures(exerciseID: exerciseID).isEmpty)
        driver.logSet(slot: 0, load: 95, reps: 5)
        driveCurrentWorkoutToCompletion(driver)
        XCTAssertTrue(driver.endSession())
        XCTAssertFalse(driver.engine.history.lastSessionExposures(exerciseID: exerciseID).isEmpty)

        let logged = try XCTUnwrap(driver.fetchLoggedSets().first { $0.exerciseID == exerciseID })
        driver.modelContext.delete(logged.round!.session!)
        try driver.modelContext.save()
        XCTAssertTrue(driver.engine.history.lastSessionExposures(exerciseID: exerciseID).isEmpty)
    }
}
