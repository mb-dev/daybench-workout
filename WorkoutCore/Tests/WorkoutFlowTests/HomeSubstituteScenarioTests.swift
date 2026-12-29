import XCTest
import WorkoutCore
@testable import WorkoutFlow

/// The home-day substitute end to end through the real engine: planned for
/// a date, offered, run, logged, counted. The schedule is a goal and the
/// override is a plan; only the logged session moves the week.
@MainActor
final class HomeSubstituteScenarioTests: XCTestCase {
    private let programID = "practice-visits"

    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        calendar.firstWeekday = 2
        return calendar
    }

    private func date(_ day: Int, hour: Int = 9) throws -> Date {
        try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 9, day: day, hour: hour)))
    }

    private func driver(today day: Int) throws -> ScenarioDriver {
        ScenarioDriver(anchorDate: try date(14, hour: 0), today: try date(day), calendar: calendar, programID: programID)
    }

    private func offer(_ driver: ScenarioDriver) throws -> VisitOffer {
        try XCTUnwrap(ProgramLibrary.visitOffer(
            on: driver.clock.now(), ledger: TrainingLog(sessions: driver.fetchSessions(), calendar: calendar).ledger,
            calendar: calendar, store: driver.programStore
        ))
    }

    private func run(_ dayID: String, in driver: ScenarioDriver) throws {
        let plan = try XCTUnwrap(ProgramLibrary.plan(
            dayID: dayID, on: driver.clock.now(), calendar: calendar,
            store: driver.programStore, weekPlans: nil, overrides: driver.dayOverrides
        ))
        XCTAssertTrue(driver.engine.start(plan: plan), dayID)
        driveCurrentWorkoutToCompletion(driver)
        XCTAssertEqual(driver.currentSession().phase, .complete, dayID)
        driver.reset()
    }

    /// Monday's priority session, logged.
    private func logMonday(_ driver: ScenarioDriver) throws {
        driver.setClock(to: try date(14))
        try run("monday", in: driver)
    }

    func testRunningTheOfferedSubstituteRecordsWhatItStoodInForAndTheEdition() throws {
        let driver = try driver(today: 14)
        try logMonday(driver)
        driver.setClock(to: try date(16))
        let offer = try offer(driver)
        XCTAssertEqual(offer.offeredDayID, "home-bonus-c")
        try run(offer.offeredDayID, in: driver)

        let session = try XCTUnwrap(driver.fetchSessions().first { $0.planID == "home-bonus-c" })
        XCTAssertTrue(session.isComplete)
        XCTAssertEqual(session.planID, "home-bonus-c", "the day actually run")
        XCTAssertEqual(session.standsInForDayID, "wednesday")
        XCTAssertEqual(session.programVersion, "1.1")

        let export = SessionExport.make(session: session, targets: [])
        XCTAssertEqual(export.dayID, "home-bonus-c")
        XCTAssertEqual(export.standsInForDayID, "wednesday")
        XCTAssertEqual(export.programVersion, "1.1")
        let decoded = try ExportCoding.decode(SessionExport.self, from: ExportCoding.encode(export))
        XCTAssertEqual(decoded.standsInForDayID, "wednesday", "survives the published bytes")

        let ordinary = try XCTUnwrap(driver.fetchSessions().first { $0.planID == "monday" })
        XCTAssertNil(SessionExport.make(session: ordinary, targets: []).standsInForDayID)
    }

    func testALoggedSubstituteMovesTheVisitOrderAndTheWeekCountsButAPlanAloneDoesNot() throws {
        // Plan only: Monday logged, Wednesday's date passes with nothing done.
        let planned = try driver(today: 14)
        try logMonday(planned)
        planned.setClock(to: try date(18))
        XCTAssertEqual(try offer(planned).offeredDayID, "wednesday", "an unused override counts for nothing")
        XCTAssertEqual(TrainingLog(sessions: planned.fetchSessions(), calendar: calendar).trainedDayCount(inWeekOf: try date(18)), 1)

        // Logged: the same week with the substitute actually run on the 16th.
        let done = try driver(today: 14)
        try logMonday(done)
        done.setClock(to: try date(16))
        try run("home-bonus-c", in: done)
        done.setClock(to: try date(18))
        let offer = try offer(done)
        XCTAssertEqual(offer.offeredDayID, "friday", "bonus C is done, so Friday is next")
        XCTAssertEqual(offer.choices.filter(\.isDoneThisWeek).map(\.dayID), ["monday", "wednesday"])
        let log = TrainingLog(sessions: done.fetchSessions(), calendar: calendar)
        XCTAssertEqual(log.trainedDayCount(inWeekOf: try date(18), category: .strength), 2, "this week's strength count")
        XCTAssertEqual(log.workouts(inWeekOf: try date(18)).count, 2)
    }

    func testTheOriginalSessionStillRunsThatDayAndCountsAsItself() throws {
        let driver = try driver(today: 14)
        try logMonday(driver)
        driver.setClock(to: try date(16))
        try run("wednesday", in: driver)

        let session = try XCTUnwrap(driver.fetchSessions().first { $0.planID == "wednesday" })
        XCTAssertNil(session.standsInForDayID)
        driver.setClock(to: try date(18))
        XCTAssertEqual(try offer(driver).choices.filter(\.isDoneThisWeek).map(\.dayID), ["monday", "wednesday"])
    }

    func testTheSubstituteKeepsItsOwnLogbookAndNoGymExerciseIsLoggedInIt() throws {
        let driver = try driver(today: 16)
        try run("home-bonus-c", in: driver)
        let logged = Set(driver.fetchLoggedSets().map(\.exerciseID))
        let wednesdayGym: Set = ["pull-up", "keiser-standing-shoulder-press", "bb-leg-press", "bb-lying-leg-curl", "dip"]
        XCTAssertTrue(logged.isDisjoint(with: wednesdayGym), "home sets never land in a gym logbook: \(logged)")
        XCTAssertTrue(logged.contains("home-db-shoulder-press"))
        XCTAssertTrue(logged.contains("ring-pullup-feet-assisted"))
    }
}
