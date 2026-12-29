import XCTest
import SwiftData
@testable import WorkoutFlow
@testable import WorkoutCore

/// The coach's per-slot note rides on the exercise rows of the slot it
/// was written for, and only on rows still ahead of the walk.
@MainActor
final class CoachNoteRowTests: XCTestCase {
    private func startEngine() throws -> SessionEngine {
        let container = try ModelContainer(
            for: WorkoutSession.self, WorkoutRound.self, LoggedSet.self,
            CardioSessionLog.self, BodyWeightEntry.self, WorkoutActivityTiming.self,
            SessionTargetSnapshot.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        let clock = ManualClock(now: Date(timeIntervalSince1970: 4_000_000))
        let engine = SessionEngine(
            clock: clock,
            programStore: ProgramProgressStore(backing: InMemoryProgramProgressBacking(), clock: clock),
            announcer: SilentAnnouncer()
        )
        engine.modelContext = ModelContext(container)

        let items = (1...3).map { index in
            PlannedItem(
                id: "item-\(index)", round: index, role: .work, slotID: "slot-\(index)",
                exerciseID: "practice-long-hang", exerciseName: "Shoulder Hang",
                prescription: .tempo, optional: false
            )
        }
        var plan = SessionPlan(
            dayID: "thursday", dayName: "Mobility", category: .mobility, wave: 1,
            isTestWeek: false, roundStyle: .circuit, items: items
        )
        plan.coachNotes = CoachNotes(slots: ["slot-1": "Slow lowering", "slot-2": "Stay tall"])
        XCTAssertTrue(engine.start(plan: plan))
        return engine
    }

    private func exerciseRows(_ engine: SessionEngine) -> [ExerciseRowModel] {
        engine.rows.compactMap { row in
            if case .exercise(let model) = row { return model } else { return nil }
        }
    }

    func testEachRowCarriesOnlyItsOwnSlotsNote() throws {
        let rows = exerciseRows(try startEngine())
        XCTAssertEqual(rows.map(\.placement), [.current, .upcoming, .upcoming])
        XCTAssertEqual(rows[0].coachNote, "Slow lowering")
        XCTAssertEqual(rows[1].coachNote, "Stay tall", "an upcoming row shows its own slot's note, never the current one's")
        XCTAssertNil(rows[2].coachNote, "a slot the coach wrote nothing for has no note")
    }

    func testAFinishedRowDropsItsNote() throws {
        let engine = try startEngine()
        let first = try XCTUnwrap(engine.state?.plan.items.first)
        engine.completeTempoItem(first)

        let rows = exerciseRows(engine)
        XCTAssertEqual(rows.first?.placement, .done)
        XCTAssertNil(rows.first?.coachNote)
        XCTAssertEqual(rows.first { $0.placement == .current }?.coachNote, "Stay tall")
    }
}
