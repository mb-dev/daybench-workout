import XCTest
import SwiftData
@testable import WorkoutFlow
@testable import WorkoutCore

/// `sideMode: .blocked` must be respected by the LOGGING layer, not just
/// the live UI — a partially-completed blocked drill's reps must fan out
/// into `LoggedSet` rows the same way the engine actually walked them
/// (all of one side first), never a hardcoded odd/even alternation.
@MainActor
final class BlockOrderLoggingTests: XCTestCase {
    private let foldLiftID = "practice-fold-lift"

    private func makeEngine() throws -> (SessionEngine, ModelContext) {
        let container = try ModelContainer(
            for: WorkoutSession.self, WorkoutRound.self, LoggedSet.self,
            CardioSessionLog.self, BodyWeightEntry.self, WorkoutActivityTiming.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        let context = ModelContext(container)
        let clock = ManualClock(now: Date(timeIntervalSince1970: 1_700_000_000))
        let engine = SessionEngine(
            clock: clock,
            programStore: ProgramProgressStore(backing: InMemoryProgramProgressBacking(), clock: clock),
            announcer: SilentAnnouncer()
        )
        engine.modelContext = context
        return (engine, context)
    }

    private func makePlan(item: PlannedItem) -> SessionPlan {
        SessionPlan(
            dayID: "test-block-order",
            dayName: "Test Mobility Day",
            category: .mobility,
            wave: 1,
            isTestWeek: false,
            roundStyle: .circuit,
            items: [item]
        )
    }

    /// A blocked drill stopped partway through (3 of 10 total passes,
    /// 5 per side) must log all 3 reps to the LEFT side (reps 1-5 are
    /// left under blocked ordering) — an alternating assumption would
    /// have wrongly split this 2 left / 1 right.
    func testPartiallyCompletedBlockedDrillLogsAllRepsToTheFirstSide() throws {
        let (engine, context) = try makeEngine()
        let exercise = try XCTUnwrap(Catalog.exercise(id: foldLiftID))
        XCTAssertEqual(exercise.sides, .blocked, "sanity check — this test only means something for a blocked drill")

        let item = PlannedItem(id: "item-1", round: 1, role: .work, exerciseID: foldLiftID, exerciseName: exercise.name, prescription: .tempo)
        XCTAssertTrue(engine.start(plan: makePlan(item: item)))

        // Simulate stopping after 3 of the 10 total passes (5 per side) —
        // still mid-exercise, not yet .complete.
        engine.mutateState { state in
            var entry = state[entry: item.id]
            var tempo = entry.tempo ?? TempoRunner.initialState(for: exercise)
            tempo.pass = 4 // completedPasses reads pass - 1 while not idle/complete
            tempo.mode = .paused
            entry.tempo = tempo
            state[entry: item.id] = entry
        }

        engine.completeTempoItem(item)

        let sets = try context.fetch(FetchDescriptor<LoggedSet>())
        let left = sets.first { $0.side == .left }
        let right = sets.first { $0.side == .right }

        XCTAssertEqual(left?.reps, 3, "reps 1-3 are all on the left under blocked ordering (left owns reps 1-5 of 10)")
        XCTAssertNil(right, "no right-side set at all yet — the blocked drill never reached the right side")
    }

    /// A fully-completed blocked drill still splits evenly across both
    /// sides — 4 total passes are logged on each side once ALL 8 passes
    /// are done, exactly like an alternating drill would (the ordering
    /// only changes the SEQUENCE, never the final per-side total).
    func testFullyCompletedBlockedDrillSplitsEvenlyAcrossBothSides() throws {
        let (engine, context) = try makeEngine()
        let exercise = try XCTUnwrap(Catalog.exercise(id: foldLiftID))
        let item = PlannedItem(id: "item-1", round: 1, role: .work, exerciseID: foldLiftID, exerciseName: exercise.name, prescription: .tempo)
        XCTAssertTrue(engine.start(plan: makePlan(item: item)))

        engine.mutateState { state in
            var entry = state[entry: item.id]
            var tempo = entry.tempo ?? TempoRunner.initialState(for: exercise)
            tempo.pass = tempo.totalPasses
            tempo.mode = .complete
            entry.tempo = tempo
            state[entry: item.id] = entry
        }

        engine.completeTempoItem(item)

        let sets = try context.fetch(FetchDescriptor<LoggedSet>())
        let left = sets.first { $0.side == .left }
        let right = sets.first { $0.side == .right }

        XCTAssertEqual(left?.reps, 4)
        XCTAssertEqual(right?.reps, 4)
    }
}
