import SwiftData
import XCTest
@testable import WorkoutCore
@testable import WorkoutFlow

@MainActor
final class WholeSessionHeartRateTests: XCTestCase {
    func testStrengthSessionPersistsWholeWorkoutHeartRateWithoutCreatingCardioLog() throws {
        let container = makeInMemoryModelContainer()
        let context = ModelContext(container)
        let startedAt = Date(timeIntervalSince1970: 1_700_000_000)
        let clock = ManualClock(now: startedAt)
        let engine = SessionEngine(
            clock: clock,
            programStore: ProgramProgressStore(
                backing: InMemoryProgramProgressBacking(),
                clock: clock
            )
        )
        let provider = SyntheticHeartRateProvider(currentHeartRate: 100)
        engine.modelContext = context
        engine.heartRateProvider = provider

        let position = ProgramClock(anchorDate: startedAt).position(on: startedAt)
        XCTAssertTrue(engine.start(plan: ProgramBlueprints.monday.plan(at: position)))

        clock.advance(by: 1)
        engine.tick()
        provider.currentHeartRate = 140
        clock.advance(by: 1)
        engine.tick()

        XCTAssertTrue(engine.finish())
        let session = try XCTUnwrap(try context.fetch(FetchDescriptor<WorkoutSession>()).first)
        XCTAssertEqual(session.heartRateSamples.map(\.bpm), [100, 140])
        XCTAssertEqual(try XCTUnwrap(session.averageHeartRate), 120, accuracy: 0.01)
        XCTAssertEqual(session.peakHeartRate, 140)
        XCTAssertTrue(session.cardioLogs.isEmpty)
    }

    func testLiveHeartRateIsAvailableOnANonTimedStep() {
        let startedAt = Date(timeIntervalSince1970: 1_700_000_000)
        let clock = ManualClock(now: startedAt)
        let engine = SessionEngine(
            clock: clock,
            programStore: ProgramProgressStore(
                backing: InMemoryProgramProgressBacking(),
                clock: clock
            )
        )
        engine.heartRateProvider = SyntheticHeartRateProvider(currentHeartRate: 117)
        let position = ProgramClock(anchorDate: startedAt).position(on: startedAt)

        XCTAssertTrue(engine.start(plan: ProgramBlueprints.monday.plan(at: position)))
        XCTAssertEqual(engine.phase, .superset)
        XCTAssertEqual(engine.currentHeartRate, 117)
    }
}
