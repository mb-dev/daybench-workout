import XCTest
@testable import WorkoutCore

final class StrengthV3ContentTests: XCTestCase {
    private func program() throws -> ProgramDefinition {
        try XCTUnwrap(BundledContent.snapshot().program(id: "practice-visits"))
    }

    private func plan(_ dayID: String, week: Int = 1) throws -> SessionPlan {
        let day = try XCTUnwrap(try program().day(id: dayID))
        return day.plan(at: ProgramClock.Position(
            macrocycle: 1, wave: (week - 1) / 3 + 1, weekInWave: (week - 1) % 3 + 1,
            weekInCycle: week, absoluteWave: (week - 1) / 3,
            isTestWeek: false, isMobilityDeloadWeek: false, wavesPerCycle: 4
        ))
    }

    func testVisitOrderIsPriorityThenTheTwoBonusSessions() throws {
        let program = try program()
        XCTAssertEqual(program.visitOrder, VisitOrder(priorityDayID: "monday", bonusDayIDs: ["wednesday", "friday"]))
        XCTAssertEqual(program.day(id: "monday")?.name, "Priority · Zone A")
        XCTAssertEqual(program.day(id: "wednesday")?.name, "Bonus C · Zone C")
        XCTAssertEqual(program.day(id: "friday")?.name, "Bonus A+B · Zone A then B")
        XCTAssertTrue(program.periodization.deloadWeeks.isEmpty)
        XCTAssertTrue(program.periodization.testWeeks.isEmpty)
    }

    func testEveryStrengthSessionRunsFourMainRoundsAndThreeAccessoryRounds() throws {
        let expected: [(String, [String], [String], String)] = [
            ("monday", ["bb-machine-chest-press", "bb-barbell-row", "bb-hack-squat"],
             ["bb-cable-face-pull", "bb-cable-crunch", "bb-hip-thrust"], "practice-long-hang"),
            ("wednesday", ["keiser-single-arm-shoulder-press", "bb-walking-lunge", "pull-up"],
             ["leg-extension", "bb-cable-pressdown", "bb-seated-leg-curl"], "practice-rest-hip-switch"),
            ("friday", ["bb-cable-chest-fly", "bb-machine-row", "trap-bar-deadlift"],
             ["practice-kettlebell-calf-raise", "bb-barbell-curl", "bb-goblet-squat"], "practice-rest-side-reach"),
        ]
        for (dayID, mains, accessories, stretch) in expected {
            let plan = try plan(dayID)
            let work = plan.items.filter { $0.role == .work }
            XCTAssertEqual(work.count, 21, dayID)
            XCTAssertEqual(work.compactMap(\.exerciseID), mains + mains + mains + mains + accessories + accessories + accessories, dayID)
            let stretches = plan.items.filter { $0.role == .restStretch }
            XCTAssertEqual(stretches.compactMap(\.exerciseID), [stretch, stretch, stretch], "\(dayID): three between-round steps for four rounds")
            XCTAssertEqual(plan.roundStyle, .stations)
            XCTAssertEqual(plan.stationLineup.count, 6, "\(dayID): six stations")
        }
    }

    func testWeekOneIsTheVolumePhase() throws {
        let program = try program()
        let mainRanges: [String: ClosedRange<Int>] = [
            "pv-pri-press": 6...10, "pv-pri-pull": 10...14, "pv-pri-squat": 5...7,
            "pv-c-press": 7...9, "pv-c-legs": 12...15, "pv-c-pull": 3...5,
            "pv-ab-press": 6...9, "pv-ab-pull": 10...13, "pv-ab-hinge": 4...7,
        ]
        for (dayID, ramped) in [("monday", "pv-pri-squat"), ("wednesday", ""), ("friday", "pv-ab-hinge")] {
            let day = try XCTUnwrap(program.day(id: dayID))
            for slot in day.slots.prefix(3) {
                let scheme = slot.rotation.scheme
                XCTAssertEqual(scheme.rounds, 4)
                XCTAssertEqual(scheme.reps, mainRanges[slot.rotation.id], slot.rotation.id)
                XCTAssertEqual(scheme.progressionGate, slot.rotation.id == ramped ? .topSet : .allSets)
            }
            for slot in day.slots.dropFirst(3) {
                XCTAssertEqual(slot.rotation.scheme.rounds, 3, slot.rotation.id)
            }
        }
    }

    func testAccessoryRangesFollowTheSourceMaterial() throws {
        let program = try program()
        let slots = Dictionary(uniqueKeysWithValues: program.days.flatMap(\.slots).map { ($0.rotation.id, $0.rotation.scheme) })
        XCTAssertEqual(slots["pv-c-curl"]?.reps, 9...12)
        XCTAssertEqual(slots["pv-pri-shoulders"]?.reps, 12...18)
        let erectors = try XCTUnwrap(slots["pv-pri-erectors"])
        XCTAssertEqual(erectors.reps, 9...13)
        XCTAssertFalse(erectors.note?.contains("to technical failure") ?? true, "the low back is not trained to failure")
    }

    /// Rotation belongs to the planner, which counts logged sessions. The
    /// calendar must never move a slot to its next exercise.
    func testNoStrengthSlotRotatesWithTheCalendar() throws {
        for dayID in ["monday", "wednesday", "friday"] {
            let first = try plan(dayID).items.compactMap(\.exerciseID)
            for week in [2, 4, 7, 12, 13, 30] {
                XCTAssertEqual(try plan(dayID, week: week).items.compactMap(\.exerciseID), first, "\(dayID) week \(week)")
            }
            for slot in try XCTUnwrap(try program().day(id: dayID)).slots {
                XCTAssertTrue(slot.rotation.heldUntilPlanned, slot.rotation.id)
            }
        }
    }

    func testAWeekPlanMovesASlotWithinItsPool() throws {
        let program = try program()
        let weekPlan = WeekPlan(
            programID: program.id, weekStart: "2026-12-07", note: "Heavy phase",
            days: ["monday": .init(slots: ["pv-pri-squat": .init(exerciseID: "bb-landmine-squat", reps: "4-6", note: nil)])]
        )
        XCTAssertNoThrow(try weekPlan.validate(against: program))
        let day = try XCTUnwrap(program.day(id: "monday"))
        let applied = try plan("monday").applying(weekPlan, day: day)
        let squats = applied.items.filter { $0.slotID == "pv-pri-squat" }
        XCTAssertEqual(Set(squats.compactMap(\.exerciseID)), ["bb-landmine-squat"])
        XCTAssertEqual(squats.count, 4)
    }

    func testMobilityIsTwoPikeSessionsAndOneShoulderSession() throws {
        XCTAssertEqual(try plan("tuesday").dayName, "Mobility · Fold")
        XCTAssertEqual(try plan("saturday").dayName, "Mobility · Fold")
        XCTAssertEqual(try plan("thursday").dayName, "Mobility · Shoulder")
        let slots = try ["tuesday", "thursday", "saturday"].flatMap { try plan($0).items.compactMap(\.slotID) }
        XCTAssertTrue(slots.allSatisfy { $0.hasPrefix("pv-") })
    }

    func testEveryPoolExerciseExists() throws {
        for id in try program().referencedExerciseIDs {
            XCTAssertNotNil(Catalog.exercise(id: id), id)
        }
        XCTAssertEqual(Catalog.exercise(id: "copenhagen-plank")?.pattern, "Adduction")
    }
}
