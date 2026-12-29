import XCTest
@testable import WorkoutCore
@testable import WorkoutFlow

@MainActor
final class WorkoutOccurrenceConfigurationTests: XCTestCase {
    private let calendar = Calendar.mondayFirst

    func testTodayEditsPersistAndReopenWithSelectionsAndRest() throws {
        let date = Date(timeIntervalSince1970: 1_800_000_000)
        let store = makeStore(now: date)
        let baseline = makePlan()
        let configured = baseline.applying(WorkoutOccurrenceOverride(
            slotSelections: ["mon-a2": "bb-cable-chest-fly"]
        ))
        let first = WorkoutOccurrenceConfigurationModel(
            date: date,
            baseline: baseline,
            regularRestSeconds: 90,
            store: store
        )

        first.updatePlan(configured)
        first.setUsesRegularRest(true)

        let reopened = WorkoutOccurrenceConfigurationModel(
            date: date,
            baseline: baseline,
            regularRestSeconds: 90,
            store: store
        )
        XCTAssertEqual(reopened.plan.stationLineup.first?.exerciseID, "bb-cable-chest-fly")
        XCTAssertTrue(reopened.usesRegularRest)
        XCTAssertTrue(reopened.hasSavedOccurrence)
        XCTAssertEqual(store.occurrence(for: date)?.regularRestSeconds, 90)
    }

    func testFutureEditAutosavesAndReopensLikeToday() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let date = calendar.date(byAdding: .day, value: 2, to: now)!
        let store = makeStore(now: now)
        let baseline = makePlan()
        let model = WorkoutOccurrenceConfigurationModel(
            date: date,
            baseline: baseline,
            regularRestSeconds: 90,
            store: store
        )

        model.updatePlan(baseline.applying(WorkoutOccurrenceOverride(
            slotSelections: ["mon-a2": "bb-cable-chest-fly"]
        )))
        XCTAssertEqual(store.occurrence(for: date)?.slotSelections["mon-a2"], "bb-cable-chest-fly")
        let reopened = WorkoutOccurrenceConfigurationModel(
            date: date,
            baseline: baseline,
            regularRestSeconds: 90,
            store: store
        )
        XCTAssertEqual(reopened.plan.stationLineup.first?.exerciseID, "bb-cable-chest-fly")
    }

    func testConfigureSelectionResolvesMixedUnitVariantPrescription() throws {
        let day = try XCTUnwrap(ProgramLibrary.activeProgram()?.day(id: "monday"))
        let position = ProgramClock.Position(
            macrocycle: 1,
            wave: 1,
            weekInWave: 1,
            weekInCycle: 1,
            absoluteWave: 0,
            isTestWeek: false,
            isMobilityDeloadWeek: false
        )
        let baseline = day.plan(at: position)
        let date = Date(timeIntervalSince1970: 1_800_000_000)
        let model = WorkoutOccurrenceConfigurationModel(
            date: date,
            baseline: baseline,
            regularRestSeconds: 90,
            day: day,
            store: makeStore(now: date)
        )

        model.selectExercise("suitcase-hold-carry", forSlot: "mon-a5")

        let carry = try XCTUnwrap(model.plan.stationLineup.first { $0.slotID == "mon-a5" })
        guard case .effort(let range, let note) = carry.prescription else {
            return XCTFail("the loaded carry should use its own prescription")
        }
        XCTAssertEqual(range, 20...35)
        XCTAssertEqual(note, "seconds")
    }

    private func makeStore(now: Date) -> WorkoutOccurrenceOverrideStore {
        WorkoutOccurrenceOverrideStore(
            backing: InMemoryWorkoutOccurrenceOverrideBacking(),
            clock: ManualClock(now: now),
            calendar: calendar,
            planIDProvider: { "test-plan" }
        )
    }

    private func makePlan() -> SessionPlan {
        SessionPlan(
            dayID: "monday",
            dayName: "Monday",
            category: .strength,
            wave: 1,
            isTestWeek: false,
            roundStyle: .stations,
            items: [1, 2].map { round in
                PlannedItem(
                    id: "monday-r\(round)-mon-a2",
                    round: round,
                    role: .work,
                    slotID: "mon-a2",
                    exerciseID: "bb-incline-barbell-press",
                    exerciseName: "Machine Chest Press",
                    prescription: .effort(reps: 8...12, note: nil),
                    swapPool: ["bb-incline-barbell-press", "bb-cable-chest-fly"]
                )
            }
        )
    }
}
