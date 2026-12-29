import XCTest
@testable import WorkoutCore

/// The v3 break as shipped content: one day, a pool of long holds
/// whose definitions (not the slot scheme) set the hold time.
final class MovementBreakContentTests: XCTestCase {
    private let v3 = "practice-visits"
    private let calendar = LedgerFixtures.calendar

    private func store() -> ProgramProgressStore {
        let store = ProgramProgressStore(backing: InMemoryProgramProgressBacking())
        store.activePlanID = v3
        store.setStartDate(LedgerFixtures.date(2026, 11, 2), for: v3)
        return store
    }

    func testV3HasOneBreakDayAndTheWeekdaySpecificOnesAreGone() throws {
        let program = try XCTUnwrap(BundledContent.snapshot().program(id: v3))
        XCTAssertEqual(program.days.filter { $0.purpose == "movement_break" }.map(\.id), [MovementBreak.dayID])
        for old in ["break-calf", "break-hip-front", "break-outer-hip"] {
            XCTAssertNil(program.day(id: old), old)
        }
        let day = try XCTUnwrap(program.day(id: MovementBreak.dayID))
        XCTAssertNil(day.availableWeekdays, "offered every day")
        XCTAssertEqual(day.slots.map(\.rotation.id), [MovementBreak.slotID])
        XCTAssertEqual(Set(day.slots[0].pool), Set(MovementBreak.allExerciseIDs))
    }

    func testEveryOfferedHoldIsALongPassiveHoldForItsRegion() throws {
        let snapshot = BundledContent.snapshot()
        for region in BodyRegion.allCases {
            for id in MovementBreak.exerciseIDs(for: region) {
                let exercise = try XCTUnwrap(snapshot.exercisesByID[id], id)
                XCTAssertEqual(exercise.region, region, id)
                let hold = try XCTUnwrap(exercise.tempo?.steps.first { $0.label == "Hold" }, id)
                XCTAssertEqual(hold.timing, .fixed(seconds: 150), id)
                XCTAssertEqual(exercise.tempo?.repetitions, 1, id)
                if exercise.sides.isPerSide {
                    XCTAssertTrue(exercise.cue?.contains("two and a half minutes per side") == true, id)
                }
            }
        }
    }

    func testTheBreakPlanCarriesTheLogsChosenHold() throws {
        let store = store()
        let wednesday = LedgerFixtures.date(2026, 11, 11)
        let empty = try XCTUnwrap(ProgramLibrary.movementBreakPlan(
            on: wednesday, ledger: LedgerFixtures.ledger([]), calendar: calendar, store: store
        ))
        XCTAssertEqual(empty.dayID, MovementBreak.dayID)
        XCTAssertEqual(empty.purpose, "movement_break")
        XCTAssertEqual(empty.items.filter { $0.role == .work }.map(\.exerciseID), ["practice-hold-rear-thigh"])

        // Everything but hip rotators worked this week: the break follows.
        let sets = BodyRegion.allCases.filter { $0 != .hipRotators }.map {
            LedgerSet(exerciseID: "drill", date: wednesday, heldSeconds: 150, regionID: $0.rawValue)
        }
        let ledger = LedgerFixtures.ledger([LedgerFixtures.session("m", on: wednesday, dayID: "mob", plan: nil, sets: sets)])
        let plan = try XCTUnwrap(ProgramLibrary.movementBreakPlan(on: wednesday, ledger: ledger, calendar: calendar, store: store))
        let work = plan.items.filter { $0.role == .work }
        XCTAssertEqual(work.map(\.exerciseID), ["practice-hold-outer-hip"])
        XCTAssertEqual(work.map(\.exerciseName), ["Outer Hip Hold"])
        XCTAssertEqual(work.map(\.prescription), [.tempo])
        XCTAssertEqual(work.first?.slotID, MovementBreak.slotID)
    }

    func testProgramsWithoutABreakHoldDayOfferNoChoiceBreak() {
        let store = ProgramProgressStore(backing: InMemoryProgramProgressBacking())
        store.activePlanID = "practice-blocks"
        store.setStartDate(LedgerFixtures.date(2026, 11, 2), for: "practice-blocks")
        XCTAssertNil(ProgramLibrary.movementBreakPlan(
            on: LedgerFixtures.date(2026, 11, 11), ledger: LedgerFixtures.ledger([]), calendar: calendar, store: store
        ))
    }

    func testTheBreakIsOfferedEveryWeekdayThroughTodayPlans() {
        let store = store()
        for offset in 0..<7 {
            let day = LedgerFixtures.calendar.date(byAdding: .day, value: offset, to: LedgerFixtures.date(2026, 11, 9))!
            let breaks = ProgramLibrary.todayPlans(on: day, calendar: calendar, store: store, weekPlans: nil)
                .optionalByPurpose["movement_break"] ?? []
            XCTAssertEqual(breaks.map(\.dayID), [MovementBreak.dayID], "day \(offset)")
        }
    }
}
