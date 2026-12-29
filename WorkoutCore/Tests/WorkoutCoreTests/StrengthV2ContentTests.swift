import XCTest
@testable import WorkoutCore

final class StrengthV2ContentTests: XCTestCase {
    private func plan(_ dayID: String, week: Int = 1) throws -> SessionPlan {
        let program = try XCTUnwrap(BundledContent.snapshot().program(id: "practice-blocks"))
        let day = try XCTUnwrap(program.day(id: dayID))
        return day.plan(at: ProgramClock.Position(
            macrocycle: 1, wave: (week - 1) / 3 + 1, weekInWave: (week - 1) % 3 + 1,
            weekInCycle: week, absoluteWave: (week - 1) / 3,
            isTestWeek: false, isMobilityDeloadWeek: week == 6, wavesPerCycle: 2
        ))
    }

    func testStrengthLineupsAndUnequalRoundCountsMatchTheProgram() throws {
        let expected: [(String, [String], [Int])] = [
            ("monday", ["bb-hack-squat", "bb-machine-row", "bb-barbell-bench-press", "bb-plank", "practice-kettlebell-calf-raise"], [4, 4, 4, 3, 3]),
            ("wednesday", ["bb-seated-dumbbell-shoulder-press", "pull-up", "bb-walking-lunge", "bb-seated-leg-curl", "bb-cable-crunch"], [4, 4, 3, 3, 3]),
            ("friday", ["bb-romanian-deadlift", "bb-goblet-squat", "bb-cable-chest-fly", "practice-seated-calf-raise", "bb-cable-face-pull"], [3, 2, 3, 2, 2]),
        ]
        for (day, ids, sets) in expected {
            let result = try plan(day)
            let work = result.items.filter { $0.role == .work }
            XCTAssertEqual(work.count, sets.reduce(0, +))
            let rounds = try XCTUnwrap(sets.max())
            for round in 1...rounds {
                XCTAssertEqual(work.filter { $0.round == round }.compactMap(\.exerciseID),
                               zip(ids, sets).filter { $0.1 >= round }.map(\.0), "\(day) round \(round)")
            }
            XCTAssertEqual(result.items.filter { $0.prescription == .rest(seconds: 105) }.count, rounds - 1)
            XCTAssertEqual(result.roundStyle, .stations)
            for item in work {
                let ramped = item.exerciseID == "bb-hack-squat" || item.exerciseID == "bb-romanian-deadlift"
                XCTAssertEqual(item.progressionGate, ramped ? .topSet : .allSets)
                XCTAssertEqual(item.progressionSetCount, ramped ? 1 : work.filter { $0.slotID == item.slotID }.count)
            }
        }
    }

    func testStrengthStaysStableForSixWeeksWithoutTestOverrides() throws {
        for day in ["monday", "wednesday", "friday"] {
            let first = try plan(day)
            for week in 2...6 {
                let current = try plan(day, week: week)
                XCTAssertEqual(current.items, first.items)
                XCTAssertFalse(current.isTestWeek)
            }
        }
    }

    func testPikeSessionRunsTuesdayAndSaturdayAndShoulderSessionThursday() throws {
        let foldLift = "practice-fold-lift"
        let touch = "practice-fold-check"
        let folds = [
            "tuesday": ["practice-straddle-fold", "practice-straddle-fold", "practice-straddle-fold", foldLift, foldLift, "practice-hold-inner-thigh"],
            "saturday": ["practice-roll-down", "practice-roll-down", "practice-roll-down", "practice-wide-squat", "practice-wide-squat", "practice-hold-hip-front"],
        ]
        for (day, drills) in folds {
            let plan = try plan(day)
            let work = plan.items.filter { $0.role == .work }
            XCTAssertEqual(work.compactMap(\.exerciseID), [touch] + drills + [touch])
            XCTAssertEqual(Set(work.compactMap(\.slotID)).count, 5, "Before and after checks are separate slots")
            XCTAssertEqual(try self.plan(day, week: 6).items, plan.items, "No deload substitutions")
            let check = try XCTUnwrap(Catalog.exercise(id: touch)?.measurement)
            XCTAssertFalse(plan.isTestWeek)
            XCTAssertTrue(check.isTaken(in: plan), "The touch point is logged every session")
            XCTAssertEqual(Catalog.exercise(id: foldLift)?.measurement?.isTaken(in: plan), false)
        }
        let hold = try XCTUnwrap(Catalog.exercise(id: "practice-hold-inner-thigh"))
        XCTAssertEqual(hold.tempo?.steps.last?.timing, .fixed(seconds: 150))
        XCTAssertEqual(hold.region, .adductors)

        let shoulder = try plan("thursday").items
        XCTAssertEqual(shoulder.filter { $0.role == .work }.compactMap(\.exerciseID), [
            "practice-long-hang",
            "practice-blade-raise", "practice-doorway-chest",
            "practice-blade-raise", "practice-doorway-chest",
            "practice-blade-raise", "practice-doorway-chest",
            "practice-blade-raise", "practice-doorway-chest",
            "practice-long-hang", "practice-long-hang", "practice-long-hang",
        ])
        XCTAssertEqual(shoulder.filter { $0.prescription == .rest(seconds: 110) }.count, 2)
    }

    func testV1AndOtherTrainingDaysStayAvailable() throws {
        let snapshot = BundledContent.snapshot()
        let original = try XCTUnwrap(snapshot.program(id: ProgramLibrary.planID))
        let v2 = try XCTUnwrap(snapshot.program(id: "practice-blocks"))
        XCTAssertEqual(v2.periodization.weeksPerWave, 3)
        XCTAssertEqual(v2.periodization.wavesPerCycle, 2)
        XCTAssertTrue(v2.periodization.testWeeks.isEmpty)
        for day in ["sunday", "break-calf", "break-hip-front", "break-outer-hip"] {
            XCTAssertEqual(v2.day(id: day), original.day(id: day))
        }
        XCTAssertEqual(original.day(id: "monday")?.slots.first?.rotation.variants.count, 3)
        XCTAssertEqual(v2.day(id: "monday")?.slots.first?.rotation.variants.count, 1)
    }
}
