import XCTest
@testable import WorkoutCore

/// The words and units people read, and the stored values behind them.
final class WordsAndUnitsTests: XCTestCase {
    private let calendar = Calendar.mondayFirst

    private func day(_ day: Int) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 1, day: day, hour: 12))!
    }

    private func store(_ programID: String) -> ProgramProgressStore {
        let store = ProgramProgressStore(backing: InMemoryProgramProgressBacking())
        store.activePlanID = programID
        store.setStartDate(day(5), for: programID)
        return store
    }

    func testPoundsReadAsLbAndAreStoredAsBefore() {
        XCTAssertEqual(WeightUnit.lbs.label, "lb")
        XCTAssertEqual(WeightUnit.lbs.rawValue, "lbs")
        XCTAssertEqual(WeightUnit.kg.label, "kg")
        XCTAssertEqual(WeightUnit.lbs.spokenName, "pounds")
    }

    func testDaysAreNamedFromToday() {
        let friday = day(9)
        XCTAssertEqual(TodayOffer.dayWord(friday, from: friday, calendar: calendar), "today")
        XCTAssertEqual(TodayOffer.dayWord(day(10), from: friday, calendar: calendar), "tomorrow")
        XCTAssertEqual(TodayOffer.dayWord(day(12), from: friday, calendar: calendar), "Monday")
    }

    func testSwappingIsOfferedOnlyWhenOneOfTheDaysHasAWorkout() {
        let starter = store("bodybuilding-starter")
        XCTAssertFalse(ProgramLibrary.swapChangesAnything(day(6), day(8), calendar: calendar, store: starter), "two walks")
        XCTAssertTrue(ProgramLibrary.swapChangesAnything(day(5), day(6), calendar: calendar, store: starter))
    }

    func testAProgramWithoutPhasesSaysHowItMovesOn() {
        XCTAssertEqual(
            ProgramLibrary.steadyText(store: store("bodybuilding-starter")),
            "Same exercises every week. Add weight when every set reaches the top of its range."
        )
    }
}
