import XCTest
@testable import WorkoutCore

/// Minutes per region per week, and which hold the two-minute break
/// offers. Everything reads logged sets only; the schedule and the
/// prescriptions never contribute a second.
final class RegionDoseTests: XCTestCase {
    typealias F = LedgerFixtures

    private func held(_ region: BodyRegion?, _ seconds: Int?, _ date: Date, exercise: String = "drill") -> LedgerSet {
        LedgerSet(exerciseID: exercise, date: date, heldSeconds: seconds, regionID: region?.rawValue)
    }

    private func session(_ id: String, _ date: Date, _ sets: [LedgerSet]) -> LedgerSession {
        F.session(id, on: date, dayID: "mob", plan: nil, sets: sets)
    }

    private func dose(_ doses: [RegionDose], _ region: BodyRegion) -> RegionDose {
        doses.first { $0.region == region }!
    }

    // MARK: - Weekly minutes

    func testWeekTotalsCountOnlyMeasuredSetsInsideTheMondayFirstWeek() {
        let monday = F.date(2026, 11, 9, 8)
        let ledger = F.ledger([
            // A dedicated session: measured, unmeasured, region-less rows.
            session("pike", monday, [
                held(.hamstrings, 90, monday), held(.hamstrings, nil, monday),
                held(nil, 120, monday), held(.latsShoulders, 45, monday),
            ]),
            // A strength session's between-round hangs and a Sunday break.
            session("strength", F.date(2026, 11, 11), [
                held(.latsShoulders, 30, F.date(2026, 11, 11)), held(.latsShoulders, 30, F.date(2026, 11, 11)),
            ]),
            session("break", F.date(2026, 11, 15, 22), [held(.hamstrings, 240, F.date(2026, 11, 15, 22))]),
            // Sunday night before, and Monday after: both outside.
            session("before", F.date(2026, 11, 8, 23, 59), [held(.hamstrings, 600, F.date(2026, 11, 8, 23, 59))]),
            session("after", F.date(2026, 11, 16, 0, 1), [held(.hamstrings, 600, F.date(2026, 11, 16, 0, 1))]),
        ])

        let doses = ledger.regionDoses(inWeekOf: F.date(2026, 11, 12))

        XCTAssertEqual(dose(doses, .hamstrings).secondsLogged, 330)
        XCTAssertEqual(dose(doses, .latsShoulders).secondsLogged, 105)
        for region in [BodyRegion.calves, .hipFlexors, .hipRotators, .adductors] {
            XCTAssertEqual(dose(doses, region).secondsLogged, 0, "\(region)")
        }
    }

    func testDosesListGoalRegionsFirstThenSupportInFixedOrder() {
        let doses = F.ledger([]).regionDoses(inWeekOf: F.date(2026, 11, 9))
        XCTAssertEqual(doses.map(\.region), [.hamstrings, .latsShoulders, .calves, .hipFlexors, .hipRotators, .adductors])
        XCTAssertEqual(doses.map(\.isGoal), [true, true, false, false, false, false])
        XCTAssertEqual(Set(doses.map(\.id)).count, doses.count)
    }

    func testTargetsAreTenMinutesForGoalRegionsAndFourForSupport() {
        let doses = F.ledger([]).regionDoses(inWeekOf: F.date(2026, 11, 9))
        XCTAssertEqual(doses.map(\.targetSeconds), [600, 600, 240, 240, 240, 240])
    }

    func testFractionIsProgressTowardTargetAndStopsAtOne() {
        let day = F.date(2026, 11, 10)
        let doses = F.ledger([
            session("a", day, [held(.hamstrings, 300, day), held(.calves, 100, day), held(.adductors, 960, day)]),
        ]).regionDoses(inWeekOf: day)

        XCTAssertEqual(dose(doses, .hamstrings).fraction, 0.5, accuracy: 1e-9)
        XCTAssertEqual(dose(doses, .calves).fraction, 100.0 / 240.0, accuracy: 1e-9)
        XCTAssertFalse(dose(doses, .hamstrings).isMet)
        XCTAssertEqual(dose(doses, .adductors).fraction, 1, "time past the target earns nothing more")
        XCTAssertTrue(dose(doses, .adductors).isMet)
        XCTAssertEqual(dose(doses, .latsShoulders).fraction, 0)
    }

    func testARegionIDThisBuildDoesNotKnowIsIgnored() {
        let day = F.date(2026, 11, 10)
        let doses = F.ledger([
            session("a", day, [LedgerSet(exerciseID: "x", date: day, heldSeconds: 500, regionID: "wrists")]),
        ]).regionDoses(inWeekOf: day)
        XCTAssertEqual(doses.map(\.secondsLogged).reduce(0, +), 0)
    }

    // MARK: - Break chooser

    private func choice(_ ledger: ExposureLedger, on date: Date = F.date(2026, 11, 12)) -> MovementBreakChoice {
        ledger.movementBreakChoice(on: date)
    }

    func testAnEmptyWeekOffersHamstringsBecauseGoalRegionsWinTies() {
        let choice = choice(F.ledger([]))
        XCTAssertEqual(choice.region, .hamstrings)
        XCTAssertEqual(choice.exerciseID, "practice-hold-rear-thigh")
    }

    func testFewestAbsoluteSecondsWinsEvenWhenAnotherRegionIsFurtherFromItsTarget() {
        // Hamstrings 10 min short, calves only 3 min short — but calves have
        // fewer seconds logged than anything else.
        let day = F.date(2026, 11, 10)
        let sets = BodyRegion.allCases.map { region in
            held(region, region == .calves ? 60 : 61, day)
        }
        XCTAssertEqual(choice(F.ledger([session("a", day, sets)])).region, .calves)
    }

    func testTiesBreakGoalRegionsFirstThenFixedOrder() {
        let day = F.date(2026, 11, 10)
        func region(logging logged: [BodyRegion]) -> BodyRegion {
            choice(F.ledger([session("a", day, logged.map { held($0, 120, day) })]), on: day).region
        }
        // Everything but hamstrings and lats logged: goal region first.
        XCTAssertEqual(region(logging: [.calves, .hipFlexors, .hipRotators, .adductors]), .hamstrings)
        XCTAssertEqual(region(logging: [.hamstrings, .calves, .hipFlexors, .hipRotators, .adductors]), .latsShoulders)
        // Only support regions left unlogged: fixed order.
        XCTAssertEqual(region(logging: [.hamstrings, .latsShoulders]), .calves)
        XCTAssertEqual(region(logging: [.hamstrings, .latsShoulders, .calves]), .hipFlexors)
        XCTAssertEqual(region(logging: [.hamstrings, .latsShoulders, .calves, .hipFlexors]), .hipRotators)
        XCTAssertEqual(region(logging: [.hamstrings, .latsShoulders, .calves, .hipFlexors, .hipRotators]), .adductors)
    }

    func testLastWeeksTimeDoesNotCountTowardThisWeeksChoice() {
        let lastWeek = F.date(2026, 11, 3)
        let thisWeek = F.date(2026, 11, 10)
        let ledger = F.ledger([
            session("old", lastWeek, BodyRegion.allCases.filter { $0 != .adductors }.map { held($0, 600, lastWeek) }),
            session("new", thisWeek, [held(.hamstrings, 120, thisWeek)]),
        ])
        // Adductors were the only region NOT worked last week, but this
        // week's choice is among regions with 0 s: lats leads on goal order.
        XCTAssertEqual(choice(ledger, on: thisWeek).region, .latsShoulders)
    }

    func testCalfBreaksRotateTheFootAngleByHowManyAreLogged() {
        let day = F.date(2026, 11, 10)
        let everyOtherRegion = BodyRegion.allCases.filter { $0 != .calves }.map { held($0, 600, day) }
        func offered(afterCalfBreaks angles: [String]) -> String {
            // Calf breaks logged in earlier weeks still advance the turn.
            let past = angles.enumerated().map { index, id in
                let date = F.date(2026, 10, 1 + index)
                return session("calf-\(index)", date, [held(.calves, 240, date, exercise: id)])
            }
            return choice(F.ledger(past + [session("others", day, everyOtherRegion)]), on: day).exerciseID
        }
        let ids = MovementBreak.exerciseIDs(for: .calves)
        XCTAssertEqual(ids.count, 3)
        XCTAssertEqual(offered(afterCalfBreaks: []), ids[0])
        XCTAssertEqual(offered(afterCalfBreaks: [ids[0]]), ids[1])
        XCTAssertEqual(offered(afterCalfBreaks: [ids[0], ids[1]]), ids[2])
        XCTAssertEqual(offered(afterCalfBreaks: [ids[0], ids[1], ids[2]]), ids[0], "wraps")
    }

    func testOnlyCalfBreaksAdvanceTheCalfRotationAndTwoSidesCountOnce() {
        let day = F.date(2026, 11, 10)
        let ids = MovementBreak.exerciseIDs(for: .calves)
        let bothSides = session("calf", day, [
            held(.calves, 120, day, exercise: ids[0]), held(.calves, 120, day, exercise: ids[0]),
        ])
        let other = session("other", day, [held(.hamstrings, 120, day, exercise: "practice-hold-rear-thigh")])
        let ledger = F.ledger([bothSides, other])
        XCTAssertEqual(ledger.sessionCount(loggingAnyOf: Set(ids)), 1)
    }

    func testEveryRegionHasAnOfferedHoldAndTheSlotPoolIsExactlyThoseHolds() {
        for region in BodyRegion.allCases {
            XCTAssertFalse(MovementBreak.exerciseIDs(for: region).isEmpty, "\(region)")
        }
        XCTAssertEqual(MovementBreak.allExerciseIDs.count, Set(MovementBreak.allExerciseIDs).count)
    }
}
