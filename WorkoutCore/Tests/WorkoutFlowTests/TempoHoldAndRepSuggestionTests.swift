import XCTest
import SwiftData
@testable import WorkoutFlow
@testable import WorkoutCore

@MainActor
final class TempoHoldAndRepSuggestionTests: XCTestCase {
    private func makeContext() throws -> ModelContext {
        let container = try ModelContainer(
            for: WorkoutSession.self, WorkoutRound.self, LoggedSet.self,
            CardioSessionLog.self, BodyWeightEntry.self, WorkoutActivityTiming.self,
            SessionTargetSnapshot.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        return ModelContext(container)
    }

    private func engine(context: ModelContext, exerciseID: String, name: String) -> (SessionEngine, ManualClock, PlannedItem) {
        let clock = ManualClock(now: Date(timeIntervalSince1970: 4_000_000))
        let engine = SessionEngine(
            clock: clock,
            programStore: ProgramProgressStore(backing: InMemoryProgramProgressBacking(), clock: clock),
            announcer: SilentAnnouncer()
        )
        engine.modelContext = context
        let item = PlannedItem(
            id: "item-1", round: 1, role: .work, slotID: "slot",
            exerciseID: exerciseID, exerciseName: name,
            prescription: .tempo, optional: false
        )
        let plan = SessionPlan(
            dayID: "thursday", dayName: "Mobility", category: .mobility, wave: 1,
            isTestWeek: false, roundStyle: .circuit, items: [item]
        )
        XCTAssertTrue(engine.start(plan: plan))
        return (engine, clock, item)
    }

    private func readout(_ engine: SessionEngine) -> ExerciseRowModel.TempoReadout? {
        engine.rows.compactMap { row -> ExerciseRowModel.TempoReadout? in
            if case .exercise(let model) = row { return model.tempo } else { return nil }
        }.first
    }

    private func priorSession(context: ModelContext, exerciseID: String, reps: [Int]) throws {
        let date = Date(timeIntervalSince1970: 3_000_000)
        let plan = SessionPlan(dayID: "thursday", dayName: "Mobility", category: .mobility, wave: 1, isTestWeek: false, roundStyle: .circuit, items: [])
        let session = WorkoutSession(date: date, plan: plan)
        session.isComplete = true
        let round = WorkoutRound(roundNumber: 1, startedAt: date)
        round.session = session
        let sets = reps.map {
            LoggedSet(
                date: date, exerciseID: exerciseID, exerciseName: "Trap Raise",
                patternID: "scapular", pattern: "Scapular",
                fields: [.number(id: LoggedSetField.repsID, label: "reps", value: Double($0))]
            )
        }
        round.sets = sets
        session.rounds = [round]
        sets.forEach { $0.round = round }
        context.insert(session)
        context.insert(round)
        sets.forEach(context.insert)
        try context.save()
    }

    func testLettingGoOfAHangEarlyLogsTheSecondsActuallyHeld() throws {
        let context = try makeContext()
        let (engine, clock, item) = engine(context: context, exerciseID: "practice-long-hang", name: "Long Hang")

        engine.toggleTempo(for: item)
        for _ in 0..<44 {
            clock.advance(by: 1)
            engine.tick()
        }
        XCTAssertEqual(readout(engine)?.stepLabel, "Hang")
        XCTAssertEqual(readout(engine)?.endsHoldOnTap, true, "a hang is stopped, not paused")
        XCTAssertEqual(readout(engine)?.secondsRemaining, 10)

        engine.toggleTempo(for: item)
        XCTAssertEqual(engine.entry(for: item.id).tempo?.mode, .complete)
        XCTAssertEqual(engine.entry(for: item.id).tempo?.recordedDurations, [40])

        engine.completeTempoItem(item)
        let logged = try XCTUnwrap(try context.fetch(FetchDescriptor<LoggedSet>()).first)
        XCTAssertEqual(logged.reps, 1, "an early stop is a completed hang, not a skipped one")
        XCTAssertEqual(logged.averageRecordedDuration, 40)
    }

    func testAFixedPhaseStillPausesOnTap() throws {
        let context = try makeContext()
        let (engine, clock, item) = engine(context: context, exerciseID: "practice-rack-side-stretch", name: "Rack Side Stretch")
        engine.toggleTempo(for: item)
        clock.advance(by: 1)
        engine.tick()
        XCTAssertEqual(readout(engine)?.endsHoldOnTap, false)
        engine.toggleTempo(for: item)
        XCTAssertEqual(engine.entry(for: item.id).tempo?.mode, .paused)
    }

    func testRepDialOpensOnTheProgressionFromLastTime() throws {
        let proneRaise = "practice-prone-y-raise"
        func opening(history: [Int]) throws -> (reps: Int?, note: String?) {
            let context = try makeContext()
            if !history.isEmpty { try priorSession(context: context, exerciseID: proneRaise, reps: history) }
            let (engine, _, item) = engine(context: context, exerciseID: proneRaise, name: "Prone Raise")
            engine.toggleTempo(for: item)
            XCTAssertEqual(engine.entry(for: item.id).tempo?.mode, .awaitingRepCount)
            return (engine.entry(for: item.id).tempo?.pendingRepCount, readout(engine)?.repCountNote)
        }

        var result = try opening(history: [])
        XCTAssertEqual(result.reps, 8)
        XCTAssertEqual(result.note, "First time: start at 8")

        result = try opening(history: [8, 8, 8, 8])
        XCTAssertEqual(result.reps, 9)
        XCTAssertEqual(result.note, "Last time 8: one more")

        // One short set holds the whole exercise at that count plus one.
        result = try opening(history: [10, 10, 9, 10])
        XCTAssertEqual(result.reps, 10)

        result = try opening(history: [11, 11, 11, 11])
        XCTAssertEqual(result.reps, 8, "top of the range everywhere: back to the bottom with more weight")
        XCTAssertEqual(result.note, "All sets hit 11 last time: add weight")
    }
}
