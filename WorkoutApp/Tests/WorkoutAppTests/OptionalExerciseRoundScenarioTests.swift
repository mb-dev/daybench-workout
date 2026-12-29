import XCTest
import SwiftData
import WorkoutCore
import WorkoutFlow
@testable import WorkoutApp

/// In a round-based program the round structure IS the set prescription
/// — a `setRange` exercise (e.g. 2-3) appears in every circuit round up
/// to its max, but rounds past its prescribed minimum are optional:
/// passing on one must be neutral (no logged row, no skip record, no
/// adherence hit), while actually doing it logs completely normally.
final class OptionalExerciseRoundScenarioTests: XCTestCase {
    private var testDrill: Exercise {
        Exercise(
            id: "test-optional-exercise",
            name: "Test Optional Exercise",
            pattern: "Hip",
            category: .mobility,
            cue: "Hold.",
            tempo: ExerciseTempo(holdSeconds: 20, repetitions: 1),
            setRange: 2...3
        )
    }

    /// A 3-round circuit plan of one drill, plain rests between rounds.
    private func circuitPlan(exercise: Exercise, optionalFromRound: Int? = nil) -> SessionPlan {
        var items: [PlannedItem] = []
        for round in 1...3 {
            items.append(PlannedItem(
                id: "test-circuit-r\(round)",
                round: round,
                role: .work,
                slotID: "test-circuit",
                exerciseID: exercise.id,
                exerciseName: exercise.name,
                prescription: .tempo,
                optional: optionalFromRound.map { round > $0 } ?? false
            ))
            if round < 3 {
                items.append(PlannedItem(
                    id: "test-circuit-r\(round)-rest",
                    round: round,
                    role: .rest,
                    prescription: .rest(seconds: 10)
                ))
            }
        }
        return SessionPlan(
            dayID: "test-circuit",
            dayName: "Test Circuit",
            category: .mobility,
            wave: 1,
            isTestWeek: false,
            roundStyle: .circuit,
            items: items
        )
    }

    /// Marks the current item's tempo complete and persists it — the
    /// engine-native "the drill ran out on its own".
    @MainActor
    private func completeCurrentDrill(_ engine: SessionEngine, measurement: String? = nil, note: String? = nil) {
        guard let item = engine.currentItem else { return XCTFail("no current item") }
        if let measurement {
            engine.setMeasurement(measurement, side: nil, for: item.id)
        }
        if let note {
            engine.setNote(note, for: item.id)
        }
        engine.completeTempoItem(item)
    }

    @MainActor
    func testDecliningTheOptionalThirdRoundRecordsNoEntryAndNoSkip() throws {
        SessionStateStore.clear()
        let container = try makeTestContainer()
        let clock = ManualClock(now: Date(timeIntervalSince1970: 1_700_000_000))
        let engine = SessionEngine(clock: clock)
        engine.modelContext = container.mainContext
        XCTAssertTrue(engine.start(plan: circuitPlan(exercise: testDrill, optionalFromRound: 2)))

        // Rounds 1 and 2 (required) — do them for real.
        for _ in 0..<2 {
            XCTAssertEqual(engine.phase, .exercise)
            completeCurrentDrill(engine, measurement: "1")
            if engine.phase == .rest {
                engine.skipCurrentStep()
            }
        }

        // Round 3 (optional) — decline it.
        XCTAssertEqual(engine.phase, .exercise)
        XCTAssertEqual(engine.currentItem?.optional, true, "round 3 is past the prescribed minimum")
        engine.passCurrentItem()

        let session = try XCTUnwrap(container.mainContext.fetch(FetchDescriptor<WorkoutSession>()).first)
        XCTAssertEqual(session.loggedSets.filter(\.isTempoEntry).count, 2, "only the two completed rounds logged — the declined one left nothing behind")

        let skippedTimings = session.activityTimings.filter(\.skipped)
        XCTAssertTrue(skippedTimings.filter { $0.label == "Test Optional Exercise" }.isEmpty, "declining optional work must never produce a skipped-exercise timing record")
        engine.reset()
    }

    /// The row has one "Skip" button. On an optional round that was never
    /// started it declines the round, and that can be undone.
    @MainActor
    func testSkippingAnUnstartedOptionalRoundDeclinesItAndCanBeUndone() throws {
        SessionStateStore.clear()
        let container = try makeTestContainer()
        let clock = ManualClock(now: Date(timeIntervalSince1970: 1_700_000_000))
        let engine = SessionEngine(clock: clock)
        engine.modelContext = container.mainContext
        XCTAssertTrue(engine.start(plan: circuitPlan(exercise: testDrill, optionalFromRound: 1)))

        completeCurrentDrill(engine, measurement: "1")
        if engine.phase == .rest { engine.skipCurrentStep() }
        let optional = try XCTUnwrap(engine.currentItem)
        XCTAssertTrue(optional.optional)

        engine.skipCurrentStep()
        XCTAssertEqual(engine.entry(for: optional.id).status, .passed)
        let session = try XCTUnwrap(container.mainContext.fetch(FetchDescriptor<WorkoutSession>()).first)
        XCTAssertTrue(
            session.activityTimings.filter { $0.skipped && $0.label == "Test Optional Exercise" }.isEmpty,
            "declining optional work is not a skipped exercise"
        )

        XCTAssertTrue(engine.canUndoSkip)
        XCTAssertTrue(engine.undoSkip())
        XCTAssertEqual(engine.currentItem?.id, optional.id)
        XCTAssertEqual(engine.entry(for: optional.id).status, .pending)
        engine.reset()
    }

    @MainActor
    func testCompletingTheOptionalThirdRoundLogsNormally() throws {
        SessionStateStore.clear()
        let container = try makeTestContainer()
        let clock = ManualClock(now: Date(timeIntervalSince1970: 1_700_000_000))
        let engine = SessionEngine(clock: clock)
        engine.modelContext = container.mainContext
        XCTAssertTrue(engine.start(plan: circuitPlan(exercise: testDrill, optionalFromRound: 2)))

        for _ in 0..<3 {
            XCTAssertEqual(engine.phase, .exercise)
            completeCurrentDrill(engine, measurement: "1")
            if engine.phase == .rest {
                engine.skipCurrentStep()
            }
        }

        let session = try XCTUnwrap(container.mainContext.fetch(FetchDescriptor<WorkoutSession>()).first)
        XCTAssertEqual(session.loggedSets.filter(\.isTempoEntry).count, 3, "completing every round, including the optional one, logs all three the same way")
        engine.reset()
    }
}
