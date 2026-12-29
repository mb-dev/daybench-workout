import XCTest
@testable import WorkoutCore

final class AthleteStoreTests: XCTestCase {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        return calendar
    }

    private func day(_ month: Int, _ day: Int) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: month, day: day))!
    }

    private func file(updated: String = "2026-03-01T10:00:00Z", gym: String? = "garage", _ programs: [(String, String)]) -> AthleteFile {
        AthleteFile(updatedAt: updated, units: .lbs, usualGym: gym,
                    programs: programs.map { AthleteFile.Entry(program: $0.0, startDate: $0.1) })
    }

    private func programStore() -> ProgramProgressStore {
        ProgramProgressStore(backing: InMemoryProgramProgressBacking())
    }

    private func apply(_ store: AthleteStore, _ programs: ProgramProgressStore, on date: Date, installed: Set<String> = ["one", "two"]) -> Bool {
        store.apply(to: programs, on: date, calendar: calendar, isInstalled: installed.contains)
    }

    func testTheNewestProgramThatHasStartedRunsAndALaterOneWaits() {
        let store = AthleteStore()
        let programs = programStore()
        store.adopt(file([("two", "2026-05-04"), ("one", "2026-03-02")]), programStore: programs, calendar: calendar)

        XCTAssertFalse(apply(store, programs, on: day(3, 1)))
        XCTAssertNil(programs.activePlanID)
        XCTAssertTrue(apply(store, programs, on: day(3, 10)))
        XCTAssertEqual(programs.activePlanID, "one")
        XCTAssertEqual(programs.startDate(for: "one"), day(3, 2))
        XCTAssertEqual(store.upcoming(on: day(3, 10), calendar: calendar)?.program, "two")

        XCTAssertTrue(apply(store, programs, on: day(5, 4)))
        XCTAssertEqual(programs.activePlanID, "two")
        XCTAssertNil(store.upcoming(on: day(5, 4), calendar: calendar))
    }

    func testAProgramChosenOnThePhoneAfterwardsStays() {
        let store = AthleteStore()
        let programs = programStore()
        store.adopt(file([("one", "2026-03-02")]), programStore: programs, calendar: calendar)
        XCTAssertTrue(apply(store, programs, on: day(3, 10)))
        programs.activePlanID = "two"

        XCTAssertFalse(apply(store, programs, on: day(3, 11)))
        XCTAssertEqual(programs.activePlanID, "two")
    }

    func testAProgramNotYetHereIsNotSwitchedTo() {
        let store = AthleteStore()
        let programs = programStore()
        programs.activePlanID = "two"
        store.adopt(file([("one", "2026-03-02")]), programStore: programs, calendar: calendar)

        XCTAssertFalse(apply(store, programs, on: day(3, 10), installed: []))
        XCTAssertEqual(programs.activePlanID, "two")
        XCTAssertTrue(apply(store, programs, on: day(3, 10)))
        XCTAssertEqual(programs.activePlanID, "one")
    }

    func testTheFirstFileKeepsThePhonesStartDatesAndChosenGym() {
        let store = AthleteStore()
        let programs = programStore()
        programs.setStartDate(day(3, 9), for: "one")
        store.setUsualGym(id: "hotel", at: day(1, 1))

        store.adopt(file([("one", "2026-03-02")]), programStore: programs, calendar: calendar)

        XCTAssertEqual(programs.startDate(for: "one"), day(3, 9))
        XCTAssertEqual(store.state.file.programs, [AthleteFile.Entry(program: "one", startDate: "2026-03-09")])
        XCTAssertEqual(store.usualGymID, "hotel")
        XCTAssertTrue(store.state.unsent)
    }

    func testAUnitChosenOnThePhoneIsKeptAndSent() {
        let store = AthleteStore()
        let programs = programStore()
        store.setUnits(.kg, at: day(1, 1))
        XCTAssertEqual(store.state.file.units, .kg)
        XCTAssertTrue(store.state.unsent)

        store.adopt(file([("one", "2026-03-02")]), programStore: programs, calendar: calendar)
        XCTAssertEqual(store.state.file.units, .kg)
        XCTAssertTrue(store.state.unsent)

        store.accepted(store.state.file)
        store.setUnits(.kg, at: day(4, 1))
        XCTAssertFalse(store.state.unsent, "the same unit again is no change")
    }

    func testLaterEditsOnEitherSideWin() {
        let store = AthleteStore()
        let programs = programStore()
        store.adopt(file([("one", "2026-03-02")]), programStore: programs, calendar: calendar)
        XCTAssertTrue(apply(store, programs, on: day(3, 10)))

        store.adopt(file(updated: "2026-03-05T10:00:00Z", gym: "hotel", [("one", "2026-03-16")]), programStore: programs, calendar: calendar)
        XCTAssertEqual(programs.startDate(for: "one"), day(3, 16))
        XCTAssertEqual(store.usualGymID, "hotel")

        store.setUsualGym(id: "garage", at: day(4, 1))
        store.adopt(file(updated: "2026-03-06T10:00:00Z", gym: "hotel", []), programStore: programs, calendar: calendar)
        XCTAssertEqual(store.usualGymID, "garage")
        XCTAssertTrue(store.state.unsent)
        store.accepted(store.state.file)
        XCTAssertFalse(store.state.unsent)
    }

    func testAStartDateMovedOnThePhoneIsSent() {
        let store = AthleteStore()
        let programs = programStore()
        store.adopt(file([("one", "2026-03-02")]), programStore: programs, calendar: calendar)
        XCTAssertTrue(apply(store, programs, on: day(3, 10)))
        programs.setStartDate(day(3, 9), for: "one")

        store.noteStartDates(of: programs, at: day(3, 10), calendar: calendar)

        XCTAssertEqual(store.state.file.programs.first?.startDate, "2026-03-09")
        XCTAssertTrue(store.state.unsent)
        XCTAssertFalse(apply(store, programs, on: day(3, 10)))
    }

    func testTheFileReadsWithoutItsOptionalParts() throws {
        let file = try JSONDecoder().decode(AthleteFile.self, from: Data(#"{"schema_version":1,"kind":"athlete"}"#.utf8))
        XCTAssertEqual(file.programs, [])
        XCTAssertEqual(file.edited, .distantPast)
    }
}
