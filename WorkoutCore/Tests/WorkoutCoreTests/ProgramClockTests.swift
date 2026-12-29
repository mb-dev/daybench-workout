import XCTest
@testable import WorkoutCore

/// All dates below are UTC/gregorian and fixed — no `Date()` in
/// assertions, since a flaky "today" would make wave-boundary tests
/// non-deterministic. `2026-01-05` is a Monday; day offsets are used
/// throughout to keep the wave/macrocycle arithmetic easy to verify by
/// hand (day 0 = anchor day itself).
final class ProgramClockTests: XCTestCase {
    private var utcCalendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        calendar.firstWeekday = 2
        return calendar
    }

    private var anchor: Date {
        date(year: 2026, month: 1, day: 5) // Monday
    }

    private func date(year: Int, month: Int, day: Int) -> Date {
        utcCalendar.date(from: DateComponents(year: year, month: month, day: day))!
    }

    private func date(daysFromAnchor offset: Int) -> Date {
        utcCalendar.date(byAdding: .day, value: offset, to: anchor)!
    }

    func testDayZeroIsMacrocycleOneWaveOneWeekOne() {
        let clock = ProgramClock(anchorDate: anchor)
        let position = clock.position(on: date(daysFromAnchor: 0), calendar: utcCalendar)

        XCTAssertEqual(position.macrocycle, 1)
        XCTAssertEqual(position.wave, 1)
        XCTAssertEqual(position.weekInWave, 1)
        XCTAssertEqual(position.weekInCycle, 1)
        XCTAssertEqual(position.absoluteWave, 0)
        XCTAssertFalse(position.isTestWeek)
        XCTAssertFalse(position.isMobilityDeloadWeek)
    }

    func testWeekBoundaryStaysInWeekThreeThroughDayTwenty() {
        let clock = ProgramClock(anchorDate: anchor)
        let position = clock.position(on: date(daysFromAnchor: 20), calendar: utcCalendar)

        XCTAssertEqual(position.wave, 1)
        XCTAssertEqual(position.weekInWave, 3)
    }

    func testWeekBoundaryCrossesIntoWaveTwoAtDayTwentyOne() {
        let clock = ProgramClock(anchorDate: anchor)
        let day21 = clock.position(on: date(daysFromAnchor: 21), calendar: utcCalendar)
        let day22 = clock.position(on: date(daysFromAnchor: 22), calendar: utcCalendar)

        for position in [day21, day22] {
            XCTAssertEqual(position.wave, 2)
            XCTAssertEqual(position.weekInWave, 1)
            XCTAssertEqual(position.absoluteWave, 1)
        }
    }

    func testMacrocycleRolloverAtWeekTwelveToThirteen() {
        let clock = ProgramClock(anchorDate: anchor)
        // Day 77 = start of week 12 (0-based week 11); day 84 = start of week 13.
        let weekTwelve = clock.position(on: date(daysFromAnchor: 77), calendar: utcCalendar)
        let weekThirteen = clock.position(on: date(daysFromAnchor: 84), calendar: utcCalendar)

        XCTAssertEqual(weekTwelve.macrocycle, 1)
        XCTAssertEqual(weekTwelve.weekInCycle, 12)
        XCTAssertEqual(weekTwelve.wave, 4)
        XCTAssertEqual(weekTwelve.weekInWave, 3)
        XCTAssertEqual(weekTwelve.absoluteWave, 3)
        XCTAssertTrue(weekTwelve.isTestWeek)

        XCTAssertEqual(weekThirteen.macrocycle, 2)
        XCTAssertEqual(weekThirteen.weekInCycle, 1)
        XCTAssertEqual(weekThirteen.wave, 1)
        XCTAssertEqual(weekThirteen.weekInWave, 1)
        XCTAssertEqual(weekThirteen.absoluteWave, 4)
        XCTAssertFalse(weekThirteen.isTestWeek)
    }

    func testIsTestWeekOnlyTrueOnWeekTwelveOfEachCycle() {
        let clock = ProgramClock(anchorDate: anchor)

        for week in 1...12 {
            let position = clock.position(on: date(daysFromAnchor: (week - 1) * 7), calendar: utcCalendar)
            XCTAssertEqual(position.isTestWeek, week == 12, "week \(week) isTestWeek")
        }
    }

    func testMobilityDeloadWeeksAreSixAndTwelve() {
        let clock = ProgramClock(anchorDate: anchor)

        for week in 1...12 {
            let position = clock.position(on: date(daysFromAnchor: (week - 1) * 7), calendar: utcCalendar)
            XCTAssertEqual(position.isMobilityDeloadWeek, week == 6 || week == 12, "week \(week) isMobilityDeloadWeek")
        }
    }

    func testDateBeforeAnchorClampsToWeekOne() {
        let clock = ProgramClock(anchorDate: anchor)
        let dayBefore = clock.position(on: date(daysFromAnchor: -1), calendar: utcCalendar)
        let farBefore = clock.position(on: date(daysFromAnchor: -400), calendar: utcCalendar)

        for position in [dayBefore, farBefore] {
            XCTAssertEqual(position.macrocycle, 1)
            XCTAssertEqual(position.wave, 1)
            XCTAssertEqual(position.weekInWave, 1)
            XCTAssertEqual(position.absoluteWave, 0)
        }
    }

    /// Program weeks are calendar weeks: a mid-week anchor still starts
    /// in week 1, and the following Monday starts week 2.
    func testMidWeekAnchorAdvancesAtTheNextMondayBoundary() {
        let wednesdayAnchor = date(year: 2026, month: 1, day: 7) // Wednesday
        let clock = ProgramClock(anchorDate: wednesdayAnchor)

        let sameDay = clock.position(
            on: utcCalendar.date(byAdding: .day, value: 0, to: wednesdayAnchor)!,
            calendar: utcCalendar
        )
        let sunday = clock.position(
            on: date(year: 2026, month: 1, day: 11),
            calendar: utcCalendar
        )
        let monday = clock.position(on: date(year: 2026, month: 1, day: 12), calendar: utcCalendar)
        let oneWeekLater = clock.position(on: date(year: 2026, month: 1, day: 14), calendar: utcCalendar)

        XCTAssertEqual(sameDay.weekInWave, 1)
        XCTAssertEqual(sunday.weekInWave, 1, "still inside the anchor's calendar week")
        XCTAssertEqual(monday.weekInWave, 2, "the next Monday starts calendar week 2")
        XCTAssertEqual(oneWeekLater.weekInWave, 2, "the rest of that calendar week remains week 2")
    }
}
