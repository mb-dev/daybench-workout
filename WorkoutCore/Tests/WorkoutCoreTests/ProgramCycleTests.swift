import XCTest
@testable import WorkoutCore

/// The calendar lists only what a program defines. A program with rotations,
/// easier weeks or test weeks keeps every one of them, whether its file
/// spells out the cycle or leans on the classic twelve weeks.
final class ProgramCycleTests: XCTestCase {
    private let calendar = Calendar.mondayFirst
    private var monday: Date { calendar.date(from: DateComponents(year: 2026, month: 1, day: 5, hour: 12))! }

    private func store(_ programID: String) -> ProgramProgressStore {
        let store = ProgramProgressStore(backing: InMemoryProgramProgressBacking())
        store.activePlanID = programID
        store.setStartDate(monday, for: programID)
        return store
    }

    private func events(_ store: ProgramProgressStore) -> [ProgramTimelineEvent] {
        ProgramEventsTimeline.upcomingEvents(
            from: monday, anchorDate: ProgramLibrary.anchorDate(store: store),
            structure: ProgramLibrary.periodization(store: store), horizonWeeks: 16, calendar: calendar,
            program: ProgramLibrary.activeProgram(store: store)
        )
    }

    func testTheStarterHasNoEventsAndJustCountsItsWeeks() throws {
        let store = store("bodybuilding-starter")
        XCTAssertFalse(try XCTUnwrap(ProgramLibrary.activeProgram(store: store)).hasCycle)
        XCTAssertTrue(events(store).isEmpty)
        XCTAssertEqual(ProgramLibrary.weekText(on: monday, store: store), "Week 1")
        for week in [5, 11, 23] {
            let day = calendar.date(byAdding: .weekOfYear, value: week, to: monday)!
            XCTAssertEqual(ProgramLibrary.weekText(on: day, store: store), "Week \(week + 1)")
            let plan = ProgramLibrary.plan(on: day, store: store)
            XCTAssertFalse(plan.isTestWeek, "week \(week + 1) is an ordinary week")
        }
    }

    func testAProgramThatDefinesItsCycleKeepsEveryEvent() {
        let store = store("practice-week")
        XCTAssertEqual(ProgramLibrary.periodization(store: store), PeriodizationStructure.classic)
        XCTAssertEqual(ProgramLibrary.weekText(on: monday, store: store), "Week 1 of 12")
        let kinds = events(store).map { event -> String in
            switch event.kind {
            case .deload: "easier"
            case .rotation: "new"
            case .testWeek: "test"
            }
        }
        // Weeks 4, 6, 7, 10, 12, 13 and 16 of the calendar.
        XCTAssertEqual(kinds, ["new", "easier", "new", "new", "test", "new", "new"])
    }

    /// The same program with the cycle left out of its file.
    func testAProgramThatReliesOnTheClassicCycleKeepsIt() throws {
        let declared = try XCTUnwrap(ContentRegistry.shared.snapshot.program(id: "practice-week"))
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/content/definitions/programs/practice-week.json")
        var file = try JSONDecoder().decode(ProgramFile.self, from: Data(contentsOf: url))
        file.periodization = nil
        let silent = try ProgramDefinition(file: file)
        XCTAssertTrue(silent.hasCycle)
        XCTAssertEqual(silent.periodization, declared.periodization)

        // Rotations alone are enough, with no tracked list.
        file.trackedRotations = nil
        XCTAssertEqual(try ProgramDefinition(file: file).periodization, .classic)
    }
}
