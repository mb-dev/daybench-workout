import XCTest
@testable import WorkoutCore

/// `StallDetection.isStalled` — proposal §6's "two consecutive sessions
/// without a logbook beat" early-rotate trigger. Scores are built from
/// `LoggedSetScoring.estimated1RM` (the same Epley-formula number double
/// progression already uses), so a "more reps at the same load" exposure
/// naturally scores higher without any special-casing here.
final class StallDetectionTests: XCTestCase {
    private func date(_ dayOffset: Int) -> Date {
        Date(timeIntervalSince1970: TimeInterval(dayOffset * 86_400))
    }

    private func score(load: Double, reps: Double) -> Double {
        LoggedSetScoring(
            exerciseID: "barbell-back-squat",
            fields: [
                .weight(id: LoggedSetField.totalLoadID, label: "load", value: load, unit: .lbs),
                .number(id: LoggedSetField.repsID, label: "reps", value: reps),
            ]
        ).estimated1RM
    }

    func testFewerThanThreeExposuresIsNeverStalled() {
        let exposures = [
            SlotExposure(date: date(0), progressScore: 100),
            SlotExposure(date: date(7), progressScore: 90),
        ]

        XCTAssertFalse(StallDetection.isStalled(exposures))
    }

    func testTwoConsecutiveNonBeatsAfterAPeakIsStalled() {
        let exposures = [
            SlotExposure(date: date(0), progressScore: 100),
            SlotExposure(date: date(7), progressScore: 95), // below the wave-1 peak
            SlotExposure(date: date(14), progressScore: 98), // still below it
        ]

        XCTAssertTrue(StallDetection.isStalled(exposures))
    }

    func testABeatInTheFinalTwoExposuresIsNotStalled() {
        let exposures = [
            SlotExposure(date: date(0), progressScore: 100),
            SlotExposure(date: date(7), progressScore: 95),
            SlotExposure(date: date(14), progressScore: 105), // beats the prior best of 100
        ]

        XCTAssertFalse(StallDetection.isStalled(exposures))
    }

    func testABeatInTheSecondToLastExposureIsNotStalled() {
        let exposures = [
            SlotExposure(date: date(0), progressScore: 100),
            SlotExposure(date: date(7), progressScore: 110), // beats 100
            SlotExposure(date: date(14), progressScore: 105), // below 110, but the prior exposure still beat its own bar
        ]

        // The last exposure (105) didn't beat the best-so-far (110), so
        // only one of the last two failed to beat — not two in a row.
        XCTAssertFalse(StallDetection.isStalled(exposures))
    }

    func testTieDoesNotCountAsABeat() {
        let exposures = [
            SlotExposure(date: date(0), progressScore: 100),
            SlotExposure(date: date(7), progressScore: 100),
            SlotExposure(date: date(14), progressScore: 100),
        ]

        XCTAssertTrue(StallDetection.isStalled(exposures))
    }

    func testUnsortedInputIsSortedByDateBeforeEvaluating() {
        let exposures = [
            SlotExposure(date: date(14), progressScore: 95),
            SlotExposure(date: date(0), progressScore: 100),
            SlotExposure(date: date(7), progressScore: 90),
        ]

        XCTAssertTrue(StallDetection.isStalled(exposures))
    }

    /// The "more reps at the same load counts as a beat" case, expressed
    /// through the real scoring function rather than hand-picked numbers.
    func testMoreRepsAtTheSameLoadCountsAsABeat() {
        let firstExposureScore = score(load: 135, reps: 5)
        let secondExposureScore = score(load: 135, reps: 5) // same load, same reps: no beat
        let thirdExposureScore = score(load: 135, reps: 7) // same load, more reps: should beat

        XCTAssertGreaterThan(thirdExposureScore, firstExposureScore, "more reps at the same load must score higher")

        let notStalled = StallDetection.isStalled([
            SlotExposure(date: date(0), progressScore: firstExposureScore),
            SlotExposure(date: date(7), progressScore: secondExposureScore),
            SlotExposure(date: date(14), progressScore: thirdExposureScore),
        ])

        XCTAssertFalse(notStalled, "beating the logbook via more reps at the same load should clear the stall")
    }
}
