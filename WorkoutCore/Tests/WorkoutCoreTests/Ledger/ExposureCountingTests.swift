import XCTest
@testable import WorkoutCore

final class ExposureCountingTests: XCTestCase {
    typealias F = LedgerFixtures
    private let day = F.date(2026, 11, 2)

    func testHalfRoundsUpAtOneToFourPrescribedSets() {
        let expectedNeeded = [1: 1, 2: 1, 3: 2, 4: 2]
        for (prescribed, needed) in expectedNeeded {
            XCTAssertEqual(ExposureLedger.requiredSetCount(prescribed: prescribed), needed)
            let under = F.ledger([F.slotSession("u", on: day, prescribed: prescribed, count: needed - 1)])
            XCTAssertTrue(under.exposures.isEmpty, "\(needed - 1) of \(prescribed) must not earn an exposure")
            let enough = F.ledger([F.slotSession("e", on: day, prescribed: prescribed, count: needed)])
            XCTAssertEqual(enough.exposures.count, 1, "\(needed) of \(prescribed) earns an exposure")
        }
    }

    func testOptionalItemsDoNotRaiseTheBarButLoggedOnesCount() {
        // Slot of 4 items, items 2-4 optional: prescribed = 1, so 1 set is enough.
        let plan = F.plan(slots: [("s1", "squat", 4)], optionalSlots: ["s1"])
        let one = F.session("a", on: day, plan: plan, sets: F.sets(slot: "s1", exercise: "squat", count: 1, at: day))
        XCTAssertEqual(F.ledger([one]).exposures.count, 1)
    }

    func testOnlyWorkRoleItemsAreJoined() {
        let plan = F.plan(slots: [("s1", "squat", 2)])
        let restOnly = LedgerSet(plannedItemID: "rest-1", exerciseID: "squat", date: day)
        XCTAssertTrue(F.ledger([F.session("a", on: day, plan: plan, sets: [restOnly])]).exposures.isEmpty)
    }

    func testEachSlotEarnsIndependently() {
        let plan = F.plan(slots: [("s1", "squat", 2), ("s2", "row", 3)])
        // s1 gets 2 of 2; s2 gets 1 of 3 (needs 2).
        let sets = F.sets(slot: "s1", exercise: "squat", count: 2, at: day)
            + F.sets(slot: "s2", exercise: "row", count: 1, at: day)
        let ledger = F.ledger([F.session("a", on: day, plan: plan, sets: sets)])
        XCTAssertEqual(ledger.exposures.map(\.slotID), ["s1"])
        XCTAssertEqual(ledger.performed.first?.exposedSlotIDs, ["s1"])
    }

    func testSwappedExerciseWinsOverPlanned() {
        let ledger = F.ledger([F.slotSession("a", on: day, planned: "back-squat", logged: "goblet-squat")])
        XCTAssertEqual(ledger.exposures.first?.exerciseID, "goblet-squat")
        XCTAssertEqual(ledger.exposureCount(slotID: "s1", exerciseID: "goblet-squat"), 1)
        XCTAssertEqual(ledger.exposureCount(slotID: "s1", exerciseID: "back-squat"), 0)
    }

    func testMixedExercisesUseMajorityThenPlannedOnTie() {
        let plan = F.plan(slots: [("s1", "squat", 4)])
        func run(_ ids: [String]) -> String? {
            let sets = ids.enumerated().map {
                LedgerSet(plannedItemID: F.itemID("s1", $0.offset + 1), exerciseID: $0.element, date: day)
            }
            return F.ledger([F.session("a", on: day, plan: plan, sets: sets)]).exposures.first?.exerciseID
        }
        XCTAssertEqual(run(["front", "front", "squat", "front"]), "front")
        XCTAssertEqual(run(["front", "squat", "front", "squat"]), "squat", "tie falls back to the planned exercise")
        XCTAssertEqual(run(["goblet", "front", "goblet", "front"]), "front", "tie without the planned one is the smallest ID")
    }

    func testExposureRecordsSessionContext() {
        let session = F.slotSession("sess-9", on: day, dayID: "bonus-c", slot: "c1", planned: "pulldown")
        let exposure = F.ledger([session]).exposures[0]
        XCTAssertEqual(exposure.sessionID, "sess-9")
        XCTAssertEqual(exposure.programID, "p1")
        XCTAssertEqual(exposure.dayID, "bonus-c")
        XCTAssertEqual(exposure.slotID, "c1")
        XCTAssertEqual(exposure.date, day)
    }

    func testBeatLogbookAggregation() {
        func beat(_ flags: [Bool?]) -> Bool? {
            let plan = F.plan(slots: [("s1", "squat", flags.count)])
            let sets = flags.enumerated().map {
                LedgerSet(plannedItemID: F.itemID("s1", $0.offset + 1), exerciseID: "squat", date: day, beatLogbook: $0.element)
            }
            return F.ledger([F.session("a", on: day, plan: plan, sets: sets)]).exposures.first?.beatLogbook
        }
        XCTAssertEqual(beat([false, true, nil]), true)
        XCTAssertEqual(beat([false, nil, false]), false)
        XCTAssertNil(beat([nil, nil]))
    }

    // MARK: Slot queries

    func testCountsAndOrderingAreKeyedByProgramDayAndSlot() {
        let ledger = F.ledger([
            F.slotSession("c", on: F.date(2026, 11, 9)),
            F.slotSession("a", on: F.date(2026, 11, 2)),
            F.slotSession("other-day", on: F.date(2026, 11, 3), dayID: "bonus-c"),
        ])
        XCTAssertEqual(ledger.exposureCount(programID: "p1", dayID: "priority", slotID: "s1"), 2)
        XCTAssertEqual(ledger.exposures(programID: "p1", dayID: "priority", slotID: "s1").map(\.sessionID), ["a", "c"])
        XCTAssertEqual(ledger.exposureCount(programID: "p2", dayID: "priority", slotID: "s1"), 0)
        XCTAssertEqual(ledger.exposureCount(programID: "p1", dayID: "bonus-c", slotID: "s1"), 1)
    }

    func testRunRestartsWhenALiftComesBack() {
        func run(_ lifts: [String]) -> ExposureRun? {
            let sessions = lifts.enumerated().map {
                F.slotSession("s\($0.offset)", on: F.date(2026, 11, 1 + $0.offset), planned: $0.element)
            }
            return F.ledger(sessions).currentRun(programID: "p1", dayID: "priority", slotID: "s1")
        }
        XCTAssertEqual(run(["squat", "squat", "squat"]), ExposureRun(exerciseID: "squat", length: 3))
        XCTAssertEqual(run(["squat", "squat", "front", "front"]), ExposureRun(exerciseID: "front", length: 2))
        XCTAssertEqual(run(["squat", "squat", "squat", "front", "squat"]), ExposureRun(exerciseID: "squat", length: 1))
        XCTAssertNil(run([]))
    }

    func testStallNeedsTwoConsecutiveKnownMisses() {
        func stalled(_ flags: [Bool?]) -> Bool {
            let sessions = flags.enumerated().map {
                F.slotSession("s\($0.offset)", on: F.date(2026, 11, 1 + $0.offset), prescribed: 1, beat: $0.element)
            }
            return F.ledger(sessions).isStalled(slotID: "s1", exerciseID: "squat")
        }
        XCTAssertTrue(stalled([true, false, false]))
        XCTAssertFalse(stalled([false, true, false]), "only the last two count")
        XCTAssertFalse(stalled([false]))
        XCTAssertFalse(stalled([false, nil]), "unknown is not a miss")
        XCTAssertFalse(stalled([nil, nil]))
    }

    // MARK: Legacy and abandoned rows

    func testLegacyRowsCountAsPerformedButNeverAsSlotExposures() {
        let plan = F.plan(slots: [("s1", "squat", 2)])
        let noPlan = F.session("old", on: F.date(2026, 10, 1), plan: nil,
                               sets: [LedgerSet(exerciseID: "squat", date: F.date(2026, 10, 1))])
        let noJoin = F.session("old2", on: F.date(2026, 10, 8), plan: plan,
                               sets: [LedgerSet(plannedItemID: nil, exerciseID: "squat", date: F.date(2026, 10, 8))])
        let ledger = F.ledger([noPlan, noJoin])
        let asOf = F.date(2026, 10, 20)
        XCTAssertTrue(ledger.exposures.isEmpty)
        XCTAssertTrue(ledger.performed.isEmpty)
        XCTAssertNil(ledger.lastExposureDate(exerciseID: "squat", asOf: asOf))
        XCTAssertNil(ledger.daysSinceLastExposure(exerciseID: "squat", asOf: asOf))
        XCTAssertEqual(ledger.lastPerformed(exerciseID: "squat", asOf: asOf), F.date(2026, 10, 8))
        XCTAssertEqual(ledger.daysSinceLastPerformed(exerciseID: "squat", asOf: asOf), 12)
    }

    func testOpenAndEmptySessionsAreNotPerformedDays() {
        let plan = F.plan(slots: [("s1", "squat", 2)])
        let open = F.session("open", on: day, closed: false, plan: plan,
                             sets: F.sets(slot: "s1", exercise: "squat", count: 2, at: day))
        let abandoned = F.session("gone", on: F.date(2026, 11, 3), plan: plan, sets: [])
        let ledger = F.ledger([open, abandoned])
        XCTAssertTrue(ledger.exposures.isEmpty)
        XCTAssertTrue(ledger.performed.isEmpty)
        XCTAssertTrue(ledger.performedSessions(programID: "p1").isEmpty)
        XCTAssertNil(ledger.daysSinceLastPerformed(dayID: "priority", asOf: F.date(2026, 11, 5)))
    }

    func testLastExposureIgnoresFutureAndUsesWholeCalendarDaysAcrossDST() {
        // US DST began Sunday 2026-03-08 at 02:00. 23:30 Saturday to 00:30
        // Monday is 25 clock-hours but two calendar days.
        let saturday = F.date(2026, 3, 7, 23, 30)
        let monday = F.date(2026, 3, 9, 0, 30)
        let ledger = F.ledger([
            F.slotSession("a", on: saturday),
            F.slotSession("future", on: F.date(2026, 3, 20)),
        ])
        XCTAssertEqual(ledger.daysSinceLastExposure(exerciseID: "squat", asOf: monday), 2)
        XCTAssertEqual(ledger.lastExposureDate(exerciseID: "squat", asOf: monday), saturday)
        // Same calendar day late vs early is zero days.
        XCTAssertEqual(ledger.daysSinceLastExposure(exerciseID: "squat", asOf: F.date(2026, 3, 7, 23, 59)), 0)
        // Fall-back (Nov 1 2026): midnight Sunday to midnight Monday is 25h, still one day.
        let fall = F.ledger([F.slotSession("f", on: F.date(2026, 11, 1, 0, 5))])
        XCTAssertEqual(fall.daysSinceLastExposure(exerciseID: "squat", asOf: F.date(2026, 11, 2, 0, 5)), 1)
    }
}
