import XCTest
import SwiftData
@testable import WorkoutFlow
@testable import WorkoutCore

/// A traditional bodybuilding session end-to-end on the engine: confirm
/// a set → it persists and the rail advances into the auto-running rest
/// → next set → next exercise → finish. Also pins that presentation
/// follows the prescription (no tempo runner on a straight set), that
/// storage rounds read as set indices, and that double progression
/// still computes targets per exercise across sessions.
@MainActor
final class BodybuildingStraightSetsScenarioTests: XCTestCase {
    private let bench = Exercise(id: "bb-bench", name: "Bench Press", pattern: "Horizontal Press", category: .strength, load: [.total()])
    private let curl = Exercise(id: "bb-curl", name: "Dumbbell Curl", pattern: "Curl", category: .strength, load: [.total()])

    private func day() -> DayPlan {
        DayPlan(
            id: "bb-push",
            name: "Push Day",
            category: .strength,
            roundStyle: .stations,
            ordering: .slotMajor,
            slots: [
                PlanSlot(rotation: SlotRotation(id: "bb1", role: "Flat press", variants: ["bb-bench"], scheme: RepScheme(rounds: 3, reps: 8...12, progressionGate: .allSets))),
                PlanSlot(rotation: SlotRotation(id: "bb2", role: "Curl", variants: ["bb-curl"], scheme: RepScheme(rounds: 2, reps: 10...15, progressionGate: .allSets))),
            ],
            restBetweenRoundsSeconds: 90
        )
    }

    private func plan() -> SessionPlan {
        day().plan(
            at: ProgramClock.Position(macrocycle: 1, wave: 1, weekInWave: 1, weekInCycle: 1, absoluteWave: 0, isTestWeek: false, isMobilityDeloadWeek: false),
            lookup: { ["bb-bench": self.bench, "bb-curl": self.curl][$0] }
        )
    }

    private func makeEngine(context: ModelContext, clock: WorkoutClock) -> SessionEngine {
        let engine = SessionEngine(clock: clock)
        engine.modelContext = context
        return engine
    }

    private func logCurrentSet(_ engine: SessionEngine, load: Double, reps: Double) throws {
        let item = try XCTUnwrap(engine.currentItem, "expected a current set")
        XCTAssertEqual(item.role, .work)
        for field in engine.targets.loadFields(for: item, exercise: engine.exercise(for: item)) {
            engine.setLoad(load, field: field.id, for: item.id)
        }
        engine.setEffort(reps, for: item.id)
        engine.confirmEntry(for: item)
    }

    func testWholeSessionWalk() throws {
        let context = ModelContext(makeInMemoryModelContainer())
        let clock = ManualClock(now: Date(timeIntervalSince1970: 1_700_000_000))
        let engine = makeEngine(context: context, clock: clock)
        XCTAssertTrue(engine.start(plan: plan()))

        // Set 1 of bench: a station step, not a tempo activity.
        XCTAssertEqual(engine.phase, .exercise)
        let firstItem = try XCTUnwrap(engine.currentItem)
        XCTAssertEqual(firstItem.exerciseID, "bb-bench")
        XCTAssertNil(engine.entry(for: firstItem.id).tempo, "a straight set must never seed a tempo runner")

        // Confirming persists the set and lands on the auto-running rest.
        try logCurrentSet(engine, load: 135, reps: 10)
        XCTAssertEqual(engine.phase, .rest, "rest auto-runs after a confirmed set")

        // Rest expires on the injected clock; the tick advances — the
        // same path the live 1 Hz timer drives.
        clock.advance(by: 91)
        engine.tick()
        XCTAssertEqual(engine.phase, .exercise)
        XCTAssertEqual(engine.currentItem?.round, 2, "bench set 2")

        // Walk the remaining sets: bench 2-3, curls 1-2.
        for (load, reps) in [(135.0, 10.0), (135, 9), (25, 15), (25, 12)] {
            try logCurrentSet(engine, load: load, reps: reps)
            if engine.phase == .rest {
                clock.advance(by: 91)
                engine.tick()
            }
        }

        XCTAssertTrue(engine.finish())

        // Storage: 5 sets across rounds that read as set indices, per
        // exercise — bench rounds 1-3, curl rounds 1-2.
        let sessions = try context.fetch(FetchDescriptor<WorkoutSession>())
        let session = try XCTUnwrap(sessions.first)
        let sets = session.rounds.flatMap(\.sets)
        XCTAssertEqual(sets.count, 5)
        let benchRounds = sets.filter { $0.exerciseID == "bb-bench" }.compactMap { $0.round?.roundNumber }.sorted()
        XCTAssertEqual(benchRounds, [1, 2, 3])
        let curlRounds = sets.filter { $0.exerciseID == "bb-curl" }.compactMap { $0.round?.roundNumber }.sorted()
        XCTAssertEqual(curlRounds, [1, 2])
        XCTAssertTrue(session.isComplete)
    }

    func testConfirmTargetPrefillsAndAdvancesFromHistory() throws {
        let context = ModelContext(makeInMemoryModelContainer())
        let clock = ManualClock(now: Date(timeIntervalSince1970: 1_700_000_000))

        // Session 1 establishes history at the top of the range.
        let first = makeEngine(context: context, clock: clock)
        XCTAssertTrue(first.start(plan: plan()))
        while first.phase != .complete {
            switch first.phase {
            case .exercise:
                try logCurrentSet(first, load: 135, reps: 12)
            case .rest:
                clock.advance(by: 91)
                first.tick()
            default:
                first.skipCurrentStep()
            }
            if first.phase == .complete { break }
        }
        _ = first.finish()

        // Session 2: the computed target exists, so Layer 1's ✓ alone
        // logs the set and advances — double progression suggests more
        // load after a topped-out range.
        let second = makeEngine(context: context, clock: clock)
        XCTAssertTrue(second.start(plan: plan()))
        let item = try XCTUnwrap(second.currentItem)
        let target = second.targets.target(for: item, exercise: second.exercise(for: item))
        XCTAssertNotNil(target.effortValue, "history must produce a computed target")
        let targetLoad = try XCTUnwrap(target.loadValue)
        XCTAssertGreaterThan(targetLoad, 135, "topped-out range progresses the load")

        second.confirmTarget(for: item)
        XCTAssertEqual(second.phase, .rest, "confirm-target persists the set and advances into rest")

        let sessions = try context.fetch(FetchDescriptor<WorkoutSession>())
        let liveSession = try XCTUnwrap(sessions.first { !$0.isComplete })
        XCTAssertEqual(liveSession.rounds.flatMap(\.sets).count, 1)
    }

    func testFinishMidSessionKeepsOnlyConfirmedSets() throws {
        let context = ModelContext(makeInMemoryModelContainer())
        let clock = ManualClock(now: Date(timeIntervalSince1970: 1_700_000_000))
        let engine = makeEngine(context: context, clock: clock)
        XCTAssertTrue(engine.start(plan: plan()))

        try logCurrentSet(engine, load: 135, reps: 10)
        clock.advance(by: 91)
        engine.tick()

        // Values entered but never confirmed on set 2 — quitting must
        // not fabricate a logged set from them.
        let item = try XCTUnwrap(engine.currentItem)
        engine.setEffort(8, for: item.id)
        XCTAssertTrue(engine.finish())

        let sessions = try context.fetch(FetchDescriptor<WorkoutSession>())
        let session = try XCTUnwrap(sessions.first)
        XCTAssertEqual(session.rounds.flatMap(\.sets).count, 1, "only the confirmed set persists")
    }
}
