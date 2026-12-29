import XCTest
import SwiftData
import WorkoutCore
import WorkoutFlow
@testable import WorkoutApp

/// `SessionEngine` behavior across a session's lifecycle — starting,
/// mid-round swaps, finishing (with, without, and mid-tempo logged
/// work), state persistence, and per-side/loaded technique persistence
/// into the merged ledger.
final class SessionLifecycleTests: XCTestCase {

    /// Starting must leave `phase` distinct from `.notStarted` — the
    /// exact value `ActiveSessionView`'s routing switch keys `.id()` on;
    /// every phase must hash distinctly for that keying to work.
    @MainActor
    func testStartingAWorkoutFlipsPhaseAwayFromNotStartedEveryTime() {
        SessionStateStore.clear()
        let engine = SessionEngine()
        XCTAssertEqual(engine.phase, .notStarted)

        XCTAssertTrue(engine.start(plan: TestFixture.strengthPlan))

        XCTAssertNotEqual(engine.phase, .notStarted, "the exact state ActiveSessionView's routing switch reads must have changed")
        XCTAssertEqual(engine.phase, .superset, "the fixture plan opens directly on its first round")

        let allPhases: [SessionPhase] = [.notStarted, .superset, .exercise, .rest, .timed, .complete]
        XCTAssertEqual(Set(allPhases).count, allPhases.count, "SessionPhase cases must hash distinctly")
        engine.reset()
    }

    /// Swapping a station mid-round changes the exercise for this and
    /// later unconfirmed rounds and resets the entry — a different
    /// exercise never inherits the old one's dialed-in numbers.
    @MainActor
    func testCanSwapExerciseMidWorkoutAndTheEntryResets() throws {
        SessionStateStore.clear()
        let engine = SessionEngine()
        XCTAssertTrue(engine.start(plan: TestFixture.strengthPlan))
        let item = try XCTUnwrap(engine.currentGroup?.itemIndices.first.flatMap { engine.state?.plan.items[safe: $0] })
        engine.setLoad(80, field: LoggedSetField.totalLoadID, for: item.id)
        engine.setEffort(5, for: item.id)

        engine.swap(slotID: try XCTUnwrap(item.slotID), to: "barbell-back-squat")

        let swapped = try XCTUnwrap(engine.item(withID: item.id))
        XCTAssertEqual(swapped.exerciseID, "barbell-back-squat")
        let entry = engine.entry(for: item.id)
        XCTAssertEqual(entry.effort, 0, "a different exercise never inherits the old one's numbers")
        XCTAssertEqual(entry.status, .pending, "the station must be re-confirmed after a swap")
        // Round 2's item swaps too (not yet confirmed).
        let round2 = try XCTUnwrap(engine.state?.plan.items.first { $0.round == 2 && $0.slotID == item.slotID })
        XCTAssertEqual(round2.exerciseID, "barbell-back-squat")
        engine.reset()
    }

    @MainActor
    func testEndingWorkoutSavesLoggedWorkAsComplete() throws {
        SessionStateStore.clear()
        let container = try makeTestContainer()
        let engine = SessionEngine()
        engine.modelContext = container.mainContext
        XCTAssertTrue(engine.start(plan: TestFixture.strengthPlan))
        let item = try XCTUnwrap(engine.currentGroup?.itemIndices.first.flatMap { engine.state?.plan.items[safe: $0] })
        engine.setLoad(80, field: LoggedSetField.totalLoadID, for: item.id)
        engine.setEffort(5, for: item.id)
        engine.confirmEntry(for: item)

        XCTAssertTrue(engine.finish())

        let sessions = try container.mainContext.fetch(FetchDescriptor<WorkoutSession>())
        let savedSession = try XCTUnwrap(sessions.first)
        XCTAssertEqual(sessions.count, 1)
        XCTAssertTrue(savedSession.isComplete)
        XCTAssertEqual(savedSession.totalSets, 1)
        XCTAssertEqual(savedSession.hardSetCount, 1)
        XCTAssertEqual(savedSession.mobilityExerciseCount, 0)
    }

    @MainActor
    func testEndingWorkoutWithoutLoggedSetsStillSavesCompleteSession() throws {
        SessionStateStore.clear()
        let container = try makeTestContainer()
        let engine = SessionEngine()
        engine.modelContext = container.mainContext
        XCTAssertTrue(engine.start(plan: TestFixture.strengthPlan))

        XCTAssertTrue(engine.finish())

        let sessions = try container.mainContext.fetch(FetchDescriptor<WorkoutSession>())
        let savedSession = try XCTUnwrap(sessions.first)
        XCTAssertEqual(sessions.count, 1)
        XCTAssertTrue(savedSession.isComplete)
        XCTAssertEqual(savedSession.totalSets, 0)
        XCTAssertEqual(savedSession.planID, "test-strength-workout")
        XCTAssertFalse(savedSession.activityTimings.isEmpty)
    }

    /// Finishing mid-tempo saves the passes that actually completed as a
    /// technique set in the merged ledger.
    @MainActor
    func testEndingWorkoutDuringTempoStepSavesCompletedReps() throws {
        SessionStateStore.clear()
        let container = try makeTestContainer()
        let exercise = Exercise(
            id: "test-partial-tempo",
            name: "Test Partial Tempo",
            patternID: "mobility",
            pattern: "Mobility",
            category: .mobility,
            cue: "Partial save test.",
            tempo: ExerciseTempo(steps: [.fixed("Hold", seconds: 1)], repetitions: 3)
        )
        let engine = SessionEngine()
        engine.modelContext = container.mainContext
        XCTAssertTrue(engine.start(plan: TestFixture.tempoPlan(exercise: exercise)))
        // Historical test content isn't in the catalog — the engine's
        // resolve falls back to a placeholder; drive the runner directly
        // instead: two ticks in (rep 2 running).
        engine.mutateState { state in
            var entry = state[entry: "test-tempo-r1"]
            var tempo = TempoState(totalPasses: 3)
            tempo.mode = .running
            tempo.pass = 2
            entry.tempo = tempo
            state[entry: "test-tempo-r1"] = entry
        }

        XCTAssertTrue(engine.finish())

        let session = try XCTUnwrap(try container.mainContext.fetch(FetchDescriptor<WorkoutSession>()).first)
        let entry = try XCTUnwrap(session.loggedSets.first(where: \.isTempoEntry))
        XCTAssertTrue(session.isComplete)
        XCTAssertEqual(Int(entry.reps), 1, "pass 2 running means exactly 1 pass completed")
        XCTAssertEqual(entry.targetReps, 3)
        XCTAssertEqual(session.mobilityExerciseCount, 1)
    }

    /// The engine persists its whole Codable state on every mutation —
    /// the saved snapshot carries the live tempo position.
    @MainActor
    func testActiveSessionStatePersistsTempoState() throws {
        SessionStateStore.clear()
        defer { SessionStateStore.clear() }
        let container = try makeTestContainer()
        let engine = SessionEngine()
        engine.modelContext = container.mainContext
        let pose = try XCTUnwrap(Catalog.exercise(id: "practice-butterfly-press"))
        XCTAssertTrue(engine.start(plan: TestFixture.tempoPlan(exercise: pose)))
        let item = try XCTUnwrap(engine.currentItem)
        engine.toggleTempo(for: item)

        let saved = try XCTUnwrap(SessionStateStore.load())
        let tempo = try XCTUnwrap(saved.entries[item.id]?.tempo)
        XCTAssertNotEqual(tempo.mode, .idle, "the running tempo position must be in the snapshot")
        engine.reset()
    }

    /// Per-side technique persistence: the logged split mirrors what the
    /// athlete saw live — side-attributed reps, durations, measurements,
    /// and the shared note, straight into the merged ledger.
    @MainActor
    func testAlternatingMobilityPersistsSideSpecificProgress() throws {
        SessionStateStore.clear()
        let container = try makeTestContainer()
        let engine = SessionEngine()
        engine.modelContext = container.mainContext
        let drill = Catalog.exercise(id: "practice-fold-lift")!
        XCTAssertTrue(engine.start(plan: TestFixture.tempoPlan(exercise: drill, isTestWeek: true)))
        let item = try XCTUnwrap(engine.currentItem)
        engine.setMeasurement("12", side: .left, for: item.id)
        engine.setMeasurement("10", side: .right, for: item.id)
        engine.setNote("Right tighter", for: item.id)
        engine.mutateState { state in
            var entry = state[entry: item.id]
            var tempo = TempoState(totalPasses: 2)
            tempo.mode = .complete
            tempo.pass = 2
            entry.tempo = tempo
            state[entry: item.id] = entry
        }

        engine.completeTempoItem(item)

        let sets = try container.mainContext.fetch(FetchDescriptor<LoggedSet>())
        let left = try XCTUnwrap(sets.first { $0.side == .left })
        let right = try XCTUnwrap(sets.first { $0.side == .right })
        XCTAssertEqual(sets.count, 2)
        XCTAssertEqual(Int(left.reps), 1)
        XCTAssertEqual(left.targetReps, 1)
        XCTAssertEqual(left.measurementValue, 12)
        XCTAssertEqual(left.note, "Right tighter")
        XCTAssertEqual(Int(right.reps), 1)
        XCTAssertEqual(right.measurementValue, 10)
        engine.reset()
    }

    /// A loaded tempo exercise is ONE merged-ledger row per side-fanout —
    /// load and target together, excluded from strength progress.
    @MainActor
    func testLoadedMobilityPersistsLoadAndMeasuredOutcome() throws {
        SessionStateStore.clear()
        let container = try makeTestContainer()
        let engine = SessionEngine()
        engine.modelContext = container.mainContext
        let pose = try XCTUnwrap(Catalog.exercise(id: "practice-butterfly-press"))
        XCTAssertTrue(engine.start(plan: TestFixture.tempoPlan(exercise: pose)))
        let item = try XCTUnwrap(engine.currentItem)
        engine.setLoad(15, field: LoggedSetField.totalLoadID, for: item.id)
        if pose.measurement != nil {
            engine.setMeasurement("7.5", side: nil, for: item.id)
        }

        engine.completeTempoItem(item)

        let session = try XCTUnwrap(try container.mainContext.fetch(FetchDescriptor<WorkoutSession>()).first)
        let set = try XCTUnwrap(session.loggedSets.first)
        XCTAssertEqual(set.exerciseID, pose.id)
        XCTAssertTrue(set.isTempoEntry)
        XCTAssertEqual(set.totalLoad(in: .kg), LoggedWeight(value: 15, unit: .current).value(in: .kg), accuracy: 0.01)
        XCTAssertFalse(set.contributesToStrengthProgress)
        XCTAssertNotNil(set.targetReps, "a tempo occurrence carries its target")
        XCTAssertEqual(session.hardSetCount, 0)
        XCTAssertGreaterThan(session.mobilityExerciseCount, 0)
        XCTAssertEqual(HomeSessionDisplay.compactDetail(for: session), "\(session.mobilityExerciseCount) exercise\(session.mobilityExerciseCount == 1 ? "" : "s")")
        engine.reset()
    }

    func testHomeDisplayOnlyTreatsUnlinkedCardioLogsAsStandalone() {
        let linkedSession = WorkoutSession(
            planID: "sunday",
            workoutName: "Zone-2 Base Ride",
            workoutCategory: .cardio,
            planVersion: 1
        )
        let linkedLog = CardioSessionLog(
            planID: "sunday",
            workoutName: "Zone-2 Base Ride",
            totalDurationSeconds: 1_200
        )
        let standaloneLog = CardioSessionLog(
            planID: "standalone-cardio",
            workoutName: "Standalone Cardio",
            totalDurationSeconds: 900,
            source: .iphone
        )
        linkedSession.cardioLogs.append(linkedLog)
        linkedLog.session = linkedSession

        let standalone = HomeSessionDisplay.standaloneCardioLogs(from: [linkedLog, standaloneLog])

        XCTAssertEqual(standalone.map(\.id), [standaloneLog.id])
    }
}
