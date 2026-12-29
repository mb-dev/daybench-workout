import XCTest
import SwiftData
import WorkoutCore
import WorkoutFlow
@testable import WorkoutApp

/// (a) `roundVariations` must reach the real announcer per circuit round
/// ("Neutral", "Turned In", "Turned Out"); (b) an exercise row's passive
/// "last: ..." note reference must survive across sessions — logged in
/// session N, surfaced in session N+1 — while never leaking a
/// same-session round's own note back to itself.
final class ExerciseReferenceAndVariationTests: XCTestCase {
    @MainActor
    private final class RecordingAnnouncer: SessionAnnouncing {
        var spoken: [String] = []
        func speak(_ text: String) { spoken.append(text) }
        func speakAndWait(_ text: String) async { spoken.append(text) }
        func stop() {}
    }

    private var calfStretch: Exercise {
        Catalog.exercise(id: "practice-calf-lean")!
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
    func testRoundVariationReachesTheAnnouncerForEachRound() throws {
        SessionStateStore.clear()
        let container = try makeTestContainer()
        let clock = ManualClock(now: Date(timeIntervalSince1970: 1_700_000_000))
        let announcer = RecordingAnnouncer()
        let engine = SessionEngine(clock: clock, announcer: announcer)
        engine.modelContext = container.mainContext
        XCTAssertTrue(engine.start(plan: circuitPlan(exercise: calfStretch)))

        XCTAssertTrue(announcer.spoken.contains { $0.contains("Neutral") }, "round 1's variation must be announced on entry")
        completeCurrentDrill(engine)
        engine.skipCurrentStep()
        XCTAssertTrue(announcer.spoken.contains { $0.contains("Turned In") }, "round 2 cycles to the next position")
        completeCurrentDrill(engine)
        engine.skipCurrentStep()
        XCTAssertTrue(announcer.spoken.contains { $0.contains("Turned Out") }, "round 3 cycles again")
        engine.reset()
    }

    @MainActor
    func testNoteLoggedInSessionNIsReferencedInSessionNPlus1ButNotWithinTheSameSession() throws {
        SessionStateStore.clear()
        let container = try makeTestContainer()
        let clock = ManualClock(now: Date(timeIntervalSince1970: 1_700_000_000))
        let engine = SessionEngine(clock: clock)
        engine.modelContext = container.mainContext
        let exerciseID = calfStretch.id
        XCTAssertTrue(engine.start(plan: circuitPlan(exercise: calfStretch)))

        // Round 1 (session N): log a real note.
        XCTAssertNil(engine.history.lastNote(exerciseID: exerciseID, excludingSessionID: engine.activeSessionRowID), "no prior session exists yet")
        completeCurrentDrill(engine, note: "sofa + 1 block")
        engine.skipCurrentStep()

        // Round 2, same session N: must NOT see round 1's own note as
        // "the reference" — that would be the exercise quoting itself
        // back moments after it was typed.
        XCTAssertNil(engine.history.lastNote(exerciseID: exerciseID, excludingSessionID: engine.activeSessionRowID), "a note logged earlier in this SAME session must not echo back")
        completeCurrentDrill(engine)
        engine.skipCurrentStep()
        completeCurrentDrill(engine)
        XCTAssertTrue(engine.finish())

        // Session N+1: a fresh session, same model context — now the
        // note surfaces.
        let next = SessionEngine(clock: clock)
        next.modelContext = container.mainContext
        XCTAssertTrue(next.start(plan: circuitPlan(exercise: calfStretch)))
        XCTAssertEqual(next.history.lastNote(exerciseID: exerciseID, excludingSessionID: next.activeSessionRowID), "sofa + 1 block")
        next.reset()
    }
}
