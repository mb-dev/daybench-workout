import XCTest
@testable import WorkoutCore

/// The slot-major (straight sets) emission contract: all of one
/// exercise's sets back-to-back with rests, then the next exercise —
/// round numbers ARE set indices and deliberately repeat across slots.
final class SlotMajorEmissionTests: XCTestCase {
    private let bench = Exercise(id: "bench", name: "Bench Press", pattern: "Horizontal Press", category: .strength, load: [.total()])
    private let row = Exercise(id: "row", name: "Cable Row", pattern: "Row", category: .strength, load: [.total()])

    private func day(rest: Int? = 120) -> DayPlan {
        DayPlan(
            id: "push",
            name: "Push Day",
            category: .strength,
            roundStyle: .stations,
            ordering: .slotMajor,
            slots: [
                PlanSlot(rotation: SlotRotation(id: "p1", role: "Flat press", variants: ["bench"], scheme: RepScheme(rounds: 4, reps: 8...12))),
                PlanSlot(rotation: SlotRotation(id: "p2", role: "Row", variants: ["row"], scheme: RepScheme(rounds: 3, reps: 10...15))),
            ],
            restBetweenRoundsSeconds: rest
        )
    }

    private func plan(rest: Int? = 120) -> SessionPlan {
        day(rest: rest).plan(
            at: ProgramClock.Position(macrocycle: 1, wave: 1, weekInWave: 1, weekInCycle: 1, absoluteWave: 0, isTestWeek: false, isMobilityDeloadWeek: false),
            lookup: { ["bench": self.bench, "row": self.row][$0] }
        )
    }

    func testSetsRunSlotMajorWithRestsBetween() {
        let plan = plan()
        XCTAssertEqual(plan.ordering, .slotMajor)
        XCTAssertEqual(
            plan.items.map { "\($0.role == .rest ? "rest" : $0.exerciseID ?? "?")\($0.role == .work ? "-s\($0.round)" : "")" },
            [
                "bench-s1", "rest", "bench-s2", "rest", "bench-s3", "rest", "bench-s4", "rest",
                "row-s1", "rest", "row-s2", "rest", "row-s3",
            ],
            "each exercise's sets back-to-back, rest after every set except the day's last"
        )
        for item in plan.items where item.role == .work {
            guard case .effort = item.prescription else {
                return XCTFail("straight sets carry .effort prescriptions, got \(item.prescription)")
            }
        }
    }

    func testEveryWorkItemWalksAsItsOwnStep() {
        let groups = StepGroups.groups(for: plan())
        XCTAssertEqual(groups.count, plan().items.count, "no stations rounds — every item is a single step")
        for group in groups {
            if case .stations = group {
                XCTFail("slot-major must never form a stations round")
            }
        }
    }

    func testStationLineupStillYieldsOneItemPerSlot() {
        let lineup = plan().stationLineup
        XCTAssertEqual(lineup.map(\.exerciseID), ["bench", "row"], "configure/detail surfaces still see one entry per slot")
    }

    func testGuidanceTextReadsSetsByExercise() {
        let plan = plan()
        let firstBench = plan.items.first { $0.role == .work }!
        XCTAssertTrue(plan.guidanceText(for: firstBench)?.contains("4 sets of 8–12") == true,
                      "guidance counts the slot's sets: \(plan.guidanceText(for: firstBench) ?? "nil")")
    }

    func testNoRestConfiguredMeansNoRestItems() {
        XCTAssertFalse(plan(rest: nil).items.contains { $0.role == .rest })
    }

    func testRoundMajorEmissionUnchangedByOrderingDefault() {
        let roundMajor = DayPlan(
            id: "push",
            name: "Push Day",
            category: .strength,
            roundStyle: .stations,
            slots: [
                PlanSlot(rotation: SlotRotation(id: "p1", role: "Flat press", variants: ["bench"], scheme: RepScheme(rounds: 4, reps: 8...12))),
                PlanSlot(rotation: SlotRotation(id: "p2", role: "Row", variants: ["row"], scheme: RepScheme(rounds: 3, reps: 10...15))),
            ],
            restBetweenRoundsSeconds: 120
        )
        let plan = roundMajor.plan(
            at: ProgramClock.Position(macrocycle: 1, wave: 1, weekInWave: 1, weekInCycle: 1, absoluteWave: 0, isTestWeek: false, isMobilityDeloadWeek: false),
            lookup: { ["bench": self.bench, "row": self.row][$0] }
        )
        XCTAssertEqual(
            plan.items.prefix(3).map { $0.exerciseID ?? "rest" },
            ["bench", "row", "rest"],
            "round-major still visits every station before resting"
        )
    }
}
