import SwiftData
import XCTest
import WorkoutCore
@testable import WorkoutFlow

/// The made-up sessions behind the README pictures show real outcomes.
@MainActor
final class ReadmeFixtureTests: XCTestCase {
    func testTheCompletedSessionIsFinishedWithTargetsMetAndALiftImproved() throws {
        let container = makePreviewContainer()
        let engine = DesignFixtures.makeCompletedSessionVM(modelContext: container.mainContext)

        XCTAssertEqual(engine.phase, .complete)
        XCTAssertGreaterThan(engine.elapsedSeconds, 15 * 60)
        XCTAssertLessThan(engine.elapsedSeconds, 60 * 60)
        let wins = try XCTUnwrap(engine.completedWorkoutWins)
        XCTAssertGreaterThan(wins.targets.achieved, 0)
        XCTAssertLessThan(wins.targets.achieved, wins.targets.prescribed)
        XCTAssertTrue(engine.completedProgressComparisons.contains { $0.outcome == .improved })
    }

    func testTheSeededHistoryHoldsOnlyFinishedSessions() throws {
        let container = makePreviewContainer()
        let store = ProgramProgressStore(backing: InMemoryProgramProgressBacking())
        let today = DesignFixtures.readmeToday(programStore: store)
        DesignFixtures.seedReadmeHistoryFixture(
            modelContext: container.mainContext, programStore: store, today: today, includingToday: false
        )

        let sessions = try container.mainContext.fetch(FetchDescriptor<WorkoutSession>())
        XCTAssertGreaterThanOrEqual(sessions.count, 6)
        XCTAssertTrue(sessions.allSatisfy(\.isComplete))
        XCTAssertFalse(sessions.contains { Calendar.mondayFirst.isDate($0.date, inSameDayAs: today) })
        XCTAssertFalse(sessions.flatMap(\.loggedSets).isEmpty)
    }
}
