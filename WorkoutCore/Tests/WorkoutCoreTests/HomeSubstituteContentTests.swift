import XCTest
@testable import WorkoutCore

/// The authored home day: same shape as the Wednesday session it stands
/// in for, and no home load ever lands in a gym logbook.
final class HomeSubstituteContentTests: XCTestCase {
    private let snapshot = BundledContent.snapshot()

    private func program() throws -> ProgramDefinition {
        try XCTUnwrap(snapshot.program(id: "practice-visits"))
    }

    private func plan(_ dayID: String) throws -> SessionPlan {
        try XCTUnwrap(program().day(id: dayID)).plan(at: ProgramClock.Position(
            macrocycle: 1, wave: 1, weekInWave: 1, weekInCycle: 1, absoluteWave: 0,
            isTestWeek: false, isMobilityDeloadWeek: false, wavesPerCycle: 4
        ))
    }

    func testTheHomeDayHasWednesdaysShapeSlotForSlot() throws {
        let home = try plan("home-bonus-c"), wednesday = try plan("wednesday")
        XCTAssertEqual(home.roundStyle, wednesday.roundStyle)
        XCTAssertEqual(home.category, .strength)
        XCTAssertEqual(home.items.map(\.role), wednesday.items.map(\.role), "same stations, rounds and rests in the same order")
        XCTAssertEqual(home.items.map(\.round), wednesday.items.map(\.round))
        XCTAssertEqual(home.items.filter { $0.role == .work }.count, 21)
        XCTAssertEqual(
            home.items.filter { $0.role == .restStretch }.map(\.exerciseID),
            wednesday.items.filter { $0.role == .restStretch }.map(\.exerciseID),
            "the same between-round hip stretch"
        )
        for (homeItem, wedItem) in zip(home.items, wednesday.items) where homeItem.role == .work {
            XCTAssertEqual(homeItem.progressionGate, wedItem.progressionGate, "\(homeItem.id) gates progression like Wednesday")
            XCTAssertEqual(homeItem.progressionSetCount, wedItem.progressionSetCount)
        }
    }

    func testTheHomeLineupUsesTheHomeExercises() throws {
        let work = try plan("home-bonus-c").items.filter { $0.role == .work && $0.round == 1 }.compactMap(\.exerciseID)
        XCTAssertEqual(work, ["home-db-shoulder-press", "home-db-rfe-split-squat", "ring-pullup-feet-assisted"])
        let accessory = try plan("home-bonus-c").items.filter { $0.role == .work }.compactMap(\.exerciseID).suffix(6).prefix(3)
        XCTAssertEqual(Array(accessory), ["copenhagen-plank", "home-db-overhead-triceps-extension", "ring-hamstring-curl"])
    }

    func testEveryHomeExerciseOnlyNeedsGearAtHome() throws {
        let homeGear: Set<Equipment> = [.dumbbell, .kettlebell, .rings, .bodyweight, .bench]
        let program = try program()
        for id in try XCTUnwrap(program.day(id: "home-bonus-c")).referencedExerciseIDs {
            let exercise = try XCTUnwrap(snapshot.exercisesByID[id], id)
            XCTAssertTrue(exercise.equipment.isSubset(ofInventory: homeGear), "\(id) needs \(exercise.equipment)")
        }
    }

    /// The point of separate home entries: a load logged at home with a
    /// home dumbbell dial must never become a gym target. Any exercise that
    /// progresses by load and is used by the home day is used by no other
    /// day of any program.
    func testHomeLoadedExercisesAreUsedNowhereElse() throws {
        let homeDay = try XCTUnwrap(program().day(id: "home-bonus-c"))
        let loaded = homeDay.referencedExerciseIDs.filter { snapshot.exercisesByID[$0]?.progressionType == .load }
        XCTAssertFalse(loaded.isEmpty, "sanity: the home day has loaded exercises")
        for definition in snapshot.programs {
            for day in definition.days where !(definition.id == "practice-visits" && day.id == "home-bonus-c") {
                let shared = loaded.intersection(day.referencedExerciseIDs)
                XCTAssertTrue(shared.isEmpty, "\(definition.id)/\(day.id) shares loaded home exercises \(shared)")
            }
        }
    }

    func testNewHomeEntriesTeachTheMovement() throws {
        for id in ["home-db-shoulder-press", "home-db-rfe-split-squat", "ring-hamstring-curl", "home-db-overhead-triceps-extension"] {
            let exercise = try XCTUnwrap(snapshot.exercisesByID[id], id)
            XCTAssertGreaterThan(exercise.howTo?.count ?? 0, 60, "\(id) needs real execution text")
            // Every link was checked to resolve to a video of that
            // movement; the app plays it inline, so it must be the plain
            // watch form with an 11-character video id.
            if let url = exercise.demoURL {
                XCTAssertNotNil(url.range(of: #"^https://www\.youtube\.com/watch\?v=[A-Za-z0-9_-]{11}$"#,
                                          options: .regularExpression), "\(id): demo link must be a plain watch URL")
            }
            XCTAssertFalse(exercise.authorNote?.isEmpty ?? true, "\(id) says how to log it")
        }
    }

    func testEditionsAreBumpedSoTheLaptopCanOfferThem() throws {
        XCTAssertEqual(try program().version, DefinitionVersion("1.1"))
        let pack = try XCTUnwrap(BundledContent.definitionFiles().first { $0.name == "exercises-core.json" })
        XCTAssertEqual(try DefinitionHeader(data: pack.data)?.version, DefinitionVersion("2.0"))
    }
}
