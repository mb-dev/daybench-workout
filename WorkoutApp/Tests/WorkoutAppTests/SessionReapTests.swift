import XCTest
import SwiftData
import WorkoutCore
import WorkoutFlow
@testable import WorkoutApp

/// The staleness rule (`reapInFlightSession`, exercised here through its
/// three public entry points) applies at all three points a lingering
/// in-flight
/// session can be found. Each decision point gets one empty-content
/// scenario (deleted outright) and one logged-content scenario
/// (finalized as a partial workout) — six scenarios total, plus one extra
/// covering cardio-only content, which is easy to silently miss since
/// `CardioSessionLog` itself isn't persisted until a session actually
/// ends (see `ActiveSessionState.totalServedCardioSeconds`).
final class SessionReapTests: XCTestCase {
    override func tearDown() {
        SessionStateStore.clear()
        super.tearDown()
    }

    private var pacific: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        return calendar
    }

    @MainActor
    private func loggedSetContent(on engine: SessionEngine) {
        confirmCurrentRound(engine, load: 90, reps: 6)
    }

    // MARK: - Decision point 2: staleness horizon (silent, no offer)

    @MainActor
    func testStaleInFlightSessionWithNoContentIsSilentlyDeletedOnLaunch() throws {
        SessionStateStore.clear()
        let container = try makeTestContainer()
        let clock = ManualClock(now: Date(timeIntervalSince1970: 1_800_000_000)) // fixed reference instant
        let original = SessionEngine(clock: clock)
        original.modelContext = container.mainContext
        XCTAssertTrue(original.start(plan: TestFixture.strengthPlan))
        let sessionID = try XCTUnwrap(original.activeSessionRowID)

        // Relaunch the next calendar day (Pacific) with nothing logged.
        clock.advance(by: 26 * 3600)
        let restored = SessionEngine(clock: clock)
        restored.modelContext = container.mainContext

        XCTAssertFalse(restored.restoreActiveSessionIfNeeded(calendar: pacific), "a stale session is reaped silently, never resumed")
        XCTAssertNil(SessionStateStore.load(), "the store entry must be cleared once reaped")

        let remaining = try container.mainContext.fetch(FetchDescriptor<WorkoutSession>()).filter { $0.id == sessionID }
        XCTAssertTrue(remaining.isEmpty, "an empty in-flight session is deleted outright, not left as a fabricated empty workout")
    }

    @MainActor
    func testStaleInFlightSessionWithLoggedContentIsFinalizedAsPartialOnLaunch() throws {
        SessionStateStore.clear()
        let container = try makeTestContainer()
        let clock = ManualClock(now: Date(timeIntervalSince1970: 1_800_000_000))
        let original = SessionEngine(clock: clock)
        original.modelContext = container.mainContext
        XCTAssertTrue(original.start(plan: TestFixture.strengthPlan))
        loggedSetContent(on: original)
        let sessionID = try XCTUnwrap(original.activeSessionRowID)

        clock.advance(by: 26 * 3600)
        let restored = SessionEngine(clock: clock)
        restored.modelContext = container.mainContext

        XCTAssertFalse(restored.restoreActiveSessionIfNeeded(calendar: pacific), "a stale session is never resumed, even with content")
        XCTAssertNil(SessionStateStore.load())

        let descriptor = FetchDescriptor<WorkoutSession>(predicate: #Predicate { $0.id == sessionID })
        let session = try XCTUnwrap(container.mainContext.fetch(descriptor).first)
        XCTAssertTrue(session.isComplete, "real logged work survives as a finalized-partial workout, not a deletion")
        XCTAssertEqual(session.rounds.count, 1)
        XCTAssertGreaterThanOrEqual(session.durationSeconds, 0)
    }

    // MARK: - Decision point 1: declining an explicit resume offer

    @MainActor
    func testDecliningResumeOfferWithNoContentDeletesTheSession() throws {
        SessionStateStore.clear()
        let container = try makeTestContainer()
        let clock = ManualClock(now: Date(timeIntervalSince1970: 1_800_000_000))
        let original = SessionEngine(clock: clock)
        original.modelContext = container.mainContext
        XCTAssertTrue(original.start(plan: TestFixture.strengthPlan))
        let sessionID = try XCTUnwrap(original.activeSessionRowID)

        // Same-day relaunch — this is a real, worth-asking-about offer.
        clock.advance(by: 2 * 3600)
        let restored = SessionEngine(clock: clock)
        restored.modelContext = container.mainContext
        let offer = restored.checkForResumeOffer(calendar: pacific)
        XCTAssertEqual(offer?.workoutName, "Test Strength Workout", "on screen without the wave")

        restored.declineResumeOffer()
        XCTAssertNil(SessionStateStore.load())
        let remaining = try container.mainContext.fetch(FetchDescriptor<WorkoutSession>()).filter { $0.id == sessionID }
        XCTAssertTrue(remaining.isEmpty, "declining with nothing logged deletes the empty shell")
    }

    @MainActor
    func testDecliningResumeOfferWithLoggedContentFinalizesAsPartial() throws {
        SessionStateStore.clear()
        let container = try makeTestContainer()
        let clock = ManualClock(now: Date(timeIntervalSince1970: 1_800_000_000))
        var endedCount = 0
        let original = SessionEngine(clock: clock)
        original.modelContext = container.mainContext
        original.onSessionEnded = { endedCount += 1 }
        XCTAssertTrue(original.start(plan: TestFixture.strengthPlan))
        clock.advance(by: 90) // the round takes real time before it's logged
        loggedSetContent(on: original)
        let sessionID = try XCTUnwrap(original.activeSessionRowID)
        let startDescriptor = FetchDescriptor<WorkoutSession>(predicate: #Predicate { $0.id == sessionID })
        let startDate = try XCTUnwrap(container.mainContext.fetch(startDescriptor).first?.date)

        clock.advance(by: 2 * 3600)
        let restored = SessionEngine(clock: clock)
        restored.modelContext = container.mainContext
        restored.onSessionEnded = { endedCount += 1 }
        XCTAssertNotNil(restored.checkForResumeOffer(calendar: pacific))

        let outcome = restored.declineResumeOffer()
        guard case .finalizedPartial(let duration) = outcome else {
            return XCTFail("expected a partial finalize, got \(String(describing: outcome))")
        }
        XCTAssertGreaterThan(duration, 0, "duration is measured from start to the last real logged set, not zero")

        let descriptor = FetchDescriptor<WorkoutSession>(predicate: #Predicate { $0.id == sessionID })
        let session = try XCTUnwrap(container.mainContext.fetch(descriptor).first)
        XCTAssertTrue(session.isComplete)
        XCTAssertEqual(session.durationSeconds, duration)
        XCTAssertGreaterThanOrEqual(session.date, startDate)
        XCTAssertEqual(endedCount, 1, "the reap path reuses onSessionEnded (watch stop signal + Live Activity end), fired exactly once")
    }

    // MARK: - Decision point 3: starting a new session while one is in flight

    @MainActor
    func testStartingNewSessionReapsAnEmptyInFlightSessionFirst() throws {
        SessionStateStore.clear()
        let container = try makeTestContainer()
        let viewModel = SessionEngine()
        viewModel.modelContext = container.mainContext
        XCTAssertTrue(viewModel.start(plan: TestFixture.strengthPlan))
        let firstSessionID = try XCTUnwrap(viewModel.activeSessionRowID)

        // Nothing logged on the first workout — starting a second one
        // (without ever ending the first) must reap it, not orphan it.
        XCTAssertTrue(viewModel.start(plan: ProgramBlueprints.sunday.plan(at: ProgramClock(anchorDate: .now).position(on: .now))))
        let secondSessionID = try XCTUnwrap(viewModel.activeSessionRowID)
        XCTAssertNotEqual(firstSessionID, secondSessionID)

        let remaining = try container.mainContext.fetch(FetchDescriptor<WorkoutSession>()).filter { $0.id == firstSessionID }
        XCTAssertTrue(remaining.isEmpty, "an empty orphaned session is deleted, not left dangling")
    }

    @MainActor
    func testStartingNewSessionFinalizesAnInFlightSessionWithContentAsPartial() throws {
        SessionStateStore.clear()
        let container = try makeTestContainer()
        let viewModel = SessionEngine()
        viewModel.modelContext = container.mainContext
        XCTAssertTrue(viewModel.start(plan: TestFixture.strengthPlan))
        loggedSetContent(on: viewModel)
        let firstSessionID = try XCTUnwrap(viewModel.activeSessionRowID)

        XCTAssertTrue(viewModel.start(plan: ProgramBlueprints.sunday.plan(at: ProgramClock(anchorDate: .now).position(on: .now))))
        let secondSessionID = try XCTUnwrap(viewModel.activeSessionRowID)
        XCTAssertNotEqual(firstSessionID, secondSessionID)

        let descriptor = FetchDescriptor<WorkoutSession>(predicate: #Predicate { $0.id == firstSessionID })
        let firstSession = try XCTUnwrap(container.mainContext.fetch(descriptor).first)
        XCTAssertTrue(firstSession.isComplete, "real logged work on the abandoned session survives as a finalized partial workout")
        XCTAssertEqual(firstSession.rounds.count, 1)
        // The new session must start clean, unaffected by the old one's reap.
        XCTAssertEqual(viewModel.phase, .timed, "base ride opens on its timed easy-start exercise")
    }

    // MARK: - Cardio actuals count as content even with no logged sets

    @MainActor
    func testDecliningResumeOfferWithOnlyServedCardioTimeFinalizesAsPartial() throws {
        SessionStateStore.clear()
        let container = try makeTestContainer()
        let clock = ManualClock(now: Date(timeIntervalSince1970: 1_800_000_000))
        let original = SessionEngine(clock: clock)
        original.modelContext = container.mainContext
        XCTAssertTrue(original.start(plan: ProgramBlueprints.sunday.plan(at: ProgramClock(anchorDate: .now).position(on: .now))))
        XCTAssertEqual(original.phase, .timed)
        original.toggleTimedExercise()
        clock.advance(by: 90)
        original.pauseTimedExercise()
        let sessionID = try XCTUnwrap(original.activeSessionRowID)

        // Nothing was ever logged as a set — the only "outcome" is 90s
        // of served ride time, which only lives in the in-flight
        // `SessionState`, not yet in any `CardioSessionLog` row (that's
        // only persisted at session end).
        let restored = SessionEngine(clock: clock)
        restored.modelContext = container.mainContext
        XCTAssertNotNil(restored.checkForResumeOffer(calendar: pacific))
        let outcome = restored.declineResumeOffer()
        guard case .finalizedPartial(let duration) = outcome else {
            return XCTFail("served cardio time alone must count as a logged outcome, got \(String(describing: outcome))")
        }
        XCTAssertGreaterThanOrEqual(duration, 90)

        let descriptor = FetchDescriptor<WorkoutSession>(predicate: #Predicate { $0.id == sessionID })
        let session = try XCTUnwrap(container.mainContext.fetch(descriptor).first)
        XCTAssertTrue(session.isComplete)
    }
}
