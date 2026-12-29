import XCTest
import WorkoutCore
import WorkoutFlow
@testable import WorkoutApp

final class StatusLineTests: XCTestCase {
    func testNothingIsSaidAboutAWatchNobodyPaired() {
        XCTAssertNil(WatchWorkoutStatus(isPaired: false, state: .failed("x"), freshness: .unavailable))
        XCTAssertNil(WatchWorkoutStatus(isPaired: false, state: .needsPermissions, freshness: .acquiring))
    }

    func testAPairedWatchThatIsNotThereIsOneQuietLine() {
        let status = WatchWorkoutStatus(isPaired: true, state: .failed("Session error 7"), freshness: .unavailable)
        XCTAssertEqual(status?.text, "Watch not connected")
        XCTAssertEqual(status?.canConnect, true)
    }

    func testNothingIsSaidWhileHeartRateArrives() {
        XCTAssertNil(WatchWorkoutStatus(isPaired: true, state: .connected, freshness: .recent))
        XCTAssertEqual(
            WatchWorkoutStatus(isPaired: true, state: .connected, freshness: .delayed)?.text, "Heart rate delayed"
        )
    }

    @MainActor
    func testTheNewestBodyWeightIsShownHoweverTheListIsSorted() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let old = BodyWeightEntry(date: now.addingTimeInterval(-40 * 86_400), weight: LoggedWeight(value: 160, unit: .lbs))
        let new = BodyWeightEntry(date: now, weight: LoggedWeight(value: 152, unit: .lbs))
        for list in [[old, new], [new, old]] {
            let text = ProgressAdminRow.weightText(list, now: now)
            XCTAssertTrue(text.hasSuffix("today"), text)
            XCTAssertFalse(text.contains("160"), text)
        }
        XCTAssertEqual(ProgressAdminRow.weightText([], now: now), "Add body weight")
    }
}
