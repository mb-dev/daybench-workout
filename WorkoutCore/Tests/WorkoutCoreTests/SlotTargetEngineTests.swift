import XCTest
@testable import WorkoutCore

/// `SlotTargetEngine` — the computed-target engine behind task #15's
/// session redesign. Covers: double-progression steps within a rep
/// range, range rollover (top of range -> add load, drop to bottom),
/// assistance inversion (less assistance is progress), first-exposure
/// fallbacks, bodyweight-only ranged slots, direct-effort carry/hold
/// units, and lower-is-better measurement judging.
final class SlotTargetEngineTests: XCTestCase {
    private func date(_ dayOffset: Int) -> Date {
        Date(timeIntervalSince1970: TimeInterval(dayOffset * 86_400))
    }

    // MARK: - Double progression within the range

    func testBeatsLastExposureByOneEffortStepWithinRange() {
        let input = SlotProgressionInput(
            kind: .rangedEffort(6...10),
            hasLoad: true,
            loadStep: 5,
            effortStep: 1,
            history: [SlotExposureRecord(date: date(0), loadValue: 50, effortValue: 8)]
        )

        let target = SlotTargetEngine.target(for: input)

        XCTAssertEqual(target.loadValue, 50, "load holds while still inside the rep range")
        XCTAssertEqual(target.effortValue, 9, "target beats last exposure's reps by one step")
        XCTAssertEqual(target.source, .doubleProgression)
        XCTAssertEqual(SlotTargetEngine.displayText(for: target, input: input), "beat 50×9")
    }

    func testEffortStepNeverOvershootsTheTopOfTheRange() {
        let input = SlotProgressionInput(
            kind: .rangedEffort(6...10),
            hasLoad: true,
            loadStep: 5,
            effortStep: 1,
            history: [SlotExposureRecord(date: date(0), loadValue: 50, effortValue: 9)]
        )

        let target = SlotTargetEngine.target(for: input)

        // 9 + 1 = 10, exactly the range top — this is still "within range"
        // progress (10 < 10 is false, so the check below matters: the
        // engine should never propose 11).
        XCTAssertEqual(target.effortValue, 10)
        XCTAssertEqual(target.loadValue, 50)
    }

    // MARK: - Range rollover: top of range -> add load, reset to bottom

    func testTopOfRangeAddsALoadStepAndDropsEffortToTheBottom() {
        let input = SlotProgressionInput(
            kind: .rangedEffort(6...10),
            hasLoad: true,
            loadStep: 5,
            effortStep: 1,
            history: [SlotExposureRecord(date: date(0), loadValue: 115, effortValue: 10)]
        )

        let target = SlotTargetEngine.target(for: input)

        XCTAssertEqual(target.loadValue, 120, "load bumps by one field step")
        XCTAssertEqual(target.effortValue, 6, "effort resets to the bottom of the range")
        XCTAssertEqual(SlotTargetEngine.displayText(for: target, input: input), "beat 120×6")
    }

    func testTopOfRangeAdvancesToTheNextSelectableMachineLoad() {
        let input = SlotProgressionInput(
            kind: .rangedEffort(6...8),
            hasLoad: true,
            loadOptions: [30, 35, 50, 55, 70],
            history: [SlotExposureRecord(date: date(0), loadValue: 35, effortValue: 8)]
        )

        let target = SlotTargetEngine.target(for: input)

        XCTAssertEqual(target.loadValue, 50)
        XCTAssertEqual(target.effortValue, 6)
    }

    func testMaxedMachineStackHoldsTopLoadAndReps() {
        let input = SlotProgressionInput(
            kind: .rangedEffort(6...8),
            hasLoad: true,
            loadOptions: [170, 175, 190, 195],
            history: [SlotExposureRecord(date: date(0), loadValue: 195, effortValue: 8)]
        )

        let target = SlotTargetEngine.target(for: input)

        XCTAssertEqual(target.loadValue, 195)
        XCTAssertEqual(target.effortValue, 8, "the engine must not reset reps when no heavier setting exists")
    }

    // MARK: - Bodyweight ranged slot (no load input at all)

    func testBodyweightRangedSlotHasNoLoadPillAndHoldsAtTheTopWhenMaxed() {
        let midRange = SlotProgressionInput(
            kind: .rangedEffort(8...12),
            hasLoad: false,
            effortStep: 1,
            history: [SlotExposureRecord(date: date(0), loadValue: nil, effortValue: 11)]
        )
        let midTarget = SlotTargetEngine.target(for: midRange)
        XCTAssertNil(midTarget.loadValue)
        XCTAssertEqual(midTarget.effortValue, 12)
        XCTAssertEqual(SlotTargetEngine.displayText(for: midTarget, input: midRange), "12 reps")

        let maxed = SlotProgressionInput(
            kind: .rangedEffort(8...12),
            hasLoad: false,
            effortStep: 1,
            history: [SlotExposureRecord(date: date(0), loadValue: nil, effortValue: 12)]
        )
        let maxedTarget = SlotTargetEngine.target(for: maxed)

        // No load to progress — the engine can't invent a load pill, so
        // it holds at the top of the range rather than crashing/guessing.
        XCTAssertNil(maxedTarget.loadValue)
        XCTAssertEqual(maxedTarget.effortValue, 12)
    }

    // MARK: - Assistance inversion (less assistance = more progress)

    func testAssistanceProgressesByRemovingAssistanceAtTheTopOfRange() {
        let input = SlotProgressionInput(
            kind: .rangedEffort(6...10),
            loadDirection: .lessIsProgress,
            hasLoad: true,
            loadStep: 5,
            effortStep: 1,
            minimumLoad: 0,
            bodyWeight: 155,
            loadUnitLabel: "lb",
            history: [SlotExposureRecord(date: date(0), loadValue: 30, effortValue: 10)]
        )

        let target = SlotTargetEngine.target(for: input)

        XCTAssertEqual(target.loadValue, 25, "assistance goes down (harder), not up, at rollover")
        XCTAssertEqual(target.effortValue, 6)
        XCTAssertEqual(SlotTargetEngine.displayText(for: target, input: input), "assist 25 lb × 6 reps")
    }

    func testAssistanceLoadNeverGoesBelowTheFloor() {
        let input = SlotProgressionInput(
            kind: .rangedEffort(6...10),
            loadDirection: .lessIsProgress,
            hasLoad: true,
            loadStep: 5,
            effortStep: 1,
            minimumLoad: 0,
            history: [SlotExposureRecord(date: date(0), loadValue: 2, effortValue: 10)]
        )

        let target = SlotTargetEngine.target(for: input)

        XCTAssertEqual(target.loadValue, 0, "clamped at the floor instead of going negative")
    }

    func testAssistanceJudgmentInvertsSoLessAssistanceBeatsTheTarget() {
        // Lower assistance is the win: logging 25 lb of assist against a
        // 30 lb target is a "beat", not a "missed".
        XCTAssertEqual(SlotJudgment.beat, SlotTargetEngine.judge(loggedValue: 25, targetValue: 30, higherIsBetter: false))
        XCTAssertEqual(SlotJudgment.missed, SlotTargetEngine.judge(loggedValue: 35, targetValue: 30, higherIsBetter: false))
        XCTAssertEqual(SlotJudgment.matched, SlotTargetEngine.judge(loggedValue: 30, targetValue: 30, higherIsBetter: false))
    }

    // MARK: - Long gaps preserve progression

    func testWithoutAnAsOfDateALongGapStillProgressesNormally() {
        let input = SlotProgressionInput(
            kind: .rangedEffort(6...10),
            hasLoad: true,
            loadStep: 5,
            history: [SlotExposureRecord(date: date(-365), loadValue: 115, effortValue: 8)]
        )

        let target = SlotTargetEngine.target(for: input)

        XCTAssertEqual(target.loadValue, 115)
        XCTAssertEqual(target.effortValue, 9)
        XCTAssertEqual(target.source, .doubleProgression)
    }

    func testWithoutAnAsOfDateALongGapStillProgressesAssistanceNormally() {
        let input = SlotProgressionInput(
            kind: .rangedEffort(6...10),
            loadDirection: .lessIsProgress,
            hasLoad: true,
            loadStep: 5,
            history: [SlotExposureRecord(date: date(-365), loadValue: 20, effortValue: 10)]
        )

        let target = SlotTargetEngine.target(for: input)

        XCTAssertEqual(target.loadValue, 15)
        XCTAssertEqual(target.effortValue, 6)
        XCTAssertEqual(target.source, .doubleProgression)
    }

    // MARK: - Set below the range bottom

    func testLastSetBelowTheRangeBottomClampsUpToTheBottomAtTheHeldLoad() {
        let input = SlotProgressionInput(
            kind: .rangedEffort(8...10),
            hasLoad: true,
            loadStep: 5,
            history: [SlotExposureRecord(date: date(0), loadValue: 135, effortValue: 5)]
        )
        let target = SlotTargetEngine.target(for: input)
        XCTAssertEqual(target.loadValue, 135)
        XCTAssertEqual(target.effortValue, 8)
    }

    // MARK: - Layoff

    private var utc: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }

    private func layoffInput(
        kind: SlotProgressionKind = .rangedEffort(6...10),
        loadOptions: [Double]? = nil,
        lastEffort: Double = 10,
        daysAway: Int?
    ) -> SlotProgressionInput {
        SlotProgressionInput(
            kind: kind,
            hasLoad: true,
            loadStep: 5,
            loadOptions: loadOptions,
            history: [SlotExposureRecord(date: date(100), loadValue: 50, effortValue: lastEffort)],
            asOf: daysAway.map { date(100 + $0) },
            calendar: utc
        )
    }

    func testLayoffBoundariesAreInWholeCalendarDays() {
        XCTAssertEqual(LayoffRule.stage(lastExposure: date(100), asOf: date(120), calendar: utc), .none)
        XCTAssertEqual(LayoffRule.stage(lastExposure: date(100), asOf: date(121), calendar: utc), .hold)
        XCTAssertEqual(LayoffRule.stage(lastExposure: date(100), asOf: date(155), calendar: utc), .hold)
        XCTAssertEqual(LayoffRule.stage(lastExposure: date(100), asOf: date(156), calendar: utc), .reset)
        XCTAssertEqual(LayoffRule.stage(lastExposure: date(100), asOf: nil, calendar: utc), .none)
        // Late evening to early morning is one calendar day, not zero.
        let evening = date(100).addingTimeInterval(23 * 3_600)
        let morning = date(101).addingTimeInterval(3_600)
        XCTAssertEqual(LayoffRule.days(from: evening, to: morning, calendar: utc), 1)
    }

    func testLayoffOffByDefaultAndUnderThreeWeeksProgressesNormally() {
        for daysAway in [nil, 0, 20] as [Int?] {
            let target = SlotTargetEngine.target(for: layoffInput(daysAway: daysAway))
            XCTAssertEqual(target.loadValue, 55, "days away: \(String(describing: daysAway))")
            XCTAssertEqual(target.effortValue, 6)
        }
    }

    func testThreeToEightWeeksAwayHoldsLoadAtTheRangeBottomEvenWhenTheTopWasHit() {
        for daysAway in [21, 55] {
            let target = SlotTargetEngine.target(for: layoffInput(daysAway: daysAway))
            XCTAssertEqual(target.loadValue, 50)
            XCTAssertEqual(target.effortValue, 6)
            XCTAssertEqual(target.source, .doubleProgression)
        }
    }

    func testLayoffHoldSnapsTheHeldLoadToRealMachineSettings() {
        let target = SlotTargetEngine.target(for: layoffInput(loadOptions: [40, 47, 55], daysAway: 30))
        XCTAssertEqual(target.loadValue, 47)
    }

    func testLayoffHoldRepeatsTheLastNumberForDirectEffortSlots() {
        let target = SlotTargetEngine.target(for: layoffInput(kind: .directEffort, lastEffort: 35, daysAway: 30))
        XCTAssertEqual(target.loadValue, 50)
        XCTAssertEqual(target.effortValue, 35, "no +step after a layoff")
    }

    func testEightWeeksAwayComputesNothingSoTheAthletePicks() {
        for daysAway in [56, 400] {
            let target = SlotTargetEngine.target(for: layoffInput(daysAway: daysAway))
            XCTAssertEqual(target, SlotTarget(loadValue: nil, effortValue: nil, source: .empty))
        }
    }

    // MARK: - First-exposure fallback

    func testFallsBackToLastSameWhenTheSameExerciseWasLoggedBefore() {
        let input = SlotProgressionInput(
            kind: .rangedEffort(6...10),
            hasLoad: true,
            history: [],
            fallback: SlotFallbackReference(loadValue: 90, effortValue: 8, isSameExercise: true)
        )

        let target = SlotTargetEngine.target(for: input)

        XCTAssertEqual(target.source, .lastSame)
        XCTAssertEqual(target.loadValue, 90)
        XCTAssertEqual(target.effortValue, 8)
    }

    func testFallsBackToBestPatternWhenTheExerciseHasNeverBeenLogged() {
        let input = SlotProgressionInput(
            kind: .rangedEffort(6...10),
            hasLoad: true,
            history: [],
            fallback: SlotFallbackReference(loadValue: 70, effortValue: 8, isSameExercise: false)
        )

        let target = SlotTargetEngine.target(for: input)

        XCTAssertEqual(target.source, .bestPattern)
    }

    func testEmptyWhenThereIsNoHistoryAndNoFallback() {
        let input = SlotProgressionInput(kind: .rangedEffort(6...10), hasLoad: true, history: [])

        let target = SlotTargetEngine.target(for: input)

        XCTAssertEqual(target.source, .empty)
        XCTAssertNil(target.loadValue)
        XCTAssertNil(target.effortValue)
        XCTAssertEqual(SlotTargetEngine.displayText(for: target, input: input), "")
    }

    // MARK: - Direct-effort units (carry distance, fixed-duration hold)

    func testDirectEffortCarryProgressesDistanceWithLoadHeldConstant() {
        let input = SlotProgressionInput(
            kind: .directEffort,
            hasLoad: true,
            effortStep: 5,
            loadUnitLabel: "lb",
            effortUnitLabel: "m",
            history: [SlotExposureRecord(date: date(0), loadValue: 70, effortValue: 30)]
        )

        let target = SlotTargetEngine.target(for: input)

        XCTAssertEqual(target.loadValue, 70, "load doesn't move for a direct-effort slot")
        XCTAssertEqual(target.effortValue, 35)
        XCTAssertEqual(SlotTargetEngine.displayText(for: target, input: input), "70 lb × 35 m")
    }

    func testDirectEffortDurationHoldWithNoLoadShowsPlainEffort() {
        let input = SlotProgressionInput(
            kind: .directEffort,
            hasLoad: false,
            effortStep: 5,
            effortUnitLabel: "sec",
            history: [SlotExposureRecord(date: date(0), loadValue: nil, effortValue: 40)]
        )

        let target = SlotTargetEngine.target(for: input)

        XCTAssertNil(target.loadValue)
        XCTAssertEqual(target.effortValue, 45)
        XCTAssertEqual(SlotTargetEngine.displayText(for: target, input: input), "45 sec")
    }

    // MARK: - Lower-is-better measurement judging

    func testLowerIsBetterMeasurementInvertsTheTriStateJudgment() {
        // knee height, tension scales: smaller is the win.
        XCTAssertEqual(SlotJudgment.beat, SlotTargetEngine.judge(loggedValue: 4.0, targetValue: 5.0, higherIsBetter: false))
        XCTAssertEqual(SlotJudgment.missed, SlotTargetEngine.judge(loggedValue: 6.0, targetValue: 5.0, higherIsBetter: false))
        XCTAssertEqual(SlotJudgment.matched, SlotTargetEngine.judge(loggedValue: 5.0, targetValue: 5.0, higherIsBetter: false))
    }

    func testHigherIsBetterMeasurementJudgesNormally() {
        XCTAssertEqual(SlotJudgment.beat, SlotTargetEngine.judge(loggedValue: 13.0, targetValue: 12.5))
        XCTAssertEqual(SlotJudgment.missed, SlotTargetEngine.judge(loggedValue: 12.0, targetValue: 12.5))
        XCTAssertEqual(SlotJudgment.matched, SlotTargetEngine.judge(loggedValue: 12.5, targetValue: 12.5))
    }

}
