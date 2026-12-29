import XCTest
@testable import WorkoutCore

/// What an adjustment does to the rests around the work it moves, and what
/// it may put between a session's rounds.
final class CoachWorkoutRestTests: XCTestCase {
    private let calendar = Calendar.mondayFirst

    private func date(_ year: Int, _ month: Int, _ day: Int) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: 12))!
    }

    private var programs: [ProgramDefinition] {
        ContentRegistry.shared.snapshot.programs
    }

    private var v3: ProgramDefinition {
        ContentRegistry.shared.snapshot.program(id: "practice-visits")!
    }

    private func session(_ day: DayPlan, of program: ProgramDefinition, on day2: Date? = nil) throws -> SessionPlan {
        let store = ProgramProgressStore(backing: InMemoryProgramProgressBacking())
        store.activePlanID = program.id
        store.setStartDate(date(2026, 11, 2), for: program.id)
        return try XCTUnwrap(ProgramLibrary.plan(
            dayID: day.id, on: day2 ?? date(2026, 12, 30), store: store, weekPlans: nil, moves: nil, coach: nil
        ))
    }

    private func session(_ dayID: String) throws -> SessionPlan {
        try session(try XCTUnwrap(v3.day(id: dayID)), of: v3)
    }

    private func adjust(
        _ dayID: String, _ changes: [String: CoachWorkout.Change] = [:],
        add: [CoachWorkout.Block]? = nil, between: [CoachWorkout.Between]? = nil
    ) -> CoachWorkout {
        CoachWorkout(
            id: "2026-12-28-\(dayID)", date: "2026-12-28", adjusts: dayID,
            changes: changes.isEmpty ? nil : changes, add: add, between: between
        )
    }

    private func removing(_ slotIDs: [String]) -> [String: CoachWorkout.Change] {
        Dictionary(uniqueKeysWithValues: slotIDs.map { ($0, CoachWorkout.Change(remove: true)) })
    }

    /// "slot", "rest 60" or "between move", one word per item.
    private func shape(_ plan: SessionPlan) -> [String] {
        plan.items.map { item in
            if case .rest(let seconds) = item.prescription { return "rest \(seconds)" }
            if item.role == .restStretch { return "~\(item.exerciseID ?? "?")" }
            return item.slotID ?? item.exerciseID ?? "?"
        }
    }

    private func assertRestsSeparateWork(_ plan: SessionPlan, _ what: String, file: StaticString = #filePath, line: UInt = #line) {
        let rests = plan.items.map { item -> Bool in
            if case .rest = item.prescription { true } else { false }
        }
        XCTAssertNotEqual(rests.first, true, "\(what): opens with a rest \(shape(plan))", file: file, line: line)
        XCTAssertNotEqual(rests.last, true, "\(what): ends with a rest \(shape(plan))", file: file, line: line)
        XCTAssertFalse(zip(rests, rests.dropFirst()).contains { $0 && $1 }, "\(what): two rests in a row \(shape(plan))", file: file, line: line)
    }

    // MARK: - Leftover rests

    func testRemovingThursdaysHangsAndTrapLeavesOnlyTheRestsBetweenRounds() throws {
        let coach = adjust("thursday", removing(["pv-thursday-hang-max", "pv-thursday-trap", "pv-thursday-hang"]))
        let plan = coach.apply(to: try session("thursday"))

        XCTAssertEqual(shape(plan), ["pv-thursday-lat", "rest 60", "pv-thursday-lat", "rest 60", "pv-thursday-lat", "rest 60", "pv-thursday-lat"])
    }

    func testEveryRemovalFromEveryDayLeavesNoStrandedRest() throws {
        var checked = 0
        for program in programs {
            for day in program.days {
                let base = try session(day, of: program)
                // The program itself never strands one, so none may appear.
                assertRestsSeparateWork(base, "\(program.id) \(day.id)")
                let slotIDs = day.slots.map(\.rotation.id)
                guard !slotIDs.isEmpty else { continue }
                XCTAssertLessThan(slotIDs.count, 12, "every subset is tried")
                for mask in 1..<(1 << slotIDs.count) {
                    let removed = Set(slotIDs.indices.filter { mask & (1 << $0) != 0 }.map { slotIDs[$0] })
                    let plan = adjust(day.id, removing(removed.sorted())).apply(to: base)
                    let what = "\(program.id) \(day.id) without \(removed.sorted())"
                    assertRestsSeparateWork(plan, what)
                    XCTAssertEqual(
                        plan.items.filter { $0.role == .work }.map { "\($0.slotID ?? $0.exerciseID ?? "") \($0.progressionSet)" },
                        base.items.filter { $0.role == .work && !removed.contains($0.slotID ?? "") }
                            .map { "\($0.slotID ?? $0.exerciseID ?? "") \($0.progressionSet)" },
                        what
                    )
                    checked += 1
                }
            }
        }
        XCTAssertGreaterThan(checked, 400)
    }

    func testFewerRoundsOnAnySlotsLeaveNoStrandedRest() throws {
        for program in programs {
            for day in program.days {
                let base = try session(day, of: program)
                let slotIDs = day.slots.map(\.rotation.id)
                guard !slotIDs.isEmpty else { continue }
                for mask in 1..<(1 << slotIDs.count) {
                    let cut = slotIDs.indices.filter { mask & (1 << $0) != 0 }.map { slotIDs[$0] }
                    for rounds in [1, 2] {
                        let changes = Dictionary(uniqueKeysWithValues: cut.map { ($0, CoachWorkout.Change(rounds: rounds)) })
                        assertRestsSeparateWork(
                            adjust(day.id, changes).apply(to: base),
                            "\(program.id) \(day.id) \(cut) × \(rounds)"
                        )
                    }
                }
            }
        }
    }

    func testAChangeThatTakesNothingOutKeepsEveryItemWhereTheProgramHasIt() throws {
        for program in programs {
            for day in program.days {
                let base = try session(day, of: program)
                let changes = Dictionary(
                    day.slots.map { ($0.rotation.id, CoachWorkout.Change(note: "Easy.")) },
                    uniquingKeysWith: { first, _ in first }
                )
                guard !changes.isEmpty else { continue }
                XCTAssertEqual(adjust(day.id, changes).apply(to: base).items, base.items, "\(program.id) \(day.id)")
            }
        }
    }

    func testWhenTwoRestsMeetTheLongerStays() throws {
        func work(_ id: String) -> PlannedItem {
            PlannedItem(id: id, round: 0, role: .work, slotID: id, exerciseID: id, prescription: .tempo)
        }
        func rest(_ seconds: Int, _ id: String) -> PlannedItem {
            PlannedItem(id: id, round: 0, role: .rest, prescription: .rest(seconds: seconds))
        }
        for (first, second) in [(60, 120), (120, 60)] {
            var plan = try session("thursday")
            plan.items = [work("a"), rest(first, "r1"), work("b"), rest(second, "r2"), work("c")]

            XCTAssertEqual(shape(adjust("thursday", removing(["b"])).apply(to: plan)), ["a", "rest 120", "c"])
        }
    }

    // MARK: - Between rounds

    private let hold = CoachWorkout.Between(type: "move", move: "practice-fold-rest")

    func testBetweenTakesThePlaceOfTheStretchInTheMainRoundsOnly() throws {
        let base = try session("monday")
        let plan = adjust("monday", between: [hold, .init(type: "rest", seconds: 45)]).apply(to: base)

        let held = ["~practice-fold-rest", "rest 45"]
        var expected: [String] = []
        for item in shape(base) {
            if item == "~practice-long-hang" { expected += held } else { expected.append(item) }
        }
        XCTAssertEqual(shape(plan), expected)
        XCTAssertEqual(plan.items.filter { $0.role == .work }, base.items.filter { $0.role == .work })
        XCTAssertEqual(Set(plan.items.map(\.id)).count, plan.items.count)
        XCTAssertEqual(plan.items.first { $0.role == .restStretch }?.coachChanged, "Program: Long Hang")
        XCTAssertNil(plan.notes, "the program's line about the hang is gone")
        XCTAssertNotNil(base.notes)
    }

    func testBetweenFollowsTheMainRoundsAsTheyChange() throws {
        let main = ["pv-pri-squat", "pv-pri-press", "pv-pri-pull"]
        let more = adjust(
            "monday", Dictionary(uniqueKeysWithValues: main.map { ($0, CoachWorkout.Change(rounds: 4)) }),
            between: [hold]
        ).apply(to: try session("monday"))
        XCTAssertEqual(shape(more).filter { $0 == "~practice-fold-rest" }.count, 3)

        let fewer = adjust(
            "monday", Dictionary(uniqueKeysWithValues: main.map { ($0, CoachWorkout.Change(rounds: 2)) }),
            between: [hold]
        ).apply(to: try session("monday"))
        XCTAssertEqual(shape(fewer).filter { $0 == "~practice-fold-rest" }.count, 1)
        assertRestsSeparateWork(fewer, "two rounds")
    }

    func testBetweenOnThursdayKeepsTheRestInsideTheRound() throws {
        let plan = adjust("thursday", between: [hold]).apply(to: try session("thursday"))

        let round = ["pv-thursday-trap", "rest 60", "pv-thursday-lat"]
        let between = ["~practice-fold-rest"]
        XCTAssertEqual(
            Array(shape(plan)[2..<13]),
            round + between + round + between + round
        )
    }

    func testRegularRestsReplaceACoachsStretchWithoutStackingRests() throws {
        let plan = adjust("monday", between: [hold, .init(type: "rest", seconds: 45)])
            .apply(to: try session("monday"))
            .replacingRestStretchesWithRest(seconds: 90)

        assertRestsSeparateWork(plan, "regular rests")
        XCTAssertEqual(shape(plan).filter { $0 == "rest 90" }.count, 6)
        XCTAssertFalse(shape(plan).contains("rest 45"))
    }

    func testAnOrdinaryFileIsUnchangedAndTheFieldRoundTrips() throws {
        let plain = adjust("monday", removing(["pv-pri-squat"]))
        XCTAssertFalse(String(decoding: try JSONEncoder().encode(plain), as: UTF8.self).contains("between"))

        let coach = adjust("monday", between: [hold])
        XCTAssertEqual(try JSONDecoder().decode(CoachWorkout.self, from: JSONEncoder().encode(coach)), coach)
        XCTAssertNotEqual(coach.contentHash, adjust("monday", removing(["pv-pri-squat"])).contentHash)
        try coach.validate(program: v3)
    }

    func testBetweenIsRefusedWhereItCannotRun() throws {
        func refusal(_ coach: CoachWorkout, _ program: ProgramDefinition? = nil) -> CoachWorkout.ValidationError.Reason? {
            do {
                try coach.validate(program: program ?? v3)
                return nil
            } catch {
                return (error as? CoachWorkout.ValidationError)?.reason
            }
        }
        let main = ["pv-pri-squat", "pv-pri-press", "pv-pri-pull"]

        XCTAssertNil(refusal(adjust("monday", between: [hold])))
        XCTAssertEqual(refusal(adjust("monday", between: [])), .missingField)
        XCTAssertEqual(refusal(adjust("monday", between: [.init(type: "rest")])), .badRest)
        XCTAssertEqual(refusal(adjust("monday", between: [.init(type: "move")])), .missingField)
        XCTAssertEqual(refusal(adjust("monday", between: [.init(type: "move", move: "nope")])), .unknownMove)
        XCTAssertEqual(refusal(adjust("monday", between: [.init(type: "move", move: "dead-hang")])), .moveHasNoClock)
        XCTAssertEqual(refusal(adjust("monday", between: [.init(type: "hold")])), .unknownBlockType)
        XCTAssertEqual(refusal(adjust("sunday", between: [hold])), .fieldNotAllowed)
        XCTAssertEqual(refusal(adjust("monday", removing(main), between: [hold])), .badRounds)
        XCTAssertEqual(
            refusal(adjust("monday", Dictionary(uniqueKeysWithValues: main.map { ($0, .init(rounds: 1)) }), between: [hold])),
            .badRounds
        )

        let split = try XCTUnwrap(ContentRegistry.shared.snapshot.program(id: "practice-split"))
        XCTAssertEqual(refusal(adjust("ps-torso", between: [hold]), split), .fieldNotAllowed)

        var replacement = CoachWorkout(
            id: "x", date: "2026-12-28", title: "Hotel",
            blocks: [.init(type: "move", id: "walk", move: "bb-easy-walk")]
        )
        replacement.between = [hold]
        XCTAssertEqual(refusal(replacement), .fieldNotAllowed)
    }

    // MARK: - The catch-up circuit (rule 8)

    func testAnAddedBlockStandsInForThePriorityAccessories() throws {
        let base = try session("monday")
        let coach = adjust(
            "monday", removing(["pv-pri-erectors", "pv-pri-shoulders", "pv-pri-trunk"]),
            add: [.init(type: "sets", id: "catchup", rounds: 2, items: [
                .init(id: "pulldown", move: "bb-single-arm-kneeling-pulldown", reps: "8-12"),
                .init(id: "press", move: "dumbbell-shoulder-press", reps: "8-12"),
                .init(id: "rdl", move: "bb-romanian-deadlift", reps: "8-12"),
            ], between: [.init(type: "rest", seconds: 60)])]
        )
        try coach.validate(program: v3)
        let plan = coach.apply(to: base)

        let circuit = ["catchup-pulldown", "catchup-press", "catchup-rdl"]
        let main = Array(shape(base).prefix { !$0.hasPrefix("rest") })
        XCTAssertEqual(shape(plan), main + ["rest 90"] + circuit + ["rest 60"] + circuit)
        XCTAssertEqual(plan.items.filter { $0.role == .work }.count, 18)
        XCTAssertEqual(plan.roundPosition(ofRound: 5).label, "Round 1 of 2")
    }
}
