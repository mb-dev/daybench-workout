import HealthKit
@testable import WorkoutApp
import WorkoutFlow
import XCTest

/// The parts of the HealthKit reader that need no Health database.
final class HealthKitDailySourceTests: XCTestCase {
    func testALockedPhoneIsTryLaterAndNotAnyOtherFailure() {
        XCTAssertEqual(HealthKitDailySource.readError(from: HKError(.errorDatabaseInaccessible)), .locked)
        XCTAssertNotEqual(HealthKitDailySource.readError(from: HKError(.errorAuthorizationNotDetermined)), .locked)
        XCTAssertNotEqual(HealthKitDailySource.readError(from: URLError(.unknown)), .locked)
    }

    /// Asking Health to add up an average type, or to convert to a unit of
    /// another kind, raises an exception that ends the app.
    func testEveryMetricIsReadInAUnitAndWayItsTypeAllows() throws {
        for metric in HealthDailyMetric.allCases where metric != .sleep {
            let quantity = try XCTUnwrap(HealthKitDailySource.quantity(of: metric), metric.rawValue)
            let type = HKQuantityType(quantity.identifier)
            XCTAssertTrue(type.is(compatibleWith: quantity.unit), metric.rawValue)
            XCTAssertEqual(type.aggregationStyle == .cumulative, quantity.isTotal, metric.rawValue)
        }
        XCTAssertNil(HealthKitDailySource.quantity(of: .sleep))
    }
}
