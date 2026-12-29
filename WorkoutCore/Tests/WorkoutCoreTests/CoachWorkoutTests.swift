import XCTest
@testable import WorkoutCore

/// The coach layer: dated workout files that adjust or replace the
/// program's session.
final class CoachWorkoutTests: XCTestCase {
    private let calendar = Calendar.mondayFirst
    private let programID = "practice-visits"

    private func date(_ year: Int, _ month: Int, _ day: Int) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: 12))!
    }

    private var program: ProgramDefinition {
        ContentRegistry.shared.snapshot.program(id: programID)!
    }

    private var programStore: ProgramProgressStore {
        let store = ProgramProgressStore(backing: InMemoryProgramProgressBacking())
        store.activePlanID = programID
        store.setStartDate(date(2026, 11, 2), for: programID)
        return store
    }

    private func coachStore(_ workouts: [CoachWorkout] = [], now: Date? = nil) throws -> CoachWorkoutStore {
        let store = CoachWorkoutStore(backing: InMemoryCoachWorkoutBacking())
        let result = store.sync(
            offered: try workouts.map { try JSONEncoder().encode($0) }, skipped: [],
            program: program, now: now ?? date(2026, 12, 23)
        )
        XCTAssertEqual(result.refused, [])
        return store
    }

    private func wednesday(_ coach: CoachWorkoutStore?, on day: Date? = nil) throws -> SessionPlan {
        try XCTUnwrap(ProgramLibrary.plan(
            dayID: "wednesday", on: day ?? date(2026, 12, 30), store: programStore,
            weekPlans: nil, moves: nil, coach: coach
        ))
    }

    private func adjust(
        _ changes: [String: CoachWorkout.Change] = [:], add: [CoachWorkout.Block]? = nil, date: String = "2026-12-30"
    ) -> CoachWorkout {
        CoachWorkout(
            id: "\(date)-bonus-c", date: date, why: "Shoulder was sore.", adjusts: "wednesday",
            changes: changes.isEmpty ? nil : changes, add: add
        )
    }

    private func sets(_ id: String, rounds: Int, _ items: [CoachWorkout.Item], between: [CoachWorkout.Between]? = nil) -> CoachWorkout.Block {
        CoachWorkout.Block(type: "sets", id: id, rounds: rounds, items: items, between: between)
    }

    private func replacement(
        date: String = "2026-12-29", replaces: String? = "monday", blocks: [CoachWorkout.Block]? = nil
    ) -> CoachWorkout {
        CoachWorkout(
            id: "\(date)-hotel-push", date: date, why: "Travelling.", title: "Hotel Push", place: "Hotel gym",
            category: "strength", style: "stations", replaces: replaces,
            blocks: blocks ?? [
                sets("main", rounds: 3, [
                    .init(id: "press", move: "bb-machine-chest-press", reps: "10-12",
                          load: .init(field: "total", value: 50, unit: .lbs), note: "Lower for 3 seconds.",
                          swaps: ["bb-cable-chest-fly"]),
                    .init(id: "row", move: "bb-machine-row", reps: "8-12"),
                ], between: [.init(type: "rest", seconds: 90)]),
                .init(type: "rest", id: "pause", seconds: 60),
                .init(type: "move", id: "walk", move: "bb-easy-walk"),
            ]
        )
    }

    private func items(_ plan: SessionPlan, _ slotID: String) -> [PlannedItem] {
        plan.items.filter { $0.slotID == slotID }
    }

    private func assertUniqueIDsAndContinuousRounds(_ plan: SessionPlan, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(Set(plan.items.map(\.id)).count, plan.items.count, "item ids", file: file, line: line)
        let rounds = Set(plan.items.filter { $0.round > 0 }.map(\.round))
        XCTAssertEqual(rounds, Set(1...max(rounds.count, 1)), "round numbers", file: file, line: line)
    }

    // MARK: - Validation

    private func reason(_ workout: CoachWorkout, fileName: String? = nil) -> CoachWorkout.ValidationError.Reason? {
        do {
            try workout.validate(program: program, fileName: fileName)
            return nil
        } catch {
            return (error as? CoachWorkout.ValidationError)?.reason
        }
    }

    func testAWorkoutForAGymRefusesWhatThatGymCannotDo() throws {
        let hotel = Gym(
            id: "hotel", name: "Hotel",
            racks: [WeightRack(id: "db", name: "Dumbbells", kind: .dumbbell, sizes: [10, 20, 30])],
            equipment: [.bench]
        )
        func refusal(gym: String, _ move: String, load: Double?) -> CoachWorkout.ValidationError.Reason? {
            var workout = replacement(blocks: [sets("main", rounds: 3, [
                .init(id: "one", move: move, reps: "8-12",
                      load: load.map { .init(field: "total", value: $0, unit: .lbs) }),
            ])])
            workout.gym = gym
            do {
                try workout.validate(program: program, gyms: { $0 == hotel.id ? hotel : nil })
                return nil
            } catch {
                return (error as? CoachWorkout.ValidationError)?.reason
            }
        }

        XCTAssertNil(refusal(gym: "hotel", "chest-supported-db-row", load: 30))
        XCTAssertEqual(refusal(gym: "hotel", "chest-supported-db-row", load: 50), .loadNotAtGym)
        XCTAssertEqual(refusal(gym: "hotel", "barbell-deadlift", load: nil), .moveNotAtGym)
        XCTAssertEqual(refusal(gym: "nowhere", "chest-supported-db-row", load: nil), .unknownGym)
    }

    func testBothFormsPass() throws {
        try replacement().validate(program: program, fileName: "2026-12-29-hotel-push")
        try adjust(
            [
                "pv-c-press": .init(rounds: 2, note: "Stop if it pinches."),
                "pv-c-legs": .init(reps: "10-12"),
                "pv-c-triceps": .init(remove: true),
            ],
            add: [sets("extra", rounds: 2, [.init(id: "curl", move: "bb-ez-bar-curl", reps: "10-15")])]
        ).validate(program: program)
    }

    func testEveryRefusal() {
        func edited(_ base: CoachWorkout, _ edit: (inout CoachWorkout) -> Void) -> CoachWorkout {
            var workout = base
            edit(&workout)
            return workout
        }
        func oneItem(_ item: CoachWorkout.Item, rounds: Int = 3) -> CoachWorkout {
            replacement(blocks: [sets("main", rounds: rounds, [item])])
        }
        func change(_ slot: String, _ change: CoachWorkout.Change) -> CoachWorkout { adjust([slot: change]) }
        let good = change("pv-c-legs", .init(reps: "10-12"))
        let press = "bb-machine-chest-press"
        typealias Case = (CoachWorkout, CoachWorkout.ValidationError.Reason)
        let cases: [Case] = [
            (edited(good) { $0.kind = "program" }, .wrongKind),
            (edited(good) { $0.schemaVersion = 2 }, .unsupportedSchemaVersion),
            (edited(good) { $0.id = "a b" }, .badID),
            (edited(good) { $0.date = "2026-02-30" }, .badDate),
            (edited(good) { $0.blocks = replacement().blocks }, .bothChangesAndBlocks),
            (edited(good) { $0.changes = nil }, .emptyWorkout),
            (edited(good) { $0.title = "No" }, .fieldNotAllowed),
            (edited(good) { $0.adjusts = nil }, .missingField),
            (edited(good) { $0.adjusts = "someday" }, .unknownDay),
            (edited(replacement()) { $0.replaces = "someday" }, .unknownDay),
            (edited(replacement()) { $0.title = " " }, .missingField),
            (edited(replacement()) { $0.category = "nope" }, .unknownValue),
            (edited(replacement()) { $0.style = "nope" }, .unknownValue),
            (edited(replacement()) { $0.blocks = [] }, .emptyWorkout),
            (change("nope", .init(reps: "5")), .unknownSlot),
            (change("pv-c-legs", .init(move: "not-a-move")), .unknownMove),
            (change("pv-c-legs", .init(reps: "12-10")), .badReps),
            (change("pv-c-legs", .init(rounds: 0)), .badRounds),
            (change("pv-c-legs", .init(load: .init(field: "plates", value: 1, unit: .lbs))), .unknownLoadField),
            (change("pv-c-legs", .init(load: .init(field: "air", value: 25, unit: .lbs))), .loadFieldNotOnMove),
            (change("pv-c-legs", .init(load: .init(field: "iron", value: 0, unit: .lbs))), .loadNotPositive),
            (change("pv-c-legs", .init(rounds: 3, sets: [.init(reps: "8")])), .setCountMismatch),
            (change("pv-c-curl", .init(rounds: 2, ramp: true)), .rampMisuse),
            (change("pv-c-legs", .init(reps: "8", remove: true)), .fieldNotAllowed),
            (oneItem(.init(id: "a", move: press, reps: "8", sets: [.init(reps: "8")])), .fieldNotAllowed),
            (oneItem(.init(id: "a", move: press, sets: [.init(reps: "8")])), .setCountMismatch),
            (oneItem(.init(id: "a", move: press)), .badReps),
            (oneItem(.init(id: "a", move: press, reps: "8", ramp: true), rounds: 2), .rampMisuse),
            (replacement(blocks: [sets("main", rounds: 1, [.init(id: "a", move: press, reps: "8"), .init(id: "a", move: press, reps: "8")])]), .duplicateID),
            (replacement(blocks: [.init(type: "rest", id: "a", seconds: 5), .init(type: "rest", id: "a", seconds: 5)]), .duplicateID),
            (replacement(blocks: [.init(type: "rest", id: "a")]), .badRest),
            (replacement(blocks: [.init(type: "move", id: "a", move: press)]), .moveHasNoClock),
            (replacement(blocks: [.init(type: "nope", id: "a")]), .unknownBlockType),
        ]
        for (index, (workout, expected)) in cases.enumerated() {
            XCTAssertEqual(reason(workout), expected, "case \(index)")
        }
        XCTAssertEqual(reason(good, fileName: "other"), .idDiffersFromFileName)
        XCTAssertThrowsError(try good.validate(program: nil))
    }

    func testDecodesTheFileFormat() throws {
        let json = """
        {"schemaVersion":1,"kind":"workout","id":"2026-12-30-bonus-c","date":"2026-12-30","adjusts":"wednesday",
         "why":"Sore.","changes":{"pv-c-press":{"rounds":2,"load":{"field":"air","value":25,"unit":"lbs"}},
         "pv-c-triceps":{"remove":true}},
         "add":[{"type":"sets","id":"extra","rounds":2,"items":[{"id":"curl","move":"bb-ez-bar-curl","reps":"10-15"}]}]}
        """
        let workout = try JSONDecoder().decode(CoachWorkout.self, from: Data(json.utf8))
        try workout.validate(program: program)
        XCTAssertEqual(workout.changes?["pv-c-press"]?.load?.value, 25)
        XCTAssertFalse(workout.isReplacement)
    }

    func testSnapshotsFromBeforeTheCoachLayerStillDecode() throws {
        let plan = try wednesday(nil)
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(plan)) as? [String: Any])
        for key in ["workoutID", "workoutHash", "why", "place", "coachNotices"] { XCTAssertNil(json[key]) }
        json["items"] = (json["items"] as? [[String: Any]])?.map { item in
            item.filter { !["prescribedLoad", "setNumber", "coachChanged"].contains($0.key) }
        }
        let decoded = try JSONDecoder().decode(SessionPlan.self, from: JSONSerialization.data(withJSONObject: json))
        XCTAssertEqual(decoded, plan)
    }

    // MARK: - No coach file

    func testAnEmptyStoreResolvesEveryDayExactlyAsBefore() throws {
        let empty = try coachStore()
        let store = programStore
        for offset in 0..<14 {
            let day = calendar.date(byAdding: .day, value: offset, to: date(2026, 12, 21))!
            let without = ProgramLibrary.plan(on: day, store: store, weekPlans: nil, moves: nil, coach: nil)
            let with = ProgramLibrary.plan(on: day, store: store, weekPlans: nil, moves: nil, coach: empty)
            XCTAssertEqual(with, without)
            for programDay in program.days {
                XCTAssertEqual(
                    ProgramLibrary.plan(dayID: programDay.id, on: day, store: store, weekPlans: nil, moves: nil, coach: empty),
                    ProgramLibrary.plan(dayID: programDay.id, on: day, store: store, weekPlans: nil, moves: nil, coach: nil)
                )
            }
        }
    }

    // MARK: - Adjust

    func testChangesKeepTheProgramsIdentity() throws {
        let base = try wednesday(nil)
        let workout = adjust([
            "pv-c-press": .init(rounds: 2, load: .init(field: "air", value: 25, unit: .lbs), note: "Stop if it pinches."),
            "pv-c-legs": .init(reps: "10-12"),
        ])
        let plan = try wednesday(try coachStore([workout]))

        XCTAssertEqual(plan.dayID, "wednesday")
        XCTAssertEqual(plan.workoutID, workout.id)
        XCTAssertEqual(plan.workoutHash, workout.contentHash)
        XCTAssertEqual(plan.why, "Shoulder was sore.")
        XCTAssertNil(plan.place)
        XCTAssertEqual(items(plan, "pv-c-press").count, 2)
        XCTAssertEqual(items(plan, "pv-c-press").map(\.prescribedLoad?.value), [25, 25])
        XCTAssertEqual(items(plan, "pv-c-legs").map(\.prescription.effortRange), [10...12, 10...12, 10...12, 10...12])
        XCTAssertNotNil(items(plan, "pv-c-press").first?.coachChanged)
        XCTAssertEqual(plan.coachNote(for: items(plan, "pv-c-press")[0]), "Stop if it pinches.")
        // Untouched slots are the program's, item for item.
        XCTAssertEqual(items(plan, "pv-c-pull"), items(base, "pv-c-pull"))
        XCTAssertEqual(items(plan, "pv-c-curl"), items(base, "pv-c-curl"))
        assertUniqueIDsAndContinuousRounds(plan)
    }

    func testAChangeToSetsOrLoadsDropsTheProgramsCue() throws {
        let base = try wednesday(nil)
        let cue = try XCTUnwrap(base.guidanceText(for: items(base, "pv-c-press")[0]))
        XCTAssertTrue(cue.contains("every set"), cue)
        let load = CoachWorkout.Load(field: "air", value: 25, unit: .lbs)
        let dropping: [CoachWorkout.Change] = [
            .init(rounds: 2), .init(load: load), .init(sets: [.init(load: load), .init(load: load)]), .init(ramp: true),
        ]
        for change in dropping {
            let plan = adjust(["pv-c-press": change]).apply(to: base)
            let first = items(plan, "pv-c-press")[0]
            let text = try XCTUnwrap(plan.guidanceText(for: first))
            XCTAssertFalse(text.contains("every set"), text)
            XCTAssertTrue(text.contains("\(items(plan, "pv-c-press").count)×7–9"), text)
            XCTAssertTrue(text.contains("wave \(plan.wave)/"), text)
        }
        for change in [CoachWorkout.Change(reps: "10-12"), CoachWorkout.Change(note: "Easy.")] {
            let plan = adjust(["pv-c-press": change]).apply(to: base)
            let text = try XCTUnwrap(plan.guidanceText(for: items(plan, "pv-c-press")[0]))
            XCTAssertTrue(text.contains("every set"), text)
        }
    }

    func testMoreRoundsAddOnlyThatSlot() throws {
        let plan = try wednesday(try coachStore([adjust(["pv-c-legs": .init(rounds: 5)])]))
        XCTAssertEqual(items(plan, "pv-c-legs").map(\.round), [1, 2, 3, 4, 5])
        XCTAssertEqual(items(plan, "pv-c-legs").map(\.progressionSet), [1, 2, 3, 4, 5])
        XCTAssertEqual(items(plan, "pv-c-pull").map(\.round), [1, 2, 3, 4])
        // The accessory block moves down but keeps counting its own sets.
        let base = try wednesday(nil)
        XCTAssertEqual(items(plan, "pv-c-curl").map(\.round), [6, 7, 8])
        XCTAssertEqual(items(plan, "pv-c-curl").map(\.progressionSet), items(base, "pv-c-curl").map(\.progressionSet))
        XCTAssertEqual(plan.roundBlocks, [[1, 2, 3, 4, 5], [6, 7, 8]])
        assertUniqueIDsAndContinuousRounds(plan)
    }

    func testAMoveOutsideThePoolReplacesTheSlotsMove() throws {
        let plan = try wednesday(try coachStore([adjust([
            "pv-c-curl": .init(move: "bb-ez-bar-curl"),
        ])]))
        let curls = items(plan, "pv-c-curl")
        XCTAssertEqual(curls.map(\.exerciseID), ["bb-ez-bar-curl", "bb-ez-bar-curl", "bb-ez-bar-curl"])
        XCTAssertTrue(curls[0].swapPool.contains("bb-ez-bar-curl"))
        XCTAssertTrue(curls[0].coachChanged?.hasPrefix("Program: ") == true)
    }

    func testRemoveAndAdd() throws {
        let plan = try wednesday(try coachStore([adjust(
            ["pv-c-triceps": .init(remove: true)],
            add: [sets("extra", rounds: 2, [.init(id: "curl", move: "bb-ez-bar-curl", reps: "10-15")])]
        )]))
        XCTAssertTrue(items(plan, "pv-c-triceps").isEmpty)
        XCTAssertEqual(items(plan, "extra-curl").map(\.progressionSet), [1, 2])
        XCTAssertEqual(items(plan, "extra-curl").map(\.coachChanged), ["Added to the program", "Added to the program"])
        XCTAssertEqual(plan.coachNotices?.count, 1)
        assertUniqueIDsAndContinuousRounds(plan)
    }

    func testASlotTheProgramNoLongerHasIsSkippedAndSaid() throws {
        // Validated against an older program, then the program changed.
        let workout = adjust(["gone": .init(reps: "5"), "pv-c-legs": .init(reps: "5")])
        let plan = workout.apply(to: try wednesday(nil))
        XCTAssertEqual(items(plan, "pv-c-legs").first?.prescription.effortRange, 5...5)
        XCTAssertEqual(plan.coachNotices, ["The program no longer has \"gone\", so that change was skipped."])
    }

    func testWithdrawingTheFileGivesBackTheProgramsSession() throws {
        let coach = try coachStore([adjust(["pv-c-legs": .init(reps: "5")])])
        XCTAssertNotEqual(try wednesday(coach), try wednesday(nil))
        _ = coach.sync(offered: [], skipped: [], program: program, now: date(2026, 12, 23))
        XCTAssertEqual(try wednesday(coach), try wednesday(nil))
    }

    // MARK: - Compile

    func testReplacementCompiles() throws {
        let workout = replacement()
        let plan = workout.sessionPlan(program: program, position: ProgramLibrary.clock(store: programStore).position(on: date(2026, 12, 29), calendar: calendar))
        XCTAssertEqual(plan.dayID, "coach-2026-12-29-hotel-push")
        XCTAssertEqual(plan.name, "Hotel Push")
        XCTAssertEqual(plan.place, "Hotel gym")
        XCTAssertEqual(plan.programID, programID)
        XCTAssertEqual(plan.standsInForDayID, "monday")
        XCTAssertEqual(items(plan, "main-press").map(\.round), [1, 2, 3])
        XCTAssertEqual(items(plan, "main-press").first?.swapPool, ["bb-machine-chest-press", "bb-cable-chest-fly"])
        XCTAssertEqual(plan.items.filter { $0.role == .rest }.count, 3, "two between rounds and the block pause")
        XCTAssertEqual(plan.items.last?.exerciseID, "bb-easy-walk")
        XCTAssertEqual(plan.items.last?.prescription, .timed)
        assertUniqueIDsAndContinuousRounds(plan)
    }

    func testStraightSetsPerSetValuesRampAndASecondBlock() throws {
        let workout = replacement(blocks: [
            sets("a", rounds: 3, [.init(id: "squat", move: "bb-hack-squat", reps: "8", ramp: true)]),
            sets("b", rounds: 2, [.init(id: "press", move: "bb-machine-chest-press", sets: [
                .init(reps: "12", load: .init(field: "total", value: 30, unit: .lbs)),
                .init(reps: "8", load: .init(field: "total", value: 40, unit: .lbs)),
            ])]),
        ])
        try workout.validate(program: program)
        let plan = workout.sessionPlan(program: program, position: ProgramLibrary.clock(store: programStore).position(on: date(2026, 12, 29), calendar: calendar))
        XCTAssertEqual(items(plan, "a-squat").map(\.progressionGate), [.topSet, .topSet, .topSet])
        XCTAssertEqual(items(plan, "b-press").map(\.round), [4, 5])
        XCTAssertEqual(items(plan, "b-press").map(\.progressionSet), [1, 2])
        XCTAssertEqual(items(plan, "b-press").map(\.prescribedLoad?.value), [30, 40])
        XCTAssertEqual(items(plan, "b-press").map(\.prescription.effortRange), [12...12, 8...8])
        XCTAssertEqual(plan.roundBlocks, [[1, 2, 3], [4, 5]])
    }

    // MARK: - Store and order

    func testStoreKeepsTheLastGoodVersionAndWithdraws() throws {
        let coach = try coachStore([replacement()])
        var bad = replacement()
        bad.blocks = [.init(type: "nope", id: "a")]
        var result = coach.sync(
            offered: [try JSONEncoder().encode(bad), try JSONEncoder().encode(adjust(["pv-c-legs": .init(reps: "5")]))],
            skipped: [], program: program, now: date(2026, 12, 23)
        )
        XCTAssertEqual(result.refused.count, 1)
        XCTAssertTrue(result.refused[0].contains("2026-12-29-hotel-push"))
        XCTAssertEqual(coach.all.count, 2)
        XCTAssertEqual(coach.workout(id: replacement().id)?.blocks?.count, 3, "the last good version")

        result = coach.sync(offered: [], skipped: [replacement().id], program: program, now: date(2026, 12, 23))
        XCTAssertEqual(coach.all.map(\.id), [replacement().id], "unreadable is kept, absent is withdrawn")
    }

    func testStoreKeepsItsWindow() throws {
        let coach = try coachStore([
            replacement(date: "2026-12-08"), replacement(date: "2026-12-09"),
            replacement(date: "2027-01-20"), replacement(date: "2027-01-21"),
        ])
        XCTAssertEqual(coach.all.map(\.date), ["2026-12-09", "2027-01-20"])
    }

    func testOneWorkoutPerDate() throws {
        let coach = try coachStore([replacement()])
        var other = replacement()
        other.id = "another"
        let result = coach.sync(
            offered: [try JSONEncoder().encode(replacement()), try JSONEncoder().encode(other)],
            skipped: [], program: program, now: date(2026, 12, 23)
        )
        XCTAssertEqual(result.refused.count, 1)
        XCTAssertEqual(coach.all.map(\.id), [replacement().id])
    }

    func testCoachIsAboveTheProgramAndBelowTheAthlete() throws {
        let store = programStore
        let coach = try coachStore([replacement()])
        let day = date(2026, 12, 29)
        func plan() -> SessionPlan {
            ProgramLibrary.plan(on: day, store: store, weekPlans: nil, moves: nil, coach: coach)
        }
        XCTAssertEqual(plan().dayID, "coach-2026-12-29-hotel-push")
        XCTAssertNil(ProgramLibrary.dayOffReason(on: day, store: store, weekPlans: nil, coach: coach))
        XCTAssertEqual(
            ProgramLibrary.todayPlans(on: day, store: store, weekPlans: nil, moves: nil, coach: coach).primary.dayID,
            "coach-2026-12-29-hotel-push"
        )
        coach.setUsesProgramVersion(true, of: replacement().id)
        XCTAssertEqual(plan().dayID, "tuesday")
        coach.setUsesProgramVersion(false, of: replacement().id)
        XCTAssertEqual(plan().dayID, "coach-2026-12-29-hotel-push")
    }

    func testDoneEarlyIsNotOfferedAgain() throws {
        let coach = try coachStore([replacement()])
        coach.noteCompleted([(replacement().id, date(2026, 12, 29))])
        XCTAssertNotNil(coach.workout(on: date(2026, 12, 29)), "done on its own date stays shown")
        coach.noteCompleted([(replacement().id, date(2026, 12, 27))])
        XCTAssertNil(coach.workout(on: date(2026, 12, 29)))
        XCTAssertTrue(coach.upcoming(from: date(2026, 12, 28)).isEmpty)
        coach.noteCompleted([])
        XCTAssertEqual(coach.upcoming(from: date(2026, 12, 28)).count, 1)
    }

    func testAReplacementHasNoWaveText() throws {
        let plan = ProgramLibrary.plan(on: date(2026, 12, 29), store: programStore, weekPlans: nil, moves: nil, coach: try coachStore([replacement()]))
        XCTAssertFalse(plan.name.contains("Wave"))
        for item in plan.items where item.role == .work && item.slotID != nil {
            XCTAssertFalse((plan.guidanceText(for: item) ?? "").localizedCaseInsensitiveContains("wave"))
        }
    }

    // MARK: - Review

    func testReviewWarnsWithoutRefusing() {
        let workout = replacement(blocks: [
            sets("a", rounds: 16, [.init(id: "press", move: "incline-dumbbell-press", reps: "8", load: .init(field: "total", value: 51, unit: .lbs))]),
        ])
        let plan = workout.sessionPlan(program: program, position: ProgramLibrary.clock(store: programStore).position(on: date(2026, 12, 29), calendar: calendar))
        var other = replacement()
        other.id = "another"
        let warnings = CoachWorkoutReview.warnings(
            for: workout, plan: plan,
            lastLogged: ["incline-dumbbell-press": [LoggedSetField.totalLoadID: .init(value: 40, unit: .lbs)]],
            others: [other]
        )
        XCTAssertEqual(warnings.count, 4, "\(warnings)")
    }
}
