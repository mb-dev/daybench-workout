import XCTest
@testable import WorkoutCore

final class HeldMinutesAndDeterminismTests: XCTestCase {
    typealias F = LedgerFixtures

    private func held(_ region: String?, _ seconds: Int?, _ date: Date) -> LedgerSet {
        LedgerSet(exerciseID: "drill", date: date, heldSeconds: seconds, regionID: region)
    }

    private func mobility(_ id: String, _ date: Date, _ sets: [LedgerSet]) -> LedgerSession {
        F.session(id, on: date, dayID: "mob", plan: nil, sets: sets)
    }

    func testWeeklyTotalsSumPerRegionAndIgnoreUnmeasured() {
        let monday = F.date(2026, 11, 9, 8)
        let ledger = F.ledger([
            mobility("a", monday, [held("hamstrings", 60, monday), held("lats", 45, monday), held(nil, 100, monday), held("lats", nil, monday)]),
            mobility("b", F.date(2026, 11, 14), [held("hamstrings", 90, F.date(2026, 11, 14)), held("lats", 15, F.date(2026, 11, 14))]),
            mobility("prev", F.date(2026, 11, 8, 23, 59), [held("hamstrings", 500, F.date(2026, 11, 8, 23, 59))]),
        ])
        let week = ledger.heldSeconds(inWeekOf: F.date(2026, 11, 11))
        XCTAssertEqual(week, ["hamstrings": 150, "lats": 60])
        XCTAssertEqual(ledger.heldSeconds(inWeekOf: F.date(2026, 11, 2)), ["hamstrings": 500])
        XCTAssertEqual(ledger.heldSeconds(inWeekOf: F.date(2026, 12, 1)), [:])
    }

    func testOneSidedHoldsCountOncePerSide() {
        let day = F.date(2026, 11, 9, 8)
        func sided(_ side: ExerciseSide?, _ seconds: Int) -> LedgerSet {
            LedgerSet(exerciseID: "calf", date: day, heldSeconds: seconds, regionID: "calves", side: side)
        }
        // 2 min left + 2 min right is 2 minutes of calves, not 4.
        XCTAssertEqual(
            F.ledger([mobility("a", day, [sided(.left, 120), sided(.right, 120)])]).heldSeconds(inWeekOf: day),
            ["calves": 120]
        )
        // Only one side done is half the dose; a both-sides hold counts in full.
        XCTAssertEqual(
            F.ledger([mobility("a", day, [sided(.left, 120), sided(nil, 60)])]).heldSeconds(inWeekOf: day),
            ["calves": 120]
        )
    }

    func testRangeReturnsEveryWeekIncludingEmptyOnes() {
        let ledger = F.ledger([
            mobility("a", F.date(2026, 11, 2), [held("lats", 120, F.date(2026, 11, 2))]),
            mobility("b", F.date(2026, 11, 17), [held("lats", 30, F.date(2026, 11, 17))]),
        ])
        let weeks = ledger.heldSeconds(from: F.date(2026, 11, 5), through: F.date(2026, 11, 19))
        XCTAssertEqual(weeks.map(\.weekStart), [F.date(2026, 11, 2, 0), F.date(2026, 11, 9, 0), F.date(2026, 11, 16, 0)])
        XCTAssertEqual(weeks.map { $0.secondsByRegion["lats"] ?? 0 }, [120, 0, 30])
        XCTAssertEqual(weeks[0].minutes(region: "lats"), 2)
        XCTAssertEqual(weeks[1].minutes(region: "lats"), 0)
    }

    func testRangeAcrossDSTChangeStillHasOneEntryPerWeek() {
        let weeks = F.ledger([]).heldSeconds(from: F.date(2026, 3, 2), through: F.date(2026, 3, 16))
        XCTAssertEqual(weeks.count, 3)
        XCTAssertEqual(weeks.map { F.calendar.component(.weekday, from: $0.weekStart) }, [2, 2, 2])
    }

    func testResultsAreIndependentOfInputOrder() {
        var sessions: [LedgerSession] = []
        for index in 0..<8 {
            let day = F.date(2026, 11, 1 + index * 2)
            let lift = index < 4 ? "squat" : "front"
            sessions.append(F.slotSession("sess-\(index)", on: day, dayID: index.isMultiple(of: 2) ? "priority" : "bonus-c",
                                          planned: lift, prescribed: 2, beat: index % 3 == 0 ? true : false))
        }
        sessions.append(mobility("m", F.date(2026, 11, 3), [held("lats", 30, F.date(2026, 11, 3))]))
        let baseline = F.ledger(sessions)
        let shuffles = [Array(sessions.reversed()), sessions.rotated(by: 3), sessions.rotated(by: 5).reversed()]
        for shuffled in shuffles {
            let other = F.ledger(shuffled)
            XCTAssertEqual(other.exposures, baseline.exposures)
            XCTAssertEqual(other.performed, baseline.performed)
            XCTAssertEqual(other.heldSeconds(from: F.date(2026, 11, 1), through: F.date(2026, 11, 20)),
                           baseline.heldSeconds(from: F.date(2026, 11, 1), through: F.date(2026, 11, 20)))
            XCTAssertEqual(other.currentRun(programID: "p1", dayID: "priority", slotID: "s1"),
                           baseline.currentRun(programID: "p1", dayID: "priority", slotID: "s1"))
        }
    }

    func testSameInstantSessionsOrderByIDForStability() {
        let day = F.date(2026, 11, 2)
        let a = F.slotSession("a", on: day, planned: "squat")
        let b = F.slotSession("b", on: day, planned: "front")
        XCTAssertEqual(F.ledger([b, a]).exposures.map(\.sessionID), ["a", "b"])
        XCTAssertEqual(F.ledger([a, b]).currentRun(programID: "p1", dayID: "priority", slotID: "s1")?.exerciseID, "front")
    }
}

private extension Array {
    func rotated(by offset: Int) -> [Element] {
        guard !isEmpty else { return self }
        let shift = offset % count
        return Array(self[shift...] + self[..<shift])
    }
}
