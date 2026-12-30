import XCTest
import SwiftData
@testable import WorkoutFlow
@testable import WorkoutCore

/// Kilograms or pounds can be chosen, or arrive from the computer, at any
/// moment. The workout follows at once, and no number changes its meaning.
@MainActor
final class UnitChangeTests: XCTestCase {
    private let day = Calendar.mondayFirst.date(from: DateComponents(year: 2026, month: 5, day: 4, hour: 12))!
    private let bench = "bb-barbell-bench-press"
    private let load = LoggedSetField.totalLoadID

    override func setUp() async throws {
        // Settings of their own, not the ones on this computer.
        SampleData.begin()
        AthleteStore.shared.setUnits(.lbs)
    }

    override func tearDown() async throws {
        SampleData.end()
    }

    private func plan(sets: Int = 3) -> SessionPlan {
        var plan = SessionPlan(
            dayID: "push", dayName: "Push", category: .strength, wave: 1, isTestWeek: false,
            roundStyle: .stations, ordering: .slotMajor,
            items: (1...sets).map { round in
                PlannedItem(
                    id: "set-\(round)", round: round, role: .work, slotID: "bench",
                    exerciseID: bench, exerciseName: "Bench", prescription: .effort(reps: 6...8, note: nil),
                    swapPool: [bench], progressionGate: .allSets, progressionSetCount: sets
                )
            }
        )
        plan.gymID = "garage"
        return plan
    }

    private func driver(on date: Date? = nil) throws -> ScenarioDriver {
        let driver = ScenarioDriver(anchorDate: day, today: date ?? day)
        driver.gyms.save(Gym(
            id: "garage", name: "Garage", units: .kg,
            racks: [WeightRack(id: "rack", name: "Rack", kind: .plates, sizes: [20, 10, 5, 2.5, 1.25], bar: 20)],
            equipment: Equipment.allCases
        ))
        XCTAssertTrue(driver.engine.start(plan: plan()))
        return driver
    }

    private func item(_ round: Int, _ driver: ScenarioDriver) throws -> PlannedItem {
        try XCTUnwrap(driver.engine.item(withID: "set-\(round)"))
    }

    private func currentRow(_ driver: ScenarioDriver) throws -> ExerciseRowModel {
        try XCTUnwrap(driver.engine.rows.lazy.compactMap {
            if case .exercise(let model) = $0, model.placement == .current { return model } else { return nil }
        }.first)
    }

    private func log(_ value: Double, reps: Double, set round: Int, _ driver: ScenarioDriver) throws {
        driver.engine.setLoad(value, field: load, for: "set-\(round)")
        driver.engine.setEffort(reps, for: "set-\(round)")
        driver.engine.confirmEntry(for: try item(round, driver))
    }

    // MARK: - The field

    func testAFieldWithoutAUnitFollowsTheUnitInUse() throws {
        let field = try XCTUnwrap(Catalog.exercise(id: bench)?.load.first)
        XCTAssertEqual(field.unit, .lbs)
        AthleteStore.shared.setUnits(.kg)
        XCTAssertEqual(field.unit, .kg)
        XCTAssertEqual(ExerciseLoadInput.total(unit: .lbs).unit, .lbs)

        let bare = try JSONDecoder().decode(ExerciseLoadInput.self, from: JSONEncoder().encode(ExerciseLoadInput.total()))
        let named = try JSONDecoder().decode(ExerciseLoadInput.self, from: JSONEncoder().encode(ExerciseLoadInput.total(unit: .lbs)))
        XCTAssertNil(bare.namedUnit)
        XCTAssertEqual(named.namedUnit, .lbs)
    }

    func testSixtyTypedAfterChoosingKilogramsIsSixtyKilograms() throws {
        AthleteStore.shared.setUnits(.kg)
        let driver = try driver()
        let label = driver.engine.entryEditorModel(for: try item(1, driver)).fields.first?.label
        XCTAssertEqual(label, "load (kg)")
        try log(60, reps: 8, set: 1, driver)
        let weight = try XCTUnwrap(driver.fetchLoggedSets().first?.fields.first { $0.id == load }?.weightValue)
        XCTAssertEqual(weight, LoggedWeight(value: 60, unit: .kg))
    }

    func testAUnitFromTheComputerReachesTheWorkout() throws {
        let driver = try driver()
        driver.engine.setLoad(100, field: load, for: "set-1")
        var file = AthleteStore.shared.state.file
        AthleteStore.shared.adopt(file, programStore: driver.programStore)
        file.units = .kg
        file.updatedAt = "2099-01-01T00:00:00Z"
        XCTAssertTrue(AthleteStore.shared.adopt(file, programStore: driver.programStore))
        XCTAssertEqual(driver.engine.entryEditorModel(for: try item(1, driver)).fields.first?.label, "load (kg)")
        XCTAssertEqual(driver.engine.entry(for: "set-1").loads[load] ?? 0, 45.359, accuracy: 0.001)
    }

    // MARK: - A running workout

    func testARunningWorkoutKeepsWhatWasLoggedTypedAndFilledIn() throws {
        let driver = try driver()
        try log(135, reps: 8, set: 1, driver)
        // The next set opens with 135 filled in; this one was typed.
        driver.engine.setLoad(200, field: load, for: "set-3")
        XCTAssertEqual(driver.engine.entry(for: "set-2").loads[load], 135)

        AthleteStore.shared.setUnits(.kg)

        let logged = try XCTUnwrap(driver.fetchLoggedSets().first?.fields.first { $0.id == load }?.weightValue)
        XCTAssertEqual(logged, LoggedWeight(value: 135, unit: .lbs), "a logged set is never rewritten")
        XCTAssertEqual(driver.engine.entry(for: "set-2").loads[load], 60, "135 lb is 61.2 kg, and the plates make 60 or 62.5")
        XCTAssertEqual(driver.engine.entry(for: "set-3").loads[load] ?? 0, 90.718, accuracy: 0.001, "typed for that set")

        AthleteStore.shared.setUnits(.lbs)
        XCTAssertEqual(driver.engine.entry(for: "set-3").loads[load] ?? 0, 200, accuracy: 0.001)
    }

    func testCorrectingTheMistypedSetReachesTheNextOne() throws {
        let driver = try driver()
        // 60 kg typed while the app still said pounds.
        try log(60, reps: 8, set: 1, driver)
        AthleteStore.shared.setUnits(.kg)
        let first = try item(1, driver)
        let sets = driver.engine.loggedSets(for: first)
        let group = try XCTUnwrap(LoggedSetEditGroup(sets: sets, displayUnit: .kg))
        var drafts = group.editorDrafts(displayUnit: .kg)
        drafts[LoggedSetEditFieldID.field(load)] = "60"
        XCTAssertTrue(driver.engine.correctLoggedSets(
            sets, for: first,
            correction: LoggedSetCorrection(fieldDrafts: drafts, displayUnit: .kg, note: "", exerciseID: bench)
        ))
        XCTAssertEqual(driver.engine.entry(for: "set-2").loads[load] ?? 0, 60, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(sets.first).totalLoad(in: .kg), 60, accuracy: 0.001)
    }

    func testAWorkoutRestoredAfterTheChangeKeepsItsWeights() throws {
        let driver = try driver()
        driver.engine.setLoad(100, field: load, for: "set-1")
        driver.engine.setEffort(8, for: "set-1")
        var saved = try XCTUnwrap(driver.engine.state)
        XCTAssertEqual(saved.loadUnit, .lbs)
        driver.engine.cancelTasks()
        driver.engine.state = nil
        AthleteStore.shared.setUnits(.kg)
        SessionStateStore.save(saved)
        XCTAssertTrue(driver.engine.restoreActiveSessionIfNeeded(calendar: .mondayFirst))
        XCTAssertEqual(driver.engine.entry(for: "set-1").loads[load] ?? 0, 45.359, accuracy: 0.001)

        // Saved by an older build: there is no unit to convert from.
        saved.loadUnit = nil
        XCTAssertEqual(driver.engine.inUnitInUse(saved).entries["set-1"]?.loads[load], 100)
    }

    func testUndoOfASkipSurvivesTheChange() throws {
        let driver = try driver()
        driver.engine.setLoad(100, field: load, for: "set-1")
        driver.engine.skipCurrentStep()
        XCTAssertTrue(driver.engine.canUndoSkip)
        AthleteStore.shared.setUnits(.kg)
        XCTAssertTrue(driver.engine.undoSkip())
        XCTAssertEqual(driver.engine.entry(for: "set-1").loads[load] ?? 0, 45.359, accuracy: 0.001)
    }

    // MARK: - What the screens show

    func testTargetPlatesWatchCardAndLiveActivityFollow() throws {
        let driver = try driver()
        for round in 1...3 { try log(135, reps: 7, set: round, driver) }
        XCTAssertTrue(driver.engine.finish())
        driver.advance(days: 2)
        XCTAssertTrue(driver.engine.start(plan: plan()))
        XCTAssertEqual(driver.engine.target(for: try item(1, driver)).loadValue, 135)
        XCTAssertNil(try currentRow(driver).barbellPlateLayout, "the plates here are in kilograms")
        let activity = driver.engine.liveActivitySnapshot

        AthleteStore.shared.setUnits(.kg)

        let target = driver.engine.target(for: try item(1, driver))
        XCTAssertEqual(target.loadValue, 60)
        XCTAssertEqual(driver.engine.targetText(for: try item(1, driver)), "60×8")
        XCTAssertEqual(driver.engine.target(for: try item(1, driver)).effortValue, 8)
        XCTAssertEqual(try currentRow(driver).barbellPlateLayout?.platesPerSide, [20])
        let line = try XCTUnwrap(driver.engine.watchSessionCard?.lines.first)
        XCTAssertEqual(line.target, "60 kg × 8")
        XCTAssertEqual(line.plates, "20 per side")
        XCTAssertEqual(line.last, "Last: 61.2 kg x 7 reps")
        XCTAssertEqual(driver.engine.liveActivitySnapshot, activity, "it names the exercise, never a weight")
    }

    /// No gym set up: nothing says which weights there are, so a last
    /// weight in pounds comes back as a whole step of kilograms.
    func testAConvertedTargetIsAWeightThatCanBeLoaded() throws {
        let driver = ScenarioDriver(anchorDate: day, today: day)
        XCTAssertTrue(driver.engine.start(plan: plan()))
        for round in 1...3 { try log(100, reps: 7, set: round, driver) }
        XCTAssertTrue(driver.engine.finish())
        driver.advance(days: 2)
        AthleteStore.shared.setUnits(.kg)
        XCTAssertTrue(driver.engine.start(plan: plan()))
        XCTAssertEqual(driver.engine.target(for: try item(1, driver)).loadValue, 45)
    }
}
