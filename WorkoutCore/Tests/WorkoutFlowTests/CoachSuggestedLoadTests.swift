import XCTest
import SwiftData
@testable import WorkoutFlow
@testable import WorkoutCore

/// The coach's suggested load fills in only where the logbook gives the
/// app nothing to recommend, and never becomes a progression input.
@MainActor
final class CoachSuggestedLoadTests: XCTestCase {
    private let day = Calendar(identifier: .gregorian).date(
        from: DateComponents(year: 2026, month: 12, day: 16, hour: 12)
    )!

    private func plan(
        exerciseID: String,
        name: String,
        reps: ClosedRange<Int>,
        suggestion: WeekPlan.SuggestedLoad?,
        suggestedFor: String? = nil
    ) -> SessionPlan {
        let items = (1...3).map { round in
            PlannedItem(
                id: "item-\(round)", round: round, role: .work, slotID: "slot",
                exerciseID: exerciseID, exerciseName: name,
                prescription: .effort(reps: reps, note: nil),
                swapPool: [exerciseID],
                progressionGate: .allSets, progressionSetCount: 3
            )
        }
        var plan = SessionPlan(
            dayID: "wednesday", dayName: "Bonus C", category: .strength, wave: 1,
            isTestWeek: false, roundStyle: .stations, items: items
        )
        if let suggestion {
            plan.coachNotes = CoachNotes(
                loads: ["slot": .init(exerciseID: suggestedFor ?? exerciseID, load: suggestion)]
            )
        }
        return plan
    }

    private func loadPills(_ engine: SessionEngine) -> [String] {
        engine.rows.compactMap { row -> String? in
            guard case .exercise(let model) = row, model.placement == .current else { return nil }
            return model.pills.first { $0.id != "effort" }.map { "\($0.value) \($0.label)" }
        }
    }

    func testAssistedLiftWithNoHistoryShowsTheCoachsLoadAtTheBottomOfTheRange() throws {
        let driver = ScenarioDriver(anchorDate: day, today: day)
        let pullUp = plan(
            exerciseID: "pull-up", name: "Pull-Up", reps: 4...6,
            suggestion: .init(field: "assistance", value: 70, unit: .lbs)
        )
        XCTAssertTrue(driver.engine.start(plan: pullUp))
        let item = try XCTUnwrap(driver.engine.state?.plan.items.first)
        let target = driver.engine.target(for: item)
        XCTAssertEqual(target.source, .coach)
        XCTAssertEqual(target.loadValue, 70)
        XCTAssertEqual(target.loadFieldID, LoggedSetField.assistanceLoadID)
        XCTAssertEqual(target.effortValue, 4)
        XCTAssertEqual(driver.engine.targetText(for: item), "assist 70 lbs × 4 reps")
        XCTAssertEqual(loadPills(driver.engine), ["assist 70 lbs load"])
    }

    func testWithoutASuggestionAnAssistedLiftAsksForALoadInsteadOfSayingBodyweight() throws {
        let driver = ScenarioDriver(anchorDate: day, today: day)
        XCTAssertTrue(driver.engine.start(plan: plan(exerciseID: "pull-up", name: "Pull-Up", reps: 4...6, suggestion: nil)))
        let item = try XCTUnwrap(driver.engine.state?.plan.items.first)
        XCTAssertEqual(driver.engine.target(for: item).source, .empty)
        XCTAssertEqual(loadPills(driver.engine), ["choose load"])
    }

    func testTheAppsOwnTargetWinsOverTheSuggestion() throws {
        let driver = ScenarioDriver(anchorDate: day, today: day)
        let suggestion = WeekPlan.SuggestedLoad(field: "air", value: 20, unit: .lbs)
        let press = plan(
            exerciseID: "keiser-standing-shoulder-press", name: "Keiser Rack Shoulder Press",
            reps: 8...12, suggestion: suggestion
        )
        XCTAssertTrue(driver.engine.start(plan: press))
        let first = try XCTUnwrap(driver.engine.state?.plan.items.first)
        XCTAssertEqual(driver.engine.target(for: first).source, .coach, "nothing logged yet")
        XCTAssertEqual(driver.engine.target(for: first).loadValue, 20)

        // Log the session heavier than the suggestion, then come back a week later.
        for index in 0..<3 {
            let item = try XCTUnwrap(driver.engine.state?.plan.items[index])
            driver.engine.setLoad(35, field: LoggedSetField.airLoadID, for: item.id)
            driver.engine.setEffort(9, for: item.id)
            driver.engine.confirmEntry(for: item)
            if driver.engine.phase == .superset { driver.engine.completeRound() }
        }
        XCTAssertTrue(driver.endSession())
        driver.advance(days: 7)
        XCTAssertTrue(driver.engine.start(plan: press))
        let next = try XCTUnwrap(driver.engine.state?.plan.items.first)
        let target = driver.engine.target(for: next)
        XCTAssertEqual(target.source, .doubleProgression)
        XCTAssertEqual(target.loadValue, 35, "from the logged sets, not the coach's 20")
        XCTAssertEqual(target.effortValue, 10)
    }

    func testAfterALongLayoffTheSuggestionReplacesTheEmptyTarget() throws {
        let driver = ScenarioDriver(anchorDate: day, today: day)
        let bare = plan(
            exerciseID: "keiser-standing-shoulder-press", name: "Keiser Rack Shoulder Press",
            reps: 8...12, suggestion: nil
        )
        XCTAssertTrue(driver.engine.start(plan: bare))
        for index in 0..<3 {
            let item = try XCTUnwrap(driver.engine.state?.plan.items[index])
            driver.engine.setLoad(35, field: LoggedSetField.airLoadID, for: item.id)
            driver.engine.setEffort(8, for: item.id)
            driver.engine.confirmEntry(for: item)
            if driver.engine.phase == .superset { driver.engine.completeRound() }
        }
        XCTAssertTrue(driver.endSession())

        driver.advance(days: 60)
        XCTAssertTrue(driver.engine.start(plan: bare))
        let item = try XCTUnwrap(driver.engine.state?.plan.items.first)
        XCTAssertEqual(driver.engine.target(for: item).source, .empty, "56+ days away: the app prescribes nothing")
        XCTAssertTrue(driver.discardSession())

        let suggested = plan(
            exerciseID: "keiser-standing-shoulder-press", name: "Keiser Rack Shoulder Press",
            reps: 8...12, suggestion: .init(field: "air", value: 30, unit: .lbs)
        )
        XCTAssertTrue(driver.engine.start(plan: suggested))
        let again = try XCTUnwrap(driver.engine.state?.plan.items.first)
        let target = driver.engine.target(for: again)
        XCTAssertEqual(target.source, .coach)
        XCTAssertEqual(target.loadValue, 30)
        XCTAssertEqual(target.effortValue, 8)
    }

    func testASuggestionWrittenForAnotherExerciseIsIgnored() throws {
        let driver = ScenarioDriver(anchorDate: day, today: day)
        let swapped = plan(
            exerciseID: "pull-up", name: "Pull-Up", reps: 4...6,
            suggestion: .init(field: "assistance", value: 70, unit: .lbs),
            suggestedFor: "dip"
        )
        XCTAssertTrue(driver.engine.start(plan: swapped))
        let item = try XCTUnwrap(driver.engine.state?.plan.items.first)
        XCTAssertEqual(driver.engine.target(for: item).source, .empty)
    }

    func testAWeekPlansLoadReachesTheResolvedSession() throws {
        let weekPlan = WeekPlan(
            programID: "practice-visits",
            weekStart: "2026-12-14",
            days: ["wednesday": .init(slots: [
                "pv-c-pull": .init(load: .init(field: "assistance", value: 70, unit: .lbs)),
            ])]
        )
        let driver = ScenarioDriver(anchorDate: day, today: day, programID: "practice-visits")
        let base = try XCTUnwrap(ProgramLibrary.plan(
            dayID: "wednesday", on: day, calendar: driver.calendar,
            store: driver.programStore, overrides: driver.dayOverrides
        ))
        let program = try XCTUnwrap(ContentRegistry.shared.snapshot.program(id: "practice-visits"))
        let resolved = base.applying(weekPlan, day: program.day(id: "wednesday"))
        let pull = try XCTUnwrap(resolved.items.first { $0.slotID == "pv-c-pull" && $0.role == .work })
        XCTAssertEqual(resolved.coachLoad(for: pull), .init(field: "assistance", value: 70, unit: .lbs))
        let press = try XCTUnwrap(resolved.items.first { $0.slotID == "pv-c-press" && $0.role == .work })
        XCTAssertNil(resolved.coachLoad(for: press))
        // A session saved before the field existed still decodes.
        let old = try JSONDecoder().decode(CoachNotes.self, from: Data(#"{"slots":{"a":"note"}}"#.utf8))
        XCTAssertNil(old.loads)
    }
}
