import XCTest
@testable import WorkoutCore

/// `RollingBestEstimate` — the "best 8 wks" headline (calculating-1rep-
/// max.md): a rolling best of per-session e1RM estimates, honest about
/// decline over a long enough window but never dinged by one off day.
final class RollingBestEstimateTests: XCTestCase {
    private func date(_ dayOffset: Int) -> Date {
        Date(timeIntervalSince1970: TimeInterval(dayOffset * 86_400))
    }

    /// One lazy/deload/technique day in the middle of a run of strong
    /// sessions must not pull the rolling-best line down — it's a rolling
    /// MAX, not an average.
    func testOneLazyDayCannotLowerTheRollingBest() {
        let samples = [
            DatedEstimate(date: date(0), value: 200),
            DatedEstimate(date: date(7), value: 150), // deliberate easy day
            DatedEstimate(date: date(14), value: 205),
        ]
        let rolling = RollingBestEstimate.rollingBest(samples)
        XCTAssertEqual(rolling[1].value, 200, "the easy day still reads the prior peak, not its own low number")
        XCTAssertEqual(rolling[2].value, 205)
    }

    /// A session older than the 8-week window must age out — sustained
    /// decline or a long layoff changes the recent-performance headline.
    func testASessionOlderThanTheWindowAgesOutOfTheRollingBest() {
        let samples = [
            DatedEstimate(date: date(0), value: 220), // a one-time peak
            DatedEstimate(date: date(60), value: 180), // > 56 days later
        ]
        let headlineAtPeak = RollingBestEstimate.headline(samples, asOf: date(0))
        let headlineAfterWindow = RollingBestEstimate.headline(samples, asOf: date(60))

        XCTAssertEqual(headlineAtPeak, 220)
        XCTAssertEqual(headlineAfterWindow, 180, "the day-0 peak is 60 days old — outside the 56-day window, so it can't prop up the headline any more")
    }

    /// A session exactly at the window boundary (56 days back) is still
    /// inclusive; one day further out is excluded.
    func testWindowBoundaryIsInclusiveAt56DaysExclusiveBeyond() {
        let samples = [
            DatedEstimate(date: date(0), value: 300),
            DatedEstimate(date: date(56), value: 100),
            DatedEstimate(date: date(57), value: 100),
        ]
        let rolling = RollingBestEstimate.rollingBest(samples)
        XCTAssertEqual(rolling[1].value, 300, "exactly 56 days back is still in an 8-week window")
        XCTAssertEqual(rolling[2].value, 100, "57 days back has aged out")
    }

    func testEmptyInputProducesNilHeadlineAndEmptyRolling() {
        XCTAssertTrue(RollingBestEstimate.rollingBest([]).isEmpty)
        XCTAssertNil(RollingBestEstimate.headline([]))
    }

    func testHeadlineDefaultsToTheLatestSamplesOwnDateWhenAsOfIsOmitted() {
        let samples = [
            DatedEstimate(date: date(0), value: 150),
            DatedEstimate(date: date(10), value: 175),
        ]
        XCTAssertEqual(RollingBestEstimate.headline(samples), 175)
    }

    func testUnsortedInputIsSortedInternally() {
        let samples = [
            DatedEstimate(date: date(14), value: 205),
            DatedEstimate(date: date(0), value: 200),
            DatedEstimate(date: date(7), value: 150),
        ]
        let rolling = RollingBestEstimate.rollingBest(samples)
        XCTAssertEqual(rolling.map(\.date), [date(0), date(7), date(14)])
        XCTAssertEqual(rolling.map(\.value), [200, 200, 205])
    }
}
