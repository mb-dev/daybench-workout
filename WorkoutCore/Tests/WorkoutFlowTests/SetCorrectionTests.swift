import XCTest
import SwiftData
@testable import WorkoutFlow
@testable import WorkoutCore

/// Every logged set of every exercise can be corrected, during the workout
/// and afterwards, whatever shape the day has.
@MainActor
final class SetCorrectionTests: XCTestCase {
    private var calendar: Calendar { HeldTimeFixtures.calendar }

    private func monday() -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 1, day: 5, hour: 12))!
    }

    private func rows(_ driver: ScenarioDriver) -> [ExerciseRowModel] {
        driver.engine.rows.compactMap { if case .exercise(let model) = $0 { return model } else { return nil } }
    }

    private func correct(_ driver: ScenarioDriver, itemID: String, load: String?, reps: String) throws -> [LoggedSet] {
        let item = try XCTUnwrap(driver.engine.item(withID: itemID))
        let sets = driver.engine.loggedSets(for: item)
        let group = try XCTUnwrap(LoggedSetEditGroup(sets: sets, displayUnit: .lbs))
        var drafts = group.editorDrafts(displayUnit: .lbs)
        if let load { drafts[LoggedSetEditFieldID.field(LoggedSetField.totalLoadID)] = load }
        drafts[LoggedSetEditFieldID.field(LoggedSetField.repsID)] = reps
        XCTAssertTrue(driver.engine.correctLoggedSets(
            sets, for: item,
            correction: LoggedSetCorrection(fieldDrafts: drafts, displayUnit: .lbs, note: "", exerciseID: try XCTUnwrap(item.exerciseID))
        ))
        return sets
    }

    /// One exercise after the other: each confirmed set is stored in a round
    /// of its own, so several rounds carry the same number.
    func testEverySetOfASetsBySetsDayCanBeCorrected() throws {
        let driver = ScenarioDriver(anchorDate: monday(), calendar: calendar, programID: "bodybuilding-starter")
        XCTAssertTrue(driver.startTodaysWorkout())
        XCTAssertEqual(driver.engine.plan?.ordering, .slotMajor)
        try driveSetsBySets(driver)

        let logged = rows(driver).filter { $0.placement == .done }
        XCTAssertEqual(logged.count, driver.fetchLoggedSets().count)
        XCTAssertGreaterThan(Set(logged.compactMap(\.exerciseID)).count, 3)
        for row in logged {
            XCTAssertNotNil(row.editableSetID, "no pencil on \(row.title), \(row.itemID)")
        }

        // The second exercise's second set.
        let second = try XCTUnwrap(rows(driver).filter { $0.exerciseID != logged[0].exerciseID }.dropFirst().first)
        let others = driver.fetchLoggedSets().filter { $0.plannedItemID != second.itemID }.map { ($0.id, $0.reps) }
        let sets = try correct(driver, itemID: second.itemID, load: "72.5", reps: "11")
        XCTAssertEqual(sets.map(\.reps), [11])
        XCTAssertEqual(sets.first?.totalLoad(in: .lbs) ?? 0, 72.5, accuracy: 0.01)
        XCTAssertEqual(
            driver.fetchLoggedSets().filter { $0.plannedItemID != second.itemID }.map(\.reps).sorted(),
            others.map(\.1).sorted(), "only the corrected set changed"
        )
        let row = try XCTUnwrap(rows(driver).first { $0.itemID == second.itemID })
        XCTAssertTrue(row.pills.contains { $0.value.contains("72.5") })
    }

    /// The next set starts from the last one: the corrected one.
    func testTheNextSetStartsFromTheCorrectedNumbers() throws {
        let driver = ScenarioDriver(anchorDate: monday(), calendar: calendar, programID: "bodybuilding-starter")
        XCTAssertTrue(driver.startTodaysWorkout())
        let plan = try XCTUnwrap(driver.engine.plan)
        let first = try XCTUnwrap(plan.items.first { $0.role == .work })
        let later = plan.items.filter { $0.role == .work && $0.slotID == first.slotID && $0.id != first.id }
        XCTAssertGreaterThan(later.count, 1)
        let field = LoggedSetField.totalLoadID
        driver.engine.setLoad(10, field: field, for: first.id)
        driver.engine.setEffort(9, for: first.id)
        driver.engine.confirmEntry(for: first)
        driver.engine.setLoad(50, field: field, for: later[1].id)

        _ = try correct(driver, itemID: first.id, load: "95", reps: "8")

        XCTAssertEqual(driver.engine.entry(for: later[0].id).loads[field] ?? 0, 95, accuracy: 0.01)
        XCTAssertEqual(driver.engine.entry(for: later[0].id).effort, 8)
        XCTAssertEqual(driver.engine.entry(for: later[1].id).loads[field] ?? 0, 50, accuracy: 0.01, "typed for that set")
    }

    /// A giant set: every station of a round, in one stored round.
    func testEveryStationOfACircuitCanBeCorrected() throws {
        let driver = ScenarioDriver(anchorDate: monday(), calendar: calendar)
        XCTAssertTrue(driver.startTodaysWorkout())
        XCTAssertEqual(driver.engine.plan?.ordering, .roundMajor)
        driveCurrentWorkoutToCompletion(driver)
        let stations = Set(driver.engine.plan?.items.filter { $0.role == .work }.map(\.id) ?? [])
        let logged = rows(driver).filter { stations.contains($0.itemID) }
        XCTAssertGreaterThan(logged.count, 4)
        for row in logged {
            XCTAssertNotNil(row.editableSetID, "no pencil on \(row.title), \(row.itemID)")
        }
        let last = try XCTUnwrap(logged.last)
        XCTAssertEqual(try correct(driver, itemID: last.itemID, load: nil, reps: "9").map(\.reps), [9])
    }

    /// A lighter warm-up set written into the scheme before the work sets.
    func testAWarmUpSetIsCorrectedOnItsOwn() throws {
        let row = Exercise(id: "bb-barbell-row", name: "Barbell Row", pattern: "Pull", category: .strength, load: [.total()])
        let curl = Exercise(id: "bb-hammer-curl", name: "Hammer Curl", pattern: "Curl", category: .strength, load: [.total()])
        let warmUp = RepScheme(rounds: 3, reps: 5...8, setShapes: [
            SetShape(reps: 10...10, loadFactor: 0.5, note: "warm-up"), SetShape(reps: 5...8), SetShape(reps: 5...8),
        ])
        let day = DayPlan(
            id: "warm-up-day", name: "Warm-up day", category: .strength, roundStyle: .stations, ordering: .slotMajor,
            slots: [
                PlanSlot(rotation: SlotRotation(id: "w1", role: "Row", variants: [row.id], scheme: warmUp)),
                PlanSlot(rotation: SlotRotation(id: "w2", role: "Curl", variants: [curl.id], scheme: warmUp)),
            ],
            restBetweenRoundsSeconds: 60
        )
        let plan = day.plan(
            at: ProgramClock(anchorDate: monday()).position(on: monday(), calendar: calendar),
            lookup: { [row.id: row, curl.id: curl][$0] }
        )
        let driver = ScenarioDriver(anchorDate: monday(), calendar: calendar)
        XCTAssertTrue(driver.engine.start(plan: plan))
        let work = plan.items.filter { $0.role == .work }
        XCTAssertEqual(work.count, 6)
        for (index, item) in work.enumerated() {
            if driver.engine.phase == .rest { driver.engine.skipCurrentStep() }
            XCTAssertEqual(driver.engine.currentItem?.id, item.id)
            for field in driver.engine.targets.loadFields(for: item, exercise: driver.engine.exercise(for: item)) {
                driver.engine.setLoad(index % 3 == 0 ? 45 : 95, field: field.id, for: item.id)
            }
            driver.engine.setEffort(index % 3 == 0 ? 10 : 6, for: item.id)
            driver.engine.confirmEntry(for: item)
        }
        let curlWarmUp = work[3]
        XCTAssertEqual(driver.engine.loggedSets(for: curlWarmUp).map(\.reps), [10])
        _ = try correct(driver, itemID: curlWarmUp.id, load: "20", reps: "12")
        XCTAssertEqual(driver.engine.loggedSets(for: curlWarmUp).map(\.reps), [12])
        XCTAssertEqual(work.filter { $0.id != curlWarmUp.id }.map { driver.engine.loggedSets(for: $0).first?.reps }, [10, 6, 6, 6, 6])
    }

    /// Left and right are two rows with their own seconds: a correction of
    /// one side never lands on the other.
    func testLeftAndRightKeepTheirOwnResult() throws {
        let sets = [(ExerciseSide.left, 12.0), (.right, 14.0)].map { side, seconds in
            LoggedSet(
                exerciseID: "copenhagen-plank", exerciseName: "Copenhagen Plank", patternID: "core", pattern: "Core",
                fields: [.number(id: LoggedSetField.repsID, label: "sec", value: seconds)], side: side
            )
        }
        let group = try XCTUnwrap(LoggedSetEditGroup(sets: sets, displayUnit: .lbs))
        var drafts = group.editorDrafts(displayUnit: .lbs)
        let labels = group.editorFields(drafts: drafts, displayUnit: .lbs).map(\.label)
        XCTAssertTrue(labels.contains("Left sec") && labels.contains("Right sec"), "\(labels)")
        let effort = LoggedSetEditFieldID.field(LoggedSetField.repsID)
        drafts[LoggedSetEditFieldID.sided(effort, .right)] = "19"

        let context = ModelContext(makeInMemoryModelContainer())
        sets.forEach(context.insert)
        let correction = LoggedSetCorrection(fieldDrafts: drafts, displayUnit: .lbs, note: "", exerciseID: "bb-plank")
        try LoggedSetCorrectionService(modelContext: context).apply(correction, to: sets)
        XCTAssertEqual(sets.map(\.reps), [12, 19])
    }

    /// Tempo reps that agree on both sides are asked once and go to both.
    func testEqualRepsOnBothSidesAreOneField() throws {
        let sets = [ExerciseSide.left, .right].map { side in
            LoggedSet(
                exerciseID: "practice-rest-side-reach", exerciseName: "Side Reach", patternID: "mobility", pattern: "Mobility",
                fields: [.number(id: LoggedSetField.repsID, label: "reps", value: 5)], side: side, targetReps: 5
            )
        }
        let group = try XCTUnwrap(LoggedSetEditGroup(sets: sets, displayUnit: .lbs))
        var drafts = group.editorDrafts(displayUnit: .lbs)
        let effort = LoggedSetEditFieldID.field(LoggedSetField.repsID)
        XCTAssertEqual(drafts[effort], "5")
        drafts[effort] = "4"
        let correction = LoggedSetCorrection(fieldDrafts: drafts, displayUnit: .lbs, note: "", exerciseID: "practice-rest-side-reach")
        for set in sets { set.applyEdit(fieldDrafts: correction.fieldDrafts(for: set.side), displayUnit: .lbs) }
        XCTAssertEqual(sets.map(\.reps), [4, 4])
    }
}
