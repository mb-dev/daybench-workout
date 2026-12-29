import XCTest
import SwiftData
@testable import WorkoutFlow
@testable import WorkoutCore

/// Where a fixed-duration (`.timed`) item's seconds go: a cardio plan's
/// blocks feed the cardio ledger (`CardioSessionLog`); every other plan's
/// timed work is a held stretch and is logged as a measured `LoggedSet`,
/// never as conditioning minutes.
@MainActor
final class TimedLedgerRoutingTests: XCTestCase {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        calendar.firstWeekday = 2
        return calendar
    }

    private var start: Date {
        calendar.date(from: DateComponents(year: 2026, month: 1, day: 6, hour: 12))!
    }

    /// Catalog fixed-duration exercises (300 s and 180 s) — the plan's
    /// category, not the exercise, decides where their time goes.
    private func timedPlan(category: WorkoutCategory, role: PlanRole = .work) -> SessionPlan {
        SessionPlan(
            dayID: "test-timed-\(category.rawValue)",
            dayName: "Timed",
            category: category,
            wave: 1,
            isTestWeek: false,
            roundStyle: .circuit,
            items: [
                PlannedItem(id: "timed-a", round: 1, role: role, exerciseID: "base-ride-easy-start",
                            exerciseName: "Easy Start", prescription: .timed),
                PlannedItem(id: "timed-b", round: 1, role: role, exerciseID: "base-ride-cooldown",
                            exerciseName: "Cooldown", prescription: .timed),
            ]
        )
    }

    func testCardioPlanTimedBlocksFeedCardioLedgerAndWriteNoLoggedSets() throws {
        let driver = ScenarioDriver(anchorDate: start, calendar: calendar)
        XCTAssertTrue(driver.engine.start(plan: timedPlan(category: .cardio)))

        driver.startTimedExercise()
        driver.clock.advance(by: 60)
        driver.pauseTimedExercise()
        driver.finishPartialTimedExercise()          // 60 s of block one

        driver.startTimedExercise()
        driver.clock.advance(by: 45)
        driver.engine.tick()
        driver.engine.skipCurrentStep()              // skipped mid-run, 45 s served
        XCTAssertTrue(driver.endSession())

        let log = try XCTUnwrap(driver.modelContext.fetch(FetchDescriptor<CardioSessionLog>()).first)
        XCTAssertEqual(log.totalDurationSeconds, 105, "served time of both blocks, skipped one included")
        XCTAssertTrue(driver.fetchLoggedSets().isEmpty, "a cardio plan's timed blocks never become LoggedSets")
    }
}

// MARK: - Non-cardio timed items

extension TimedLedgerRoutingTests {
    private typealias F = HeldTimeFixtures

    private func heldPlan(
        category: WorkoutCategory = .mobility,
        role: PlanRole = .work,
        roundStyle: RoundStyle = .circuit
    ) -> SessionPlan {
        F.plan(category: category, roundStyle: roundStyle, items: [
            F.item("timed-a", exerciseID: "base-ride-easy-start", role: role, prescription: .timed),
            F.item("timed-b", exerciseID: "base-ride-cooldown", role: role, prescription: .timed),
        ])
    }

    func testNonCardioTimedItemsBecomeHeldRowsAndNeverCardioMinutes() throws {
        let driver = ScenarioDriver(anchorDate: F.start, calendar: F.calendar)
        XCTAssertTrue(driver.engine.start(plan: heldPlan()))

        driver.startTimedExercise()
        driver.clock.advance(by: 75)
        driver.pauseTimedExercise()
        driver.finishPartialTimedExercise()          // 75 of 300 s served

        driver.startTimedExercise()
        driver.completeTimedExercise()               // the full 180 s
        XCTAssertTrue(driver.endSession())

        XCTAssertTrue(try driver.modelContext.fetch(FetchDescriptor<CardioSessionLog>()).isEmpty,
                      "stretch time must not become conditioning minutes")
        let first = try XCTUnwrap(F.sets(driver, itemID: "timed-a").first)
        XCTAssertEqual(first.heldSeconds, 75)
        XCTAssertEqual(first.reps, 0, "a partial hold is not a finished pass")
        XCTAssertEqual(first.targetReps, 1)
        let second = try XCTUnwrap(F.sets(driver, itemID: "timed-b").first)
        XCTAssertEqual(second.heldSeconds, 180)
        XCTAssertEqual(second.reps, 1)
    }

    func testSkippingARunningNonCardioTimedItemKeepsTheServedSeconds() throws {
        let driver = ScenarioDriver(anchorDate: F.start, calendar: F.calendar)
        XCTAssertTrue(driver.engine.start(plan: heldPlan()))
        driver.startTimedExercise()
        driver.clock.advance(by: 45)
        driver.engine.tick()

        driver.engine.skipCurrentStep()

        XCTAssertEqual(F.sets(driver, itemID: "timed-a").map(\.heldSeconds), [45])
    }

    func testRestStretchTimedItemInACardioPlanIsStillHeldTimeNotCardio() throws {
        let driver = ScenarioDriver(anchorDate: F.start, calendar: F.calendar)
        XCTAssertTrue(driver.engine.start(plan: heldPlan(category: .cardio, role: .restStretch)))
        driver.startTimedExercise()
        driver.clock.advance(by: 20)
        driver.pauseTimedExercise()
        driver.finishPartialTimedExercise()
        XCTAssertTrue(driver.endSession())

        XCTAssertTrue(try driver.modelContext.fetch(FetchDescriptor<CardioSessionLog>()).isEmpty)
        XCTAssertEqual(F.sets(driver, itemID: "timed-a").map(\.heldSeconds), [20])
    }

    func testReapingARunningStretchDoesNotCountItAsCardioWork() throws {
        let driver = ScenarioDriver(anchorDate: F.start, calendar: F.calendar)
        XCTAssertTrue(driver.engine.start(plan: heldPlan()))
        driver.startTimedExercise()
        driver.clock.advance(by: 120)
        driver.engine.tick()

        XCTAssertEqual(driver.engine.reapInFlight(state: try XCTUnwrap(driver.engine.state)), .deleted,
                       "an unfinished stretch is not logged work, so the empty shell is deleted")
    }

    func testReapingARunningCardioBlockStillCountsItsServedTime() throws {
        let driver = ScenarioDriver(anchorDate: F.start, calendar: F.calendar)
        XCTAssertTrue(driver.engine.start(plan: heldPlan(category: .cardio)))
        driver.startTimedExercise()
        driver.clock.advance(by: 120)
        driver.engine.tick()

        XCTAssertEqual(
            driver.engine.reapInFlight(state: try XCTUnwrap(driver.engine.state)),
            .finalizedPartial(durationSeconds: 120)
        )
    }

    func testTimedRestStretchRowGetsTheSameTimerReadoutAsATimedExercise() throws {
        let driver = ScenarioDriver(anchorDate: F.start, calendar: F.calendar)
        XCTAssertTrue(driver.engine.start(plan: heldPlan(category: .strength, role: .restStretch)))

        func currentTimer() throws -> ExerciseRowModel.TimedReadout {
            let row = driver.engine.rows.compactMap { row -> ExerciseRowModel? in
                guard case .exercise(let model) = row, model.placement == .current else { return nil }
                return model
            }.first
            return try XCTUnwrap(row?.timed, "a timed rest stretch needs a timer control")
        }

        var timer = try currentTimer()
        XCTAssertEqual(timer.mode, .idle)
        XCTAssertEqual(timer.totalSeconds, 300)
        driver.startTimedExercise()
        F.run(driver, seconds: 60)
        timer = try currentTimer()
        XCTAssertEqual(timer.mode, .running)
        XCTAssertEqual(timer.secondsRemaining, 240)
    }
}
