import XCTest
import WorkoutCore
import WorkoutFlow
@testable import WorkoutApp

/// `CardioSessionLog`'s own derived-metric behavior — independent of
/// where the log came from (a `.timed` block walked by `SessionEngine`
/// today, including rows carrying detailed readings.
final class CardioSessionLogTests: XCTestCase {
    func testRunningDistanceDerivesMilesAndAveragePace() throws {
        let log = CardioSessionLog(
            planID: "pw-run",
            workoutName: "Run",
            totalDurationSeconds: 1_800,
            activityKind: .running,
            distanceMeters: 4_828.032
        )

        XCTAssertEqual(log.activityKind, .running)
        XCTAssertEqual(try XCTUnwrap(log.distanceMiles), 3, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(log.averagePaceSecondsPerMile), 600, accuracy: 0.01)
    }

    func testConditioningDurationPrefersStructuredMainPhase() {
        let log = CardioSessionLog(
            planID: "sunday",
            workoutName: "Base Ride",
            totalDurationSeconds: 2_400,
            pausedDurationSeconds: 60,
            mainPhaseDurationSeconds: 1_800
        )

        XCTAssertEqual(log.activeDurationSeconds, 2_340)
        XCTAssertEqual(log.conditioningDurationSeconds, 1_800)
    }

    /// The fallback itself isn't manual-specific — an old watch-era row
    /// with no structured main-phase duration falls back to active time
    /// regardless of source.
    func testConditioningDurationFallsBackToActiveTimeWhenNoStructuredMainPhase() {
        let log = CardioSessionLog(
            planID: "sunday",
            workoutName: "Base Ride",
            totalDurationSeconds: 1_500,
            pausedDurationSeconds: 120,
            mainPhaseDurationSeconds: 0,
            source: .watch
        )

        XCTAssertEqual(log.activeDurationSeconds, 1_380)
        XCTAssertEqual(log.conditioningDurationSeconds, 1_380)
        XCTAssertEqual(log.source, .watch)
    }

    func testZoneDurationsUseLatestCumulativeSnapshot() {
        let log = CardioSessionLog(
            planID: "sunday",
            workoutName: "Base Ride",
            zoneSamples: [
                HeartRateZoneSample(elapsedSeconds: 300, zoneCount: 5, currentZoneIndex: 1, durations: [20, 120, 30, 0, 0]),
                HeartRateZoneSample(elapsedSeconds: 900, zoneCount: 5, currentZoneIndex: 2, durations: [40, 360, 180, 0, 0]),
            ]
        )

        XCTAssertEqual(log.zoneDurationSeconds(zoneNumber: 1), 40)
        XCTAssertEqual(log.zoneTwoDurationSeconds, 360)
        XCTAssertEqual(log.zoneDurationSeconds(zoneNumber: 6), 0)
    }

    func testWattsAtHeartRateAveragesTargetBand() throws {
        let log = CardioSessionLog(
            planID: "sunday",
            workoutName: "Base Ride",
            readings: [
                CardioMetricReading(elapsedSeconds: 60, phaseID: nil, phaseName: nil, resistance: 35, cadence: 82, wattage: 120, heartRate: 126, heartRateZoneIndex: nil),
                CardioMetricReading(elapsedSeconds: 120, phaseID: nil, phaseName: nil, resistance: 37, cadence: 84, wattage: 140, heartRate: 133, heartRateZoneIndex: nil),
                CardioMetricReading(elapsedSeconds: 180, phaseID: nil, phaseName: nil, resistance: 50, cadence: 90, wattage: 220, heartRate: 160, heartRateZoneIndex: nil),
            ]
        )

        let wattsAtTarget = try XCTUnwrap(log.wattsAtHeartRate(130))
        XCTAssertEqual(wattsAtTarget, 130, accuracy: 0.01)
    }

    func testWattsAtHeartRateFallsBackToNearestSamples() throws {
        let log = CardioSessionLog(
            planID: "sunday",
            workoutName: "Base Ride",
            readings: [
                CardioMetricReading(elapsedSeconds: 60, phaseID: nil, phaseName: nil, resistance: 35, cadence: 82, wattage: 115, heartRate: 122, heartRateZoneIndex: nil),
                CardioMetricReading(elapsedSeconds: 120, phaseID: nil, phaseName: nil, resistance: 37, cadence: 84, wattage: 125, heartRate: 138, heartRateZoneIndex: nil),
                CardioMetricReading(elapsedSeconds: 180, phaseID: nil, phaseName: nil, resistance: 50, cadence: 90, wattage: 240, heartRate: 170, heartRateZoneIndex: nil),
            ]
        )

        let wattsAtTarget = try XCTUnwrap(log.wattsAtHeartRate(130))
        XCTAssertEqual(wattsAtTarget, 120, accuracy: 0.01)
    }
}
