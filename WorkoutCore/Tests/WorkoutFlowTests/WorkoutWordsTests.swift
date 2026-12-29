import XCTest
@testable import WorkoutCore
@testable import WorkoutFlow

/// Where a workout stands and what it was, in the words people read.
@MainActor
final class WorkoutWordsTests: XCTestCase {
    private var calendar: Calendar { HeldTimeFixtures.calendar }
    private var monday: Date { calendar.date(from: DateComponents(year: 2026, month: 1, day: 5, hour: 12))! }

    func testSetsOfOneExerciseAfterAnotherCountAsSetsNotRounds() throws {
        let driver = ScenarioDriver(anchorDate: monday, calendar: calendar, programID: "bodybuilding-starter")
        XCTAssertTrue(driver.startTodaysWorkout())
        let position = try XCTUnwrap(driver.engine.workPosition)
        XCTAssertEqual(position.text, "Set 1 of \(position.total)")
        try driveSetsBySets(driver)
        XCTAssertTrue(driver.endSession())

        let session = try XCTUnwrap(driver.fetchSessions().first)
        XCTAssertGreaterThan(session.rounds.count, 1)
        XCTAssertEqual(session.countedRounds, 0)
        XCTAssertEqual(position.total, session.loggedSets.count)
    }

    func testARestDoesNotMoveThePositionOn() throws {
        let driver = ScenarioDriver(anchorDate: monday, calendar: calendar, programID: "bodybuilding-starter")
        XCTAssertTrue(driver.startTodaysWorkout())
        let total = try XCTUnwrap(driver.engine.workPosition).total
        driver.engine.skipCurrentStep()
        while driver.engine.phase == .rest { driver.engine.skipCurrentStep() }
        XCTAssertEqual(driver.engine.workPosition?.text, "Set 2 of \(total)")
    }

    func testAPercentageNeedsFourFullWeeks() {
        func percent(after fullWeeks: Int) -> Int? {
            TrainingRhythmSummary(
                category: .strength, completedThisWeek: 1, plannedThisWeek: 3,
                rollingFourWeekCompletionRate: 0.75, successfulWeekStreak: 0, fullWeeks: fullWeeks
            ).fourWeekPercent
        }
        XCTAssertNil(percent(after: 0))
        XCTAssertNil(percent(after: 3))
        XCTAssertEqual(percent(after: 4), 75)
    }

    func testTheFirstWeightComesWithAWayToChooseIt() throws {
        let driver = ScenarioDriver(anchorDate: monday, calendar: calendar, programID: "bodybuilding-starter")
        XCTAssertTrue(driver.startTodaysWorkout())
        let engine = driver.engine
        let item = try XCTUnwrap(engine.currentItem)
        guard case .effort(let reps, _) = item.prescription else { return XCTFail("no reps") }
        XCTAssertEqual(
            engine.entryEditorModel(for: item).firstWeightHint,
            "Pick a weight you could lift about \(reps.lowerBound + 2) times, and stop at \(reps.lowerBound)."
        )
        for field in engine.targets.loadFields(for: item, exercise: engine.exercise(for: item)) {
            engine.setLoad(60, field: field.id, for: item.id)
        }
        XCTAssertNil(engine.entryEditorModel(for: item).firstWeightHint)
    }
}
