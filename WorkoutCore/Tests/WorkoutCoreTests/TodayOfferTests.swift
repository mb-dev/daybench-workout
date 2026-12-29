import XCTest
@testable import WorkoutCore

/// The one answer to "what about today". Week of Monday 2026-01-05; the
/// starter trains Monday (push), Wednesday (pull) and Friday (legs).
final class TodayOfferTests: XCTestCase {
    private let calendar = Calendar.mondayFirst

    private func day(_ day: Int) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 1, day: day, hour: 12))!
    }

    private func store(_ programID: String = "bodybuilding-starter", start: Int = 5) -> ProgramProgressStore {
        let store = ProgramProgressStore(backing: InMemoryProgramProgressBacking())
        store.activePlanID = programID
        store.setStartDate(day(start), for: programID)
        return store
    }

    private func ledger(_ logged: [(String, Int)], program: String = "bodybuilding-starter") -> ExposureLedger {
        ExposureLedger(sessions: logged.enumerated().map { index, entry in
            LedgerSession(id: "s\(index)", date: day(entry.1), programID: program, dayID: entry.0)
        })
    }

    private func offer(
        on date: Int, logged: [(String, Int)] = [], store: ProgramProgressStore? = nil,
        weekPlans: WeekPlanStore? = nil, moves: WeekScheduleStore? = nil
    ) throws -> TodayOffer {
        let store = store ?? self.store()
        return try XCTUnwrap(ProgramLibrary.todayOffer(
            on: day(date), ledger: ledger(logged, program: ProgramLibrary.activePlanID(store: store)),
            store: store, weekPlans: weekPlans, moves: moves, coach: nil
        ))
    }

    func testAFirstDayOnARestDayOffersTheFirstWorkout() throws {
        let store = store(start: 6)
        let offer = try offer(on: 6, store: store)
        XCTAssertEqual(offer.kind, .firstWorkout)
        XCTAssertEqual(offer.start?.dayID, "bb-push")
        XCTAssertEqual(offer.next?.plan.dayID, "bb-pull")
        XCTAssertEqual(offer.restDayWork?.dayID, "bb-rest", "the walk stays, as the quiet choice")
        XCTAssertEqual(ProgramLibrary.anchorDate(store: store), day(6), "nobody's start date moves")
        // The walk alone is not training.
        XCTAssertEqual(try self.offer(on: 6, logged: [("bb-rest", 6)], store: store).kind, .firstWorkout)
    }

    func testALaterRestDayNamesTheNextWorkoutAndCanStartIt() throws {
        let offer = try offer(on: 6, logged: [("bb-push", 5)])
        XCTAssertEqual(offer.kind, .rest(doneEarlier: nil))
        XCTAssertEqual(offer.next?.plan.dayTitle, "Pull")
        XCTAssertEqual(offer.next.map { calendar.component(.day, from: $0.date) }, 7)
        XCTAssertEqual(offer.start?.dayID, "bb-pull")
    }

    /// "Configure" saves under the workout's own date, also when "Start now"
    /// begins it on an earlier day.
    func testStartingEarlyKeepsTheExercisesPickedForItsOwnDate() throws {
        let picks = WorkoutOccurrenceOverrideStore(
            backing: InMemoryWorkoutOccurrenceOverrideBacking(), clock: ManualClock(now: day(5))
        )
        for (today, own, logged) in [(6, 7, [("bb-push", 5)]), (6, 12, [])] {
            let store = store(start: 6)
            let baseline = ProgramLibrary.plan(on: day(own), store: store, weekPlans: nil, moves: nil, coach: nil)
            let item = try XCTUnwrap(baseline.stationLineup.first { $0.swapPool.count > 1 })
            let other = try XCTUnwrap(item.swapPool.first { $0 != item.exerciseID })
            picks.save(WorkoutOccurrenceOverride(slotSelections: [try XCTUnwrap(item.slotID): other]), for: day(own))
            let offer = try XCTUnwrap(ProgramLibrary.todayOffer(
                on: day(today), ledger: ledger(logged), store: store, weekPlans: nil, overrides: picks, moves: nil, coach: nil
            ))
            XCTAssertEqual(offer.start?.dayID, baseline.dayID)
            XCTAssertEqual(offer.start?.stationLineup.first { $0.slotID == item.slotID }?.exerciseID, other)
        }
    }

    /// A passed date proves nothing: Monday was missed, and the plan still
    /// says Wednesday.
    func testAMissedDayIsNotTreatedAsDone() throws {
        let offer = try offer(on: 7, logged: [("bb-legs", 2)])
        XCTAssertEqual(offer.kind, .workout)
        XCTAssertEqual(offer.start?.dayID, "bb-pull")
    }

    func testAWorkoutDoneEarlyIsNotAskedForAgain() throws {
        let logged = [("bb-push", 5), ("bb-pull", 6)]
        XCTAssertEqual(try offer(on: 6, logged: logged).next?.plan.dayID, "bb-legs", "right after it, Friday is next")
        let wednesday = try offer(on: 7, logged: logged)
        XCTAssertEqual(wednesday.kind, .rest(doneEarlier: .init(workout: "Pull", date: day(6))))
        XCTAssertEqual(wednesday.next?.plan.dayID, "bb-legs")
        XCTAssertNil(wednesday.restDayWork)
        // Next week it is planned again.
        XCTAssertEqual(try offer(on: 14, logged: logged).kind, .workout)
    }

    func testAfterFridayTheNextWorkoutIsMonday() throws {
        let offer = try offer(on: 9, logged: [("bb-push", 5), ("bb-pull", 7), ("bb-legs", 9)])
        XCTAssertEqual(offer.next?.plan.dayID, "bb-push")
        XCTAssertEqual(offer.next.map { calendar.component(.day, from: $0.date) }, 12)
    }

    func testARestDayMovedHereOnPurposeStaysARestDay() throws {
        let moves = WeekScheduleStore(defaults: UserDefaults(suiteName: "TodayOfferTests-\(UUID().uuidString)")!)
        let store = store()
        XCTAssertTrue(ProgramLibrary.swapScheduledDays(day(5), day(6), store: store, weekPlans: nil, moves: moves))
        let monday = try offer(on: 5, store: store, moves: moves)
        XCTAssertEqual(monday.kind, .chosenRest(reason: nil))
        XCTAssertEqual(monday.start?.dayID, "bb-push")
        XCTAssertEqual(try offer(on: 6, store: store, moves: moves).kind, .workout)
    }

    func testADayOffKeepsItsReason() throws {
        let plans = WeekPlanStore(backing: InMemoryWeekPlanBacking())
        try plans.install(
            WeekPlan(programID: "bodybuilding-starter", weekStart: "2026-01-05", days: [:], daysOff: ["2026-01-07": "Flying"]),
            program: ContentRegistry.shared.snapshot.program(id: "bodybuilding-starter"),
            now: day(5)
        )
        let offer = try offer(on: 7, logged: [("bb-push", 5)], weekPlans: plans)
        XCTAssertEqual(offer.kind, .chosenRest(reason: "Flying"))
        XCTAssertTrue(offer.isRestDay)
        XCTAssertEqual(offer.start?.dayID, "bb-pull", "the day's own workout, if the athlete wants it after all")
        XCTAssertEqual(offer.next?.plan.dayID, "bb-legs")
    }

    func testAProgramWithoutRestDaysOffersEveryDayAsBefore() throws {
        let store = store("practice-week")
        for date in 5...11 {
            let offer = try offer(on: date, store: store)
            XCTAssertEqual(offer.kind, .workout)
            XCTAssertEqual(offer.start, ProgramLibrary.plan(on: day(date), store: store, weekPlans: nil, moves: nil, coach: nil))
        }
    }

    func testRestDaysAreNotPlannedWork() throws {
        let monday = calendar.date(from: DateComponents(year: 2026, month: 1, day: 5))!
        XCTAssertEqual(ProgramLibrary.scheduledDayCount(of: .cardio, inWeekStarting: monday, store: store()), 0)
        XCTAssertEqual(ProgramLibrary.scheduledDayCount(of: .strength, inWeekStarting: monday, store: store()), 3)
        // A ride the program names is planned work.
        XCTAssertEqual(ProgramLibrary.scheduledDayCount(of: .cardio, inWeekStarting: monday, store: store("practice-week")), 1)
        let empty = try XCTUnwrap(ContentRegistry.shared.snapshot.program(id: "practice-waves"))
        XCTAssertEqual(empty.days.filter(empty.isRestDay).map(\.id), ["pw-rest"])
    }
}
