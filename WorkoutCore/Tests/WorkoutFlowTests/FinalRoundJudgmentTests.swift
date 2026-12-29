import XCTest
import SwiftData
@testable import WorkoutFlow
@testable import WorkoutCore

/// The Session Complete screen's tri-state verdicts, engine edition. The
/// old god-object reset its shared slots array before finalizing, so a
/// separate "final round judgment" accessor had to bypass a stale gate;
/// plan items keep their own entries, so the same judgment call the live
/// row used still answers at `.complete` — these pin that, for all three
/// outcomes, plus the live nil gate and honest elapsed time.
@MainActor
final class FinalRoundJudgmentTests: XCTestCase {

    private func makeEngine(context: ModelContext, clock: WorkoutClock = SystemClock()) -> SessionEngine {
        let engine = SessionEngine(clock: clock)
        engine.modelContext = context
        return engine
    }

    private func mondayPlan() -> SessionPlan {
        ProgramBlueprints.monday.plan(at: ProgramClock(anchorDate: .now).position(on: .now))
    }

    private func fill(_ engine: SessionEngine, item: PlannedItem, load: Double, reps: Double) {
        let exercise = engine.exercise(for: item)
        for field in engine.targets.loadFields(for: item, exercise: exercise) {
            engine.setLoad(load, field: field.id, for: item.id)
        }
        engine.setEffort(exercise?.effortUnit == .seconds ? 35 : reps, for: item.id)
    }

    private func finalRoundItems(_ engine: SessionEngine) -> [PlannedItem] {
        guard let plan = engine.plan, let last = plan.workRounds.last else { return [] }
        return plan.items.filter { $0.role == .work && $0.round == last }
    }

    /// All three outcomes must read correctly at `.complete` phase from
    /// the same judgment path the live rows used — history excludes this
    /// session, so its own freshly-persisted rounds never shift targets.
    func testFinalRoundJudgmentCoversAllThreeOutcomesAfterCompletion() throws {
        let context = ModelContext(makeInMemoryModelContainer())

        let baseline = makeEngine(context: context)
        XCTAssertTrue(baseline.start(plan: mondayPlan()))
        DesignFixtures.drive(baseline) { _, engine, item in
            self.fill(engine, item: item, load: 135, reps: 6)
        }
        XCTAssertTrue(baseline.finish())

        let engine = makeEngine(context: context)
        XCTAssertTrue(engine.start(plan: mondayPlan()))
        var matchedTarget: Double?
        DesignFixtures.drive(engine) { offset, current, item in
            switch offset {
            case 0:
                self.fill(current, item: item, load: 150, reps: 8) // clear beat
            case 1:
                let target = current.target(for: item).effortValue ?? 6
                matchedTarget = target
                self.fill(current, item: item, load: current.target(for: item).loadValue ?? 135, reps: target) // matched, exactly on target
            case 2:
                self.fill(current, item: item, load: 95, reps: 3) // clear miss
            default:
                self.fill(current, item: item, load: 135, reps: 6)
            }
        }

        XCTAssertEqual(engine.phase, .complete)
        XCTAssertNotNil(matchedTarget, "sanity — a real computed target existed for the matched slot")
        let items = finalRoundItems(engine)
        XCTAssertEqual(engine.judgmentIgnoringStatus(for: items[0]), .beat, "the final round's real outcome must be readable after completion")
        XCTAssertEqual(engine.judgmentIgnoringStatus(for: items[1]), .matched)
        XCTAssertEqual(engine.judgmentIgnoringStatus(for: items[2]), .missed)
    }

    /// The live gate is untouched: an unlogged station mid-round reads
    /// `nil` — no verdict before an outcome exists.
    func testLiveJudgmentDuringAnActiveRoundStillGatesOnCompletion() throws {
        let context = ModelContext(makeInMemoryModelContainer())
        let engine = makeEngine(context: context)
        XCTAssertTrue(engine.start(plan: mondayPlan()))
        XCTAssertEqual(engine.phase, .superset)
        let first = try XCTUnwrap(engine.currentGroup?.itemIndices.first.flatMap { engine.state?.plan.items[safe: $0] })
        XCTAssertNil(engine.judgment(for: first), "an unlogged station mid-round must still read nil live")
    }

    /// A genuine session with real time between rounds must show
    /// non-zero elapsed at `.complete` — `ManualClock` advances, fast.
    func testElapsedSecondsIsGenuinelyNonZeroWhenRealTimePassesBetweenRounds() throws {
        let context = ModelContext(makeInMemoryModelContainer())
        let clock = ManualClock(now: .now)
        let engine = makeEngine(context: context, clock: clock)
        XCTAssertTrue(engine.start(plan: mondayPlan()))

        DesignFixtures.drive(engine, beforeRound: { clock.advance(by: 5 * 60) }) { _, current, item in
            self.fill(current, item: item, load: 135, reps: 6)
        }

        XCTAssertEqual(engine.phase, .complete)
        XCTAssertGreaterThan(engine.elapsedSeconds, 0, "a real session with real time elapsed must never show 0:00 on the complete screen")
    }

    func testManualFinishRetainsCompletedStateForSummaryUntilReset() throws {
        let context = ModelContext(makeInMemoryModelContainer())
        let engine = makeEngine(context: context)
        XCTAssertTrue(engine.start(plan: mondayPlan()))
        let first = try XCTUnwrap(engine.currentGroup?.itemIndices.first.flatMap { engine.state?.plan.items[safe: $0] })
        fill(engine, item: first, load: 135, reps: 6)
        engine.confirmEntry(for: first)

        XCTAssertTrue(engine.finishPresentingSummary())
        XCTAssertEqual(engine.phase, .complete)
        XCTAssertNotNil(engine.completedSessionSummary)
        XCTAssertTrue(try XCTUnwrap(engine.activeSession).isComplete)

        engine.reset()
        XCTAssertEqual(engine.phase, .notStarted)
    }

    func testCompletionProgressShowsHigherLoadAndFrozenTarget() throws {
        let context = ModelContext(makeInMemoryModelContainer())
        let baseline = makeEngine(context: context)
        XCTAssertTrue(baseline.start(plan: mondayPlan()))
        DesignFixtures.drive(baseline) { _, engine, item in
            self.fill(engine, item: item, load: 100, reps: 6)
        }
        baseline.reset()

        let improved = makeEngine(context: context)
        XCTAssertTrue(improved.start(plan: mondayPlan()))
        DesignFixtures.drive(improved) { _, engine, item in
            self.fill(engine, item: item, load: 110, reps: 6)
        }

        let comparisons = improved.completedProgressComparisons
        XCTAssertTrue(comparisons.contains { $0.outcome == .improved && $0.progressText.contains("+10") })
        XCTAssertTrue(comparisons.contains { $0.targetText != nil && $0.targetResultText != nil })
        let snapshots = try context.fetch(FetchDescriptor<SessionTargetSnapshot>())
        XCTAssertTrue(snapshots.contains { !$0.isBackfilled && $0.calculationVersion == 1 })
    }
}
