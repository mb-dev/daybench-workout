import XCTest
@testable import WorkoutCore

final class TimeLeftCalloutTests: XCTestCase {
    private func marks(total: Int) -> [Int: String] {
        var spoken: [Int: String] = [:]
        for remaining in 0...total {
            if let text = TimeLeftCallout.text(remaining: remaining, total: total) {
                spoken[remaining] = text
            }
        }
        return spoken
    }

    func testTwoMinuteHoldCallsEveryThirtySecondsThenTen() {
        XCTAssertEqual(marks(total: 120), [
            90: "1 minute 30 left",
            60: "1 minute left",
            30: "30 seconds left",
            10: "10 seconds left",
        ])
    }

    func testShortHoldsKeepOnlyTheirCountIn() {
        XCTAssertEqual(marks(total: 5), [:])
        XCTAssertEqual(marks(total: 19), [:])
    }

    func testMarkIsSkippedWhenItWouldTalkOverTheOpening() {
        XCTAssertEqual(marks(total: 20), [10: "10 seconds left"])
        XCTAssertEqual(marks(total: 30), [10: "10 seconds left"])
        XCTAssertEqual(marks(total: 45), [30: "30 seconds left", 10: "10 seconds left"])
    }

    func testLongBlockThinsOutToFiveMinuteMarks() {
        XCTAssertEqual(marks(total: 1200).keys.sorted(), [10, 30, 60, 90, 120, 150, 180, 210, 240, 270, 300, 600, 900])
        XCTAssertEqual(marks(total: 1200)[150], "2 minutes 30 left")
        XCTAssertEqual(marks(total: 1200)[600], "10 minutes left")
    }

    func testHoldTextSwitchesToMinutesFromOneMinute() {
        XCTAssertEqual(45.holdText, "45s")
        XCTAssertEqual(59.holdText, "59s")
        XCTAssertEqual(60.holdText, "1m")
        XCTAssertEqual(90.holdText, "1m 30s")
        XCTAssertEqual(120.holdText, "2m")
        XCTAssertEqual((-3).holdText, "0s")
        let hold = ExerciseTempo(steps: [.fixed("Hold", seconds: 90)], repetitions: 1)
        XCTAssertEqual(hold.prescriptionText(perSide: true), "hold 1m 30s / side")
        let short = ExerciseTempo(steps: [.fixed("Hold", seconds: 30)], repetitions: 1)
        XCTAssertEqual(short.prescriptionText(perSide: false), "hold 30 s")
    }

    func testFinalCountIsTenForLongStepsAndThreeForShortOnes() {
        XCTAssertEqual(TimeLeftCallout.finalCountSeconds(total: 120), 10)
        XCTAssertEqual(TimeLeftCallout.finalCountSeconds(total: 30), 10)
        XCTAssertEqual(TimeLeftCallout.finalCountSeconds(total: 29), 3)
        XCTAssertEqual(TimeLeftCallout.finalCountSeconds(total: 5), 3)
    }

    func testPassiveHoldSpeaksItsCalloutTwoThirdsIn() throws {
        let exercise = try XCTUnwrap(Catalog.exercise(id: "practice-hold-rear-thigh"))
        let hold = try XCTUnwrap(exercise.tempo?.steps.first { $0.label == "Hold" })
        XCTAssertEqual(hold.callouts, [TempoCallout(afterSeconds: 100, text: "Sink a little more")])

        let drill = Exercise(
            id: "hold", name: "Hold", pattern: "Mobility",
            category: .mobility, cue: "Hold.",
            tempo: ExerciseTempo(
                steps: [.fixed("Hold", seconds: 150, callouts: hold.callouts)],
                repetitions: 1
            )
        )
        var state = TempoRunner.initialState(for: drill)
        _ = TempoRunner.start(&state, exercise: drill)
        var spoken: [Int: String] = [:]
        while state.mode == .running {
            for case .announce(let text, _, _) in TempoRunner.tick(&state, exercise: drill) where Int(text) == nil {
                spoken[state.remainingInStep] = text
            }
        }
        XCTAssertEqual(spoken[50], "Sink a little more")
        XCTAssertEqual(spoken[90], "1 minute 30 left")
        XCTAssertTrue(TempoRunner.isInFinalCount({ var s = TempoRunner.initialState(for: drill); _ = TempoRunner.start(&s, exercise: drill); s.remainingInStep = 10; return s }(), exercise: drill))
    }

    func testTempoHoldAnnouncesTimeLeft() {
        let exercise = Exercise(
            id: "hold", name: "Hold", pattern: "Mobility",
            category: .mobility, cue: "Hold.",
            tempo: ExerciseTempo(steps: [.fixed("Hold", seconds: 60)], repetitions: 1)
        )
        var state = TempoRunner.initialState(for: exercise)
        _ = TempoRunner.start(&state, exercise: exercise)
        var spoken: [String] = []
        while state.mode == .running {
            for case .announce(let text, _, _) in TempoRunner.tick(&state, exercise: exercise) {
                spoken.append(text)
            }
        }
        XCTAssertEqual(spoken, ["30 seconds left", "10 seconds left", "3", "2", "1", "Done"])
    }
}
