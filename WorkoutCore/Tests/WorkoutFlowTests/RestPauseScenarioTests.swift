import XCTest
import SwiftData
@testable import WorkoutFlow
@testable import WorkoutCore

/// Rest-pause end-to-end: one RP event per slot, first mini-set + total
/// both logged, and the program's logbook rule as the computed
/// target — beat the total at the same load; the load moves ONLY when
/// the first mini-set topped its range, and the total rebuilds.
@MainActor
final class RestPauseScenarioTests: XCTestCase {
    private let press = Exercise(id: "rp-press", name: "Cable Chest Press", pattern: "Horizontal Press", category: .strength, load: [.total()])
    private let squat = Exercise(id: "rp-squat", name: "Heels-Elevated Squat", pattern: "Squat", category: .strength, load: [.total()])

    private func day() -> DayPlan {
        DayPlan(
            id: "rp-day",
            name: "RP Day",
            category: .strength,
            roundStyle: .stations,
            ordering: .slotMajor,
            slots: [
                PlanSlot(rotation: SlotRotation(
                    id: "rp1", role: "Chest",
                    variants: ["rp-press"],
                    scheme: RepScheme(rounds: 1, reps: 18...30, restPauseFirstSet: 8...12)
                )),
                PlanSlot(rotation: SlotRotation(
                    id: "rp2", role: "Quads",
                    variants: ["rp-squat"],
                    scheme: RepScheme(rounds: 2, reps: 5...7, setShapes: [
                        SetShape(reps: 5...7, note: "top set"),
                        SetShape(reps: 12...14, loadFactor: 0.8, note: "backoff"),
                    ])
                )),
            ],
            restBetweenRoundsSeconds: 60
        )
    }

    private func plan() -> SessionPlan {
        day().plan(
            at: ProgramClock.Position(macrocycle: 1, wave: 1, weekInWave: 1, weekInCycle: 1, absoluteWave: 0, isTestWeek: false, isMobilityDeloadWeek: false),
            lookup: { ["rp-press": self.press, "rp-squat": self.squat][$0] }
        )
    }

    private func makeEngine(context: ModelContext, clock: WorkoutClock) -> SessionEngine {
        let engine = SessionEngine(clock: clock)
        engine.modelContext = context
        return engine
    }

    private func runSession(context: ModelContext, clock: ManualClock, pressLoad: Double, first: Double, total: Double) throws {
        let engine = makeEngine(context: context, clock: clock)
        XCTAssertTrue(engine.start(plan: plan()))
        while engine.phase != .complete {
            switch engine.phase {
            case .exercise:
                let item = try XCTUnwrap(engine.currentItem)
                if case .restPause = item.prescription {
                    engine.setLoad(pressLoad, field: LoggedSetField.totalLoadID, for: item.id)
                    engine.setFirstSetEffort(first, for: item.id)
                    engine.setEffort(total, for: item.id)
                } else {
                    engine.setLoad(135, field: LoggedSetField.totalLoadID, for: item.id)
                    engine.setEffort(8, for: item.id)
                }
                engine.confirmEntry(for: item)
            case .rest:
                clock.advance(by: 61)
                engine.tick()
            default:
                engine.skipCurrentStep()
            }
        }
        XCTAssertTrue(engine.finish())
        clock.advance(by: 2 * 86_400)
    }

    func testRestPauseEmissionAndLogging() throws {
        let context = ModelContext(makeInMemoryModelContainer())
        let clock = ManualClock(now: Date(timeIntervalSince1970: 1_700_000_000))

        let sessionPlan = plan()
        let rpItems = sessionPlan.items.filter { $0.prescription.isRestPause }
        XCTAssertEqual(rpItems.count, 1, "a rest-pause slot is ONE event")
        let quadSets = sessionPlan.items.filter { $0.role == .work && $0.slotID == "rp2" }
        XCTAssertEqual(quadSets.count, 2)
        XCTAssertEqual(quadSets.last?.loadFactor, 0.8)

        try runSession(context: context, clock: clock, pressLoad: 85, first: 9, total: 16)

        let sessions = try context.fetch(FetchDescriptor<WorkoutSession>())
        let sets = try XCTUnwrap(sessions.first).rounds.flatMap(\.sets)
        let rpSet = try XCTUnwrap(sets.first { $0.exerciseID == "rp-press" })
        XCTAssertEqual(rpSet.reps, 16, "the TOTAL is the logged effort")
        XCTAssertEqual(rpSet.fields.first { $0.id == LoggedSetField.firstSetRepsID }?.numberValue, 9, "the first mini-set rides along as the progression gate")
    }

    func testTotalProgressesAtSameLoadUntilFirstSetTopsRange() throws {
        let context = ModelContext(makeInMemoryModelContainer())
        let clock = ManualClock(now: Date(timeIntervalSince1970: 1_700_000_000))

        // Exposure 1: first set 9 (inside 8-12), total 16.
        try runSession(context: context, clock: clock, pressLoad: 85, first: 9, total: 16)

        let second = makeEngine(context: context, clock: clock)
        XCTAssertTrue(second.start(plan: plan()))
        let item = try XCTUnwrap(second.currentItem)
        var target = second.targets.target(for: item, exercise: press)
        XCTAssertEqual(target.loadValue, 85, "first set inside the range keeps the load")
        XCTAssertEqual(target.effortValue, 18, "beat the total: 16+1 clamps up to the range floor 18")
        _ = second.finish()

        // Exposure 2: first set hits the top (12) — next time the load
        // moves and the total rebuilds from the bottom of its range.
        try runSession(context: context, clock: clock, pressLoad: 85, first: 12, total: 24)
        let third = makeEngine(context: context, clock: clock)
        XCTAssertTrue(third.start(plan: plan()))
        let thirdItem = try XCTUnwrap(third.currentItem)
        target = third.targets.target(for: thirdItem, exercise: press)
        XCTAssertEqual(target.loadValue, 87.5, "topped first set adds the smallest step")
        XCTAssertEqual(target.effortValue, 18, "the total rebuilds from the range floor")
    }

    func testRestPauseLayoffHoldsTheLoadThenStopsPrescribing() throws {
        let context = ModelContext(makeInMemoryModelContainer())
        let clock = ManualClock(now: Date(timeIntervalSince1970: 1_700_000_000))
        // First set topped its range, so after a normal gap the load would rise.
        try runSession(context: context, clock: clock, pressLoad: 85, first: 12, total: 24)
        clock.advance(by: 28 * 86_400)

        let held = makeEngine(context: context, clock: clock)
        XCTAssertTrue(held.start(plan: plan()))
        let heldItem = try XCTUnwrap(held.currentItem)
        var target = held.targets.target(for: heldItem, exercise: press)
        XCTAssertEqual(target.loadValue, 85, "a month away holds the load instead of progressing it")
        XCTAssertEqual(target.effortValue, 18, "and rebuilds from the bottom of the total range")
        _ = held.finish()

        clock.advance(by: 40 * 86_400)
        let reset = makeEngine(context: context, clock: clock)
        XCTAssertTrue(reset.start(plan: plan()))
        let resetItem = try XCTUnwrap(reset.currentItem)
        target = reset.targets.target(for: resetItem, exercise: press)
        XCTAssertEqual(target, SlotTarget(loadValue: nil, effortValue: nil, source: .empty))
        XCTAssertNotNil(reset.targets.lastReference(for: resetItem, exercise: press), "the last result still shows")
    }

    func testBackoffSetRidesTopSetTargetAtItsFactor() throws {
        let context = ModelContext(makeInMemoryModelContainer())
        let clock = ManualClock(now: Date(timeIntervalSince1970: 1_700_000_000))
        try runSession(context: context, clock: clock, pressLoad: 85, first: 9, total: 16)

        let engine = makeEngine(context: context, clock: clock)
        XCTAssertTrue(engine.start(plan: plan()))
        let backoff = try XCTUnwrap(engine.plan?.items.last { $0.slotID == "rp2" && $0.role == .work })
        XCTAssertEqual(backoff.loadFactor, 0.8)
        let target = engine.targets.target(for: backoff, exercise: squat)
        // Top-set history 135; backoff ~0.8 → 108 snapped to the 2.5 step.
        XCTAssertEqual(try XCTUnwrap(target.loadValue), 107.5, accuracy: 0.01)
        XCTAssertEqual(target.effortValue, 12, "backoff targets its own range floor")
    }
}
