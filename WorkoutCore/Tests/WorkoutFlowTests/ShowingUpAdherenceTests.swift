import XCTest
@testable import WorkoutFlow
@testable import WorkoutCore

/// The Progress tab's (and, since task #3, the home-screen widget's)
/// plan-vs-done week strip must never judge a date before the program's
/// own start date — the plan didn't exist yet, so that day is neither
/// "missed" nor "upcoming," just not applicable.
final class ShowingUpAdherenceTests: XCTestCase {
    private var utcCalendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        calendar.firstWeekday = 2
        return calendar
    }

    private func date(year: Int, month: Int, day: Int) -> Date {
        utcCalendar.date(from: DateComponents(year: year, month: month, day: day, hour: 12))!
    }

    /// A Wednesday anchor mid-week (week of Mon Jan 5 – Sun Jan 11 2026):
    /// Mon/Tue are before the program existed, Wed onward are real.
    func testDaysBeforeTheAnchorAreNotApplicableNotMissed() {
        let weekStart = date(year: 2026, month: 1, day: 5) // Monday
        let anchor = date(year: 2026, month: 1, day: 7) // Wednesday
        let days = showingUpDays(for: weekStart, sessions: [], anchorDate: anchor, isRestDay: { _ in false })

        XCTAssertEqual(days[0].state, .beforeStart, "Monday is before the anchor")
        XCTAssertEqual(days[1].state, .beforeStart, "Tuesday is before the anchor")
        XCTAssertNotEqual(days[2].state, .beforeStart, "Wednesday (the anchor itself) is real")
    }

    func testBeforeStartDaysAreExcludedFromTheApplicableDenominator() {
        let weekStart = date(year: 2026, month: 1, day: 5)
        let anchor = date(year: 2026, month: 1, day: 7) // Wednesday — 2 days unjudged
        let days = showingUpDays(for: weekStart, sessions: [], anchorDate: anchor, isRestDay: { _ in false })

        XCTAssertEqual(applicableDayCount(days, isRestDay: { _ in false }), 5, "a week straddling the anchor is judged out of days-since-anchor, not 7")
    }

    /// A later manual start-date edit moves the anchor forward — the judging
    /// window must follow it, not stay pinned to the original start date.
    func testJudgingWindowFollowsAnAnchorMovedLaterByStartDateEdit() {
        let weekStart = date(year: 2026, month: 1, day: 5)
        let originalAnchor = date(year: 2026, month: 1, day: 1)
        let daysBeforeStartDateEdit = showingUpDays(for: weekStart, sessions: [], anchorDate: originalAnchor, isRestDay: { _ in false })
        XCTAssertEqual(applicableDayCount(daysBeforeStartDateEdit, isRestDay: { _ in false }), 7, "the whole week is judgeable under the original, earlier anchor")

        let newAnchor = date(year: 2026, month: 1, day: 8) // Thursday — a start-date edit pushed the start date later
        let daysAfterStartDateEdit = showingUpDays(for: weekStart, sessions: [], anchorDate: newAnchor, isRestDay: { _ in false })
        XCTAssertEqual(applicableDayCount(daysAfterStartDateEdit, isRestDay: { _ in false }), 4, "only Thu-Sun are judgeable once the anchor itself moves later")
        XCTAssertEqual(daysAfterStartDateEdit[0].state, .beforeStart)
        XCTAssertEqual(daysAfterStartDateEdit[2].state, .beforeStart)
    }

    /// The future edge stays exactly as it was — a day after today is
    /// always upcoming, never missed, regardless of the anchor.
    func testDaysAfterTodayStayUpcomingRegardlessOfAnchor() {
        // This test's "today" is real wall-clock `.now`, so pin the week
        // and anchor safely in the past and just assert the shape rather
        // than a specific date — a fully future week (anchor also in the
        // past) must show every day as upcoming except it can't be
        // "today" unless the test happens to run on that date, so assert
        // indirectly: no day in a clearly-future week is ever `.missed`.
        let farFutureWeekStart = Calendar.mondayFirst.date(byAdding: .year, value: 5, to: Date.now.mondayWeekStart())!
        let anchor = date(year: 2020, month: 1, day: 1)
        let days = showingUpDays(for: farFutureWeekStart, sessions: [], anchorDate: anchor, isRestDay: { _ in false })
        XCTAssertTrue(days.allSatisfy { $0.state == .upcoming }, "a week entirely in the future must never show missed days")
    }

    /// Optional walks on rest days are never planned, so never missed.
    func testARestDayWithNothingLoggedIsNotMissed() {
        let weekStart = date(year: 2026, month: 1, day: 5)
        let training: Set<Int> = [2, 4, 6] // Monday, Wednesday, Friday
        let isRestDay = { (day: Date) in !training.contains(Calendar.mondayFirst.component(.weekday, from: day)) }
        let days = showingUpDays(
            for: weekStart, sessions: [], anchorDate: weekStart, now: date(year: 2026, month: 1, day: 20), isRestDay: isRestDay
        )
        XCTAssertEqual(days.map(\.state), [.missed, .rest, .missed, .rest, .missed, .rest, .rest])
        XCTAssertEqual(applicableDayCount(days, isRestDay: isRestDay), 3)
    }
}
