import XCTest
@testable import WorkoutFlow
@testable import WorkoutCore

/// The composition seam, plan edition: an EXERCISE decides which
/// controls its row gets — a tempo exercise composes the same
/// `TempoRunner` state machine whether its planned item sits in a
/// stations round or a mobility circuit; a free-execution station never
/// grows a timer. In a stations round the timer is guidance (logging
/// stays the station's confirm), so completion never advances the round.
@MainActor
final class SlotTempoCompositionTests: XCTestCase {

    private func stationsPlan(exerciseID: String, name: String) -> SessionPlan {
        SessionPlan(
            dayID: "test-slot-tempo-composition",
            dayName: "Test Slot Tempo Composition",
            category: .strength,
            wave: 1,
            isTestWeek: false,
            roundStyle: .stations,
            items: [
                PlannedItem(
                    id: "test-slot-r1",
                    round: 1,
                    role: .work,
                    slotID: "test-slot",
                    exerciseID: exerciseID,
                    exerciseName: name,
                    prescription: .effort(reps: 6...8, note: nil)
                ),
            ]
        )
    }

    private func circuitPlan(exerciseID: String, name: String) -> SessionPlan {
        SessionPlan(
            dayID: "test-circuit-tempo-composition",
            dayName: "Test Circuit Tempo Composition",
            category: .mobility,
            wave: 1,
            isTestWeek: false,
            roundStyle: .circuit,
            items: [
                PlannedItem(
                    id: "test-circuit-r1",
                    round: 1,
                    role: .work,
                    slotID: "test-circuit",
                    exerciseID: exerciseID,
                    exerciseName: name,
                    prescription: .tempo
                ),
            ]
        )
    }

    private var tempoExercise: Exercise {
        Catalog.exercise(id: "practice-butterfly-press")!
    }

    /// Both placements seed the same idle tempo state from the same
    /// catalog exercise — and neither auto-starts.
    func testATempoExerciseSeedsTheSameIdleStateInBothPlacements() {
        let slotEngine = SessionEngine()
        XCTAssertTrue(slotEngine.start(plan: stationsPlan(exerciseID: tempoExercise.id, name: tempoExercise.name)))
        let circuitEngine = SessionEngine()
        XCTAssertTrue(circuitEngine.start(plan: circuitPlan(exerciseID: tempoExercise.id, name: tempoExercise.name)))

        let slotTempo = slotEngine.entry(for: "test-slot-r1").tempo
        let circuitTempo = circuitEngine.entry(for: "test-circuit-r1").tempo
        XCTAssertEqual(slotTempo?.mode, .idle, "a station's tempo timer must not auto-start, same as the circuit's")
        XCTAssertEqual(circuitTempo?.mode, .idle)
        XCTAssertEqual(slotTempo?.totalPasses, circuitTempo?.totalPasses, "same exercise, same pass math, either placement")
    }

    /// A plain rep-effort station never grows a timer.
    func testAPlainStrengthStationHasNoTempoState() {
        let engine = SessionEngine()
        XCTAssertTrue(engine.start(plan: stationsPlan(exerciseID: "front-squat", name: "Barbell Back Squat")))
        XCTAssertNil(engine.entry(for: "test-slot-r1").tempo, "an ordinary rep-effort exercise must never grow a phase timer")
    }

    /// Toggling drives the identical state machine in both placements.
    func testTogglingDrivesTheSameStateSequenceInBothPlacements() throws {
        let slotEngine = SessionEngine()
        XCTAssertTrue(slotEngine.start(plan: stationsPlan(exerciseID: tempoExercise.id, name: tempoExercise.name)))
        let circuitEngine = SessionEngine()
        XCTAssertTrue(circuitEngine.start(plan: circuitPlan(exerciseID: tempoExercise.id, name: tempoExercise.name)))

        let slotItem = try XCTUnwrap(slotEngine.item(withID: "test-slot-r1"))
        let circuitItem = try XCTUnwrap(circuitEngine.item(withID: "test-circuit-r1"))

        slotEngine.toggleTempo(for: slotItem)
        circuitEngine.toggleTempo(for: circuitItem)
        XCTAssertNotEqual(slotEngine.entry(for: slotItem.id).tempo?.mode, .idle, "toggle must actually start the station's timer")
        XCTAssertEqual(
            slotEngine.entry(for: slotItem.id).tempo?.mode,
            circuitEngine.entry(for: circuitItem.id).tempo?.mode,
            "the slot and circuit paths must drive the identical state machine"
        )

        slotEngine.toggleTempo(for: slotItem)
        circuitEngine.toggleTempo(for: circuitItem)
        XCTAssertEqual(slotEngine.entry(for: slotItem.id).tempo?.mode, .paused)
        XCTAssertEqual(circuitEngine.entry(for: circuitItem.id).tempo?.mode, .paused)
    }

    /// The station's timer is guidance — running it out never confirms
    /// the station or advances the round; the confirm still owns logging.
    func testAStationTempoCompletionNeverAdvancesTheRound() throws {
        let clock = ManualClock(now: .now)
        let engine = SessionEngine(clock: clock)
        XCTAssertTrue(engine.start(plan: stationsPlan(exerciseID: tempoExercise.id, name: tempoExercise.name)))
        let item = try XCTUnwrap(engine.item(withID: "test-slot-r1"))

        engine.toggleTempo(for: item)
        for _ in 0..<600 {
            guard engine.entry(for: item.id).tempo?.mode != .complete else { break }
            engine.tick()
        }

        XCTAssertEqual(engine.phase, .superset, "a guidance timer finishing must never advance the stations round")
        XCTAssertEqual(engine.entry(for: item.id).status, .pending, "logging stays the station confirm's job")
    }
}
