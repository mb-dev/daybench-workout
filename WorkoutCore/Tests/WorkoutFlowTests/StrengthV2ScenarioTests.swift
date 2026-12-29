import XCTest
@testable import WorkoutCore
@testable import WorkoutFlow

@MainActor
final class StrengthV2ScenarioTests: XCTestCase {
    func testSkippedPikeStepsKeepRestRowsDistinctAndCountdownVisible() throws {
        let calendar = Calendar.mondayFirst
        let monday = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 9, day: 28)))
        let thursday = try XCTUnwrap(calendar.date(byAdding: .day, value: 3, to: monday))
        let driver = ScenarioDriver(anchorDate: monday, today: thursday, calendar: calendar, programID: "practice-blocks")
        XCTAssertTrue(driver.startTodaysWorkout())
        let rows = driver.engine.rows
        XCTAssertEqual(Set(rows.map(\.id)).count, rows.count, "Every row needs a distinct SwiftUI identity, including repeated rests")
        var restCount = 0
        for _ in 0..<50 {
            if driver.engine.phase == .complete { break }
            if driver.engine.currentItem?.role == .rest {
                let currentRests = driver.engine.rows.compactMap { row -> RestRowModel? in
                    guard case .rest(let rest) = row, rest.placement == .current else { return nil }
                    return rest
                }
                XCTAssertEqual(currentRests.count, 1)
                let rest = try XCTUnwrap(currentRests.first)
                let seconds = try XCTUnwrap(rest.secondsRemaining)
                XCTAssertGreaterThan(seconds, 0)
                driver.clock.advance(by: 1)
                driver.engine.tick()
                let updated = try XCTUnwrap(driver.engine.rows.first { $0.id == rest.id })
                if case .rest(let current) = updated {
                    XCTAssertEqual(current.placement, .current)
                    XCTAssertEqual(current.secondsRemaining, seconds - 1)
                } else { XCTFail("Rest row changed identity") }
                restCount += 1
            }
            driver.advanceExercise()
        }
        XCTAssertGreaterThan(restCount, 3)
        XCTAssertEqual(driver.engine.phase, .complete)
        XCTAssertTrue(driver.fetchLoggedSets().isEmpty, "Skipping must not invent completed exercise sets")
    }

    func testPikeSessionLogsTheTouchPointBeforeAndAfterOutsideATestWeek() throws {
        let calendar = Calendar.mondayFirst
        let monday = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 11, day: 9)))
        let tuesday = try XCTUnwrap(calendar.date(byAdding: .day, value: 1, to: monday))
        let driver = ScenarioDriver(anchorDate: monday, today: tuesday, calendar: calendar, programID: "practice-blocks")
        XCTAssertTrue(driver.startTodaysWorkout())
        let plan = try XCTUnwrap(driver.engine.plan)
        XCTAssertEqual(plan.dayName, "Mobility · Fold")
        XCTAssertFalse(plan.isTestWeek)
        let checks = plan.items.filter { $0.exerciseID == "practice-fold-check" }
        XCTAssertEqual(checks.count, 2)
        for (check, value) in zip(checks, ["3", "4"]) {
            for _ in 0..<40 where driver.engine.currentItem?.id != check.id { driver.advanceExercise() }
            XCTAssertEqual(driver.engine.currentItem?.id, check.id)
            driver.engine.setMeasurement(value, side: nil, for: check.id)
            driver.engine.completeTempoItem(check)
        }
        XCTAssertTrue(driver.endSession())
        let logged = driver.fetchLoggedSets()
            .filter { $0.exerciseID == "practice-fold-check" }
            .sorted { ($0.measurementValue ?? 0) < ($1.measurementValue ?? 0) }
        XCTAssertEqual(logged.map(\.measurementValue), [3, 4])
        XCTAssertEqual(Set(logged.map(\.plannedItemID)).count, 2)
    }

    func testEachStrengthDayFinishesAfterOnlyItsPrescribedWork() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        calendar.firstWeekday = 2
        let monday = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 9, day: 28)))
        // Sets prescribed and rows logged for each day.
        for (offset, count, logged) in [(0, 18, 18), (2, 17, 17), (4, 12, 12)] {
            let day = try XCTUnwrap(calendar.date(byAdding: .day, value: offset, to: monday))
            let driver = ScenarioDriver(anchorDate: monday, today: day, calendar: calendar, programID: "practice-blocks")
            XCTAssertTrue(driver.startTodaysWorkout())
            driveCurrentWorkoutToCompletion(driver)
            XCTAssertEqual(driver.currentSession().phase, .complete)
            XCTAssertEqual(driver.fetchLoggedSets().count, logged)
            let session = try XCTUnwrap(driver.fetchSessions().first)
            XCTAssertEqual(session.planID, [0: "monday", 2: "wednesday", 4: "friday"][offset])
            XCTAssertTrue(session.plan?.items.filter { $0.role == .work }.allSatisfy {
                $0.slotID?.hasPrefix("pb-") == true
            } == true)
            XCTAssertEqual(session.plan?.items.filter { $0.role == .work }.count, count)
            XCTAssertTrue(session.isComplete)
        }
    }
}
