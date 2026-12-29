import XCTest
import SwiftData
@testable import WorkoutCore
@testable import WorkoutFlow

final class UndoSkipTests: XCTestCase {
    private func mobility(_ id: String) -> PlannedItem {
        PlannedItem(id: id, round: 1, role: .work,
                    exerciseID: "practice-butterfly-press", prescription: .tempo)
    }

    private func rest(_ id: String) -> PlannedItem {
        PlannedItem(id: id, round: 1, role: .rest, prescription: .rest(seconds: 60))
    }

    @MainActor
    private func start(_ items: [PlannedItem]) -> ScenarioDriver {
        let driver = ScenarioDriver(anchorDate: Date(timeIntervalSince1970: 1_700_000_000))
        let plan = SessionPlan(dayID: "undo-test", dayName: "Undo test", category: .mobility,
                               wave: 1, isTestWeek: false, roundStyle: .circuit, items: items)
        XCTAssertTrue(driver.engine.start(plan: plan))
        return driver
    }

    @MainActor
    func testUndoRestPreservesRemainingTimeAndRemovesSkipFromPersistedLedger() throws {
        let driver = start([rest("rest"), mobility("next")])
        let engine = driver.engine
        let session = try XCTUnwrap(engine.activeSession)
        driver.clock.advance(by: 12)
        engine.tick()
        engine.skipCurrentStep()
        XCTAssertTrue(engine.canUndoSkip)
        XCTAssertTrue(session.activityTimings.contains(where: \.skipped))
        driver.clock.advance(by: 5)
        XCTAssertTrue(engine.undoSkip())
        XCTAssertEqual(engine.phase, .rest)
        XCTAssertEqual(engine.restSecondsRemaining, 48)
        XCTAssertEqual(engine.activeSession?.id, session.id)
        XCTAssertEqual(session.activityTimings.count, 1)
        XCTAssertFalse(session.activityTimings[0].skipped)
        XCTAssertNil(session.activityTimings[0].endedAt)
        XCTAssertEqual(SessionStateStore.load()?.groupIndex, 0)
        XCTAssertFalse(engine.canUndoSkip)
        let stored = try driver.modelContext.fetch(FetchDescriptor<WorkoutActivityTiming>())
        XCTAssertEqual(stored.count, 1)
        XCTAssertFalse(stored[0].skipped)
    }

    @MainActor
    func testUndoRunningMobilityFromAutomaticRestResumesPausedWithoutLosingTelemetryOrLogs() throws {
        let item = mobility("stretch")
        let driver = start([item, rest("next"), mobility("last")])
        let engine = driver.engine
        engine.toggleTempo(for: item)
        driver.clock.advance(by: 3)
        engine.tick()
        let before = try XCTUnwrap(engine.entry(for: item.id).tempo)
        engine.skipCurrentStep()
        XCTAssertEqual(engine.phase, .rest)
        driver.clock.advance(by: 2)
        engine.tick()
        engine.mutateState { $0.heartRateSamples.append(HeartRateSample(elapsedSeconds: 5, bpm: 100)) }
        XCTAssertTrue(engine.canUndoSkip)
        XCTAssertTrue(engine.undoSkip())
        let restored = try XCTUnwrap(engine.entry(for: item.id).tempo)
        XCTAssertEqual(restored.mode, .paused)
        XCTAssertEqual(restored.pass, before.pass)
        XCTAssertEqual(engine.state?.heartRateSamples.count, 1)
        XCTAssertEqual(engine.currentItem?.id, item.id)
        XCTAssertTrue(driver.fetchLoggedSets().isEmpty)
        XCTAssertEqual(engine.entry(for: item.id).status, .pending)
    }

    @MainActor
    func testStartingOrEditingNextStepDisablesUndo() throws {
        let driver = start([rest("rest"), mobility("next"), rest("last")])
        let engine = driver.engine
        engine.skipCurrentStep()
        let next = try XCTUnwrap(engine.currentItem)
        engine.toggleTempo(for: next)
        XCTAssertFalse(engine.canUndoSkip)
        XCTAssertFalse(engine.undoSkip())
        XCTAssertEqual(engine.currentItem?.id, "next")

        let edited = start([rest("rest"), mobility("next")])
        edited.engine.skipCurrentStep()
        edited.engine.setNote("Keep this", for: "next")
        XCTAssertFalse(edited.engine.canUndoSkip)
        XCTAssertFalse(edited.engine.undoSkip())
        XCTAssertEqual(edited.engine.entry(for: "next").note, "Keep this")
    }

    @MainActor
    func testUndoOnlyMostRecentSkipAndNeverReopensFinalizedSession() throws {
        let driver = start([mobility("first"), rest("second"), mobility("third")])
        let engine = driver.engine
        engine.skipCurrentStep()
        engine.skipCurrentStep()
        XCTAssertTrue(engine.undoSkip())
        XCTAssertEqual(engine.currentItem?.id, "second")
        XCTAssertEqual(engine.entry(for: "first").status, .skipped)
        XCTAssertFalse(engine.canUndoSkip)
        engine.skipCurrentStep()
        engine.skipCurrentStep()
        XCTAssertEqual(engine.phase, .complete)
        XCTAssertFalse(engine.canUndoSkip)
        XCTAssertFalse(engine.undoSkip())
        XCTAssertTrue(try XCTUnwrap(engine.activeSession).isComplete)
    }

    @MainActor
    func testUndoPreservesEarlierLoggedWorkAndLaterAutomaticAdvanceInvalidatesUndo() throws {
        let driver = start([mobility("completed"), rest("rest"), mobility("next"), rest("last")])
        let engine = driver.engine
        driver.completeExercise(weight: 20, reps: 4)
        let logged = driver.fetchLoggedSets()
        XCTAssertFalse(logged.isEmpty)
        let ids = Set(logged.map(\.id))
        engine.skipCurrentStep()
        XCTAssertTrue(engine.undoSkip())
        XCTAssertEqual(Set(driver.fetchLoggedSets().map(\.id)), ids)
        XCTAssertEqual(engine.entry(for: "completed").status, .confirmed)
        XCTAssertEqual(engine.currentItem?.id, "rest")

        // A skipped exercise followed by an automatic rest expiry has
        // already advanced again, so going back would rewrite the walk.
        let automatic = start([mobility("skip"), rest("rest"), mobility("next")])
        automatic.engine.skipCurrentStep()
        XCTAssertTrue(automatic.engine.canUndoSkip)
        automatic.clock.advance(by: 60)
        automatic.engine.tick()
        XCTAssertFalse(automatic.engine.canUndoSkip)
        XCTAssertFalse(automatic.engine.undoSkip())
        XCTAssertEqual(automatic.engine.currentItem?.id, "next")
    }

    @MainActor
    func testTimingSaveFailureDoesNotMoveWalkOrEraseSkip() throws {
        let driver = start([rest("rest"), mobility("next")])
        let engine = driver.engine
        engine.skipCurrentStep()
        engine.recorder.saveOperation = { _ in throw NSError(domain: "UndoSkipTests", code: 1) }
        XCTAssertFalse(engine.undoSkip())
        XCTAssertEqual(engine.currentItem?.id, "next")
        let session = try XCTUnwrap(engine.activeSession)
        XCTAssertEqual(session.activityTimings.count, 2)
        XCTAssertTrue(session.activityTimings.contains(where: \.skipped))
        XCTAssertNotNil(engine.persistenceError)
        engine.recorder.saveOperation = { try $0.save() }
        XCTAssertTrue(engine.undoSkip())
        XCTAssertEqual(engine.currentItem?.id, "rest")
    }
}
