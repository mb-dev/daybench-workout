import XCTest
@testable import WorkoutCore

/// Moving sessions between dates of one week: the athlete's own swap and
/// the coach's `schedule` in the week plan. Both only change what a date
/// offers.
final class WeekScheduleTests: XCTestCase {
    private let calendar = Calendar.mondayFirst
    private let programID = "practice-visits"
    private var suiteName = ""
    private var moves: WeekScheduleStore!
    private var store: ProgramProgressStore!
    private var weekPlans: WeekPlanStore!

    private func date(_ day: Int) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: 12))!
    }

    override func setUp() {
        super.setUp()
        suiteName = "WeekScheduleTests-\(UUID().uuidString)"
        moves = WeekScheduleStore(defaults: UserDefaults(suiteName: suiteName)!)
        store = ProgramProgressStore(backing: InMemoryProgramProgressBacking())
        store.activePlanID = programID
        store.setStartDate(date(14), for: programID)
        weekPlans = WeekPlanStore(backing: InMemoryWeekPlanBacking())
    }

    override func tearDown() {
        UserDefaults().removePersistentDomain(forName: suiteName)
        super.tearDown()
    }

    private func dayID(_ day: Int) -> String? {
        ProgramLibrary.scheduledDay(on: date(day), store: store, weekPlans: weekPlans, moves: moves)?.id
    }

    private var program: ProgramDefinition? {
        ContentRegistry.shared.snapshot.program(id: programID)
    }

    func testSwappingTodayWithFridayTradesTheTwoSessionsAndNothingElse() {
        // Dec 14 is a Monday; Dec 17 Thursday (mobility), Dec 18 Friday (strength).
        XCTAssertEqual((14...20).map(dayID), ["monday", "tuesday", "wednesday", "thursday", "friday", "saturday", "sunday"])
        XCTAssertTrue(ProgramLibrary.swapScheduledDays(date(17), date(18), store: store, weekPlans: weekPlans, moves: moves))
        XCTAssertEqual((14...20).map(dayID), ["monday", "tuesday", "wednesday", "friday", "thursday", "saturday", "sunday"])
        // The plan a date resolves to follows the move.
        XCTAssertEqual(ProgramLibrary.plan(on: date(17), store: store, weekPlans: weekPlans, moves: moves).dayID, "friday")
        XCTAssertEqual(ProgramLibrary.plan(on: date(18), store: store, weekPlans: weekPlans, moves: moves).dayID, "thursday")
        // The following week is untouched.
        XCTAssertEqual(dayID(24), "thursday")
        XCTAssertEqual(dayID(25), "friday")
    }

    func testSwappingBackRestoresTheProgramsWeek() {
        ProgramLibrary.swapScheduledDays(date(17), date(18), store: store, weekPlans: weekPlans, moves: moves)
        ProgramLibrary.swapScheduledDays(date(17), date(18), store: store, weekPlans: weekPlans, moves: moves)
        XCTAssertEqual((14...20).map(dayID), ["monday", "tuesday", "wednesday", "thursday", "friday", "saturday", "sunday"])
        XCTAssertNil(moves.dayID(for: programID, dateKey: "2026-12-17"), "a move back to the default is cleared, not stored")
    }

    func testOnlyTwoDifferentDatesOfOneWeekCanSwap() {
        XCTAssertFalse(ProgramLibrary.swapScheduledDays(date(17), date(17), store: store, weekPlans: weekPlans, moves: moves))
        XCTAssertFalse(ProgramLibrary.swapScheduledDays(date(17), date(22), store: store, weekPlans: weekPlans, moves: moves))
        XCTAssertEqual(dayID(17), "thursday")
        XCTAssertEqual(dayID(22), "tuesday")
    }

    func testAMovedStrengthDayIsOfferedByVisitOrder() throws {
        ProgramLibrary.swapScheduledDays(date(17), date(18), store: store, weekPlans: weekPlans, moves: moves)
        let ledger = ExposureLedger(sessions: [])
        // Thursday now holds a strength day, so the visit-order rule makes
        // the offer; with nothing logged this week that is the priority day.
        let thursday = try XCTUnwrap(ProgramLibrary.visitOffer(
            on: date(17), ledger: ledger, store: store, weekPlans: weekPlans, moves: moves
        ))
        XCTAssertEqual(thursday.offeredDayID, "monday")
        // Friday now holds mobility: no visit offer, the day itself.
        XCTAssertNil(ProgramLibrary.visitOffer(on: date(18), ledger: ledger, store: store, weekPlans: weekPlans, moves: moves))
        XCTAssertEqual(
            ProgramLibrary.offeredDay(on: date(18), ledger: ledger, store: store, weekPlans: weekPlans, moves: moves)?.id,
            "thursday"
        )
    }

    func testCoachScheduleMovesSessionsForItsOwnWeekOnly() throws {
        let plan = WeekPlan(
            programID: programID, weekStart: "2026-12-14", days: [:],
            schedule: ["2026-12-17": "friday", "2026-12-18": "thursday"]
        )
        try plan.validate(against: program)
        try weekPlans.install(plan, program: program, now: date(17))
        XCTAssertEqual(dayID(17), "friday")
        XCTAssertEqual(dayID(18), "thursday")
        XCTAssertEqual(dayID(24), "thursday", "a moved session never carries into the next week")
    }

    func testCoachScheduleCanBeAddedAfterTheWeekHasBegun() throws {
        let first = WeekPlan(
            programID: programID, weekStart: "2026-12-14",
            days: ["friday": .init(slots: ["pv-ab-hinge": .init(reps: "8-10")])]
        )
        try weekPlans.install(first, program: program, now: date(15))
        var revised = first
        revised.schedule = ["2026-12-17": "friday", "2026-12-18": "thursday"]
        XCTAssertTrue(try weekPlans.install(revised, program: program, now: date(17)))
        XCTAssertEqual(dayID(17), "friday")
    }

    func testTheAthletesOwnMoveWinsOverTheCoachs() throws {
        try weekPlans.install(
            WeekPlan(programID: programID, weekStart: "2026-12-14", days: [:], schedule: ["2026-12-17": "friday", "2026-12-18": "thursday"]),
            program: program, now: date(17)
        )
        // Swapping back by hand restores Thursday on Thursday.
        ProgramLibrary.swapScheduledDays(date(17), date(18), store: store, weekPlans: weekPlans, moves: moves)
        XCTAssertEqual(dayID(17), "thursday")
        XCTAssertEqual(dayID(18), "friday")
    }

    func testScheduleValidation() {
        func error(_ schedule: [String: String]) -> WeekPlan.ValidationError? {
            do {
                try WeekPlan(programID: programID, weekStart: "2026-12-14", days: [:], schedule: schedule).validate(against: program)
                return nil
            } catch { return error as? WeekPlan.ValidationError }
        }
        XCTAssertNil(error(["2026-12-17": "friday"]))
        XCTAssertEqual(error(["2026-12-22": "friday"]), .scheduleDateOutsideWeek("2026-12-22"))
        XCTAssertEqual(error(["thursday": "friday"]), .scheduleDateOutsideWeek("thursday"))
        XCTAssertEqual(error(["2026-12-17": "nope"]), .scheduleDayNotInWeeklySchedule(date: "2026-12-17", day: "nope"))
        XCTAssertEqual(
            error(["2026-12-17": "break-hold"]),
            .scheduleDayNotInWeeklySchedule(date: "2026-12-17", day: "break-hold")
        )
    }

    func testScheduleDecodesFromHandWrittenJSON() throws {
        let json = #"{"kind":"week-plan","schemaVersion":1,"programID":"practice-visits","weekStart":"2026-12-14","schedule":{"2026-12-17":"friday","2026-12-18":"thursday"}}"#
        let plan = try JSONDecoder().decode(WeekPlan.self, from: Data(json.utf8))
        XCTAssertEqual(plan.schedule, ["2026-12-17": "friday", "2026-12-18": "thursday"])
        try plan.validate(against: program)
    }
}
