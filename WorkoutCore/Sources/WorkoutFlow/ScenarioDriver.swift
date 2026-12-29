import Foundation
import SwiftData
import WorkoutCore

/// Drives a real `SessionEngine` against an in-memory `ModelContainer`
/// and an isolated, `ManualClock`-backed `ProgramProgressStore` —
/// headless, deterministic, and fast enough to walk a full simulated
/// year in a `swift test` run. Every method mirrors one screen or one
/// control a real user would use; the UI and the driver are two
/// renderings of the same contract.
@MainActor
public final class ScenarioDriver {
    public let clock: ManualClock
    public let calendar: Calendar
    public let programStore: ProgramProgressStore
    public let dayOverrides: WorkoutOccurrenceOverrideStore
    public let modelContainer: ModelContainer
    public let modelContext: ModelContext
    public let engine: SessionEngine

    /// Empty unless a scenario syncs into it; never the app's own store.
    public let coachWorkouts = CoachWorkoutStore(backing: InMemoryCoachWorkoutBacking())

    /// Only the gyms the app ships, and whatever a scenario saves.
    public let gyms = GymStore(backing: InMemoryGymBacking())

    public init(anchorDate: Date, today: Date? = nil, calendar: Calendar = .mondayFirst, programID: String? = nil) {
        let clock = ManualClock(now: today ?? anchorDate)
        self.clock = clock
        self.calendar = calendar
        let programStore = ProgramProgressStore(backing: InMemoryProgramProgressBacking(), clock: clock)
        self.programStore = programStore
        self.dayOverrides = WorkoutOccurrenceOverrideStore(
            backing: InMemoryWorkoutOccurrenceOverrideBacking(),
            clock: clock,
            calendar: calendar,
            planIDProvider: { programStore.activePlanID ?? ProgramLibrary.planID }
        )
        self.modelContainer = makeInMemoryModelContainer()
        self.modelContext = ModelContext(modelContainer)
        self.engine = SessionEngine(clock: clock, programStore: programStore, announcer: SilentAnnouncer(), gyms: gyms)
        engine.modelContext = modelContext
        if let programID {
            programStore.activePlanID = programID
        }
        programStore.setStartDate(anchorDate, for: ProgramLibrary.activePlanID(store: programStore))
    }

    // MARK: - Time

    /// Days passing with the app closed. Nothing here touches a session
    /// in progress; call `endSession()` first if one is active.
    public func advance(days: Int) {
        clock.advance(by: TimeInterval(days) * 86_400)
    }

    public func setClock(to date: Date) {
        clock.set(date)
    }

    // MARK: - Home tab

    public struct HomeSnapshot: Sendable {
        public var upcoming: [ScheduledWorkoutOccurrence]
        public var recentCompletedSessionIDs: [String]
    }

    public func home(referenceDate: Date? = nil, upcomingCount: Int = 4) -> HomeSnapshot {
        let today = referenceDate ?? clock.now()
        let upcoming = ProgramLibrary.upcomingScheduledWorkouts(
            referenceDate: today,
            count: upcomingCount,
            calendar: calendar,
            store: programStore,
            overrides: dayOverrides,
            coach: coachWorkouts
        )
        let sessions = fetchSessions()
        let completed = sessions.filter(\.isComplete).sorted { $0.date > $1.date }
        return HomeSnapshot(
            upcoming: upcoming,
            recentCompletedSessionIDs: completed.map(\.id)
        )
    }

    // MARK: - Program tab

    public struct ProgramSnapshot: Sendable {
        public var position: ProgramClock.Position
        public var rotationRows: [RotationRow]
    }

    public struct RotationRow: Sendable {
        public var label: String
        public var timeline: RotationTimeline
        public var isStalled: Bool
    }

    public func program(referenceDate: Date? = nil) -> ProgramSnapshot {
        let today = referenceDate ?? clock.now()
        let position = ProgramLibrary.clock(store: programStore).position(on: today, calendar: calendar)
        let loggedSets = fetchLoggedSets()
        let rows = RotationTimeline.trackedTimelines(at: position, rotationOffsets: programStore.rotationOffsets)
            .map { entry in
                RotationRow(
                    label: entry.label,
                    timeline: entry.timeline,
                    isStalled: EarlyRotationSuggestion.isStalled(exerciseID: entry.timeline.currentExerciseID, in: loggedSets)
                )
            }
        return ProgramSnapshot(position: position, rotationRows: rows)
    }

    public func acceptEarlyRotation(rotationID: String) {
        programStore.incrementRotationOffset(for: rotationID)
    }

    // MARK: - Starting a workout

    /// The plan `date` (default: today) resolves to — exactly what
    /// `startWorkout(day:)` is about to start, overrides applied.
    public func resolvedPlan(on date: Date? = nil) -> SessionPlan {
        ProgramLibrary.plan(
            on: date ?? clock.now(), calendar: calendar, store: programStore,
            overrides: dayOverrides, coach: coachWorkouts
        )
    }

    @discardableResult
    public func startWorkout(day date: Date? = nil) -> Bool {
        engine.start(plan: resolvedPlan(on: date))
    }

    @discardableResult
    public func startTodaysWorkout() -> Bool {
        startWorkout(day: nil)
    }

    // MARK: - Active session

    public struct SessionSnapshot: Sendable {
        public var phase: SessionPhase
        public var stepNumber: Int
        public var totalSteps: Int
        public var workoutName: String
        /// The current stations step's items, in station order — empty
        /// outside those steps.
        public var stationItems: [PlannedItem]
        public var currentItem: PlannedItem?
        public var currentExercise: Exercise?
        public var restSecondsRemaining: Int
        public var currentTimedExercise: Exercise?
    }

    public func currentSession() -> SessionSnapshot {
        SessionSnapshot(
            phase: engine.phase,
            stepNumber: engine.stepNumber,
            totalSteps: engine.totalSteps,
            workoutName: engine.workoutName,
            stationItems: stationItems(),
            currentItem: engine.currentItem,
            currentExercise: engine.currentItem.flatMap { engine.exercise(for: $0) },
            restSecondsRemaining: engine.restSecondsRemaining,
            currentTimedExercise: engine.currentTimedExercise
        )
    }

    /// The current stations step's items, station order.
    public func stationItems() -> [PlannedItem] {
        guard let state = engine.state, let group = engine.currentGroup else { return [] }
        switch group {
        case .stations(_, let indices):
            return indices.compactMap { state.plan.items[safe: $0] }
        case .single:
            return []
        }
    }

    /// One station's load/reps input plus its ✓ — station `index`
    /// within the current round. Confirming the round's last station
    /// auto-completes the round (the standing rest-auto-runs carve-out).
    @discardableResult
    public func logSet(slot index: Int, load: Double? = nil, reps: Double) -> Bool {
        let items = stationItems()
        guard let item = items[safe: index] else { return false }
        if let load,
           let field = engine.targets.primaryLoadField(for: item, exercise: engine.exercise(for: item)) {
            engine.setLoad(load, field: field.id, for: item.id)
        }
        engine.setEffort(reps, for: item.id)
        engine.confirmEntry(for: item)
        return true
    }

    /// The explicit "Complete Round" — a no-op when the last station's
    /// confirm already auto-completed it.
    public func completeRound() {
        engine.completeRound()
    }

    public func endRoundEarly() {
        engine.endRoundEarly()
    }

    /// Layer 1: confirms station `index`'s pre-filled computed target.
    public func confirmTarget(slot index: Int) {
        guard let item = stationItems()[safe: index] else { return }
        engine.confirmTarget(for: item)
    }

    /// Drives a duration-effort station's stopwatch deterministically.
    public func performTimedEffort(slot index: Int, seconds: Int) {
        guard let item = stationItems()[safe: index] else { return }
        // A per-side hold is one run per side, `seconds` each.
        let runs = engine.exercise(for: item)?.sides.isPerSide == true ? 2 : 1
        for _ in 0..<runs {
            engine.startStopwatch(for: item)
            clock.advance(by: TimeInterval(seconds))
            engine.stopStopwatch()
        }
    }

    /// A tempo/mobility exercise's "Skip" control.
    public func advanceExercise() {
        engine.skipCurrentStep()
    }

    /// A rest step's "Skip Rest" control.
    public func skipRest() {
        engine.skipCurrentStep()
    }

    /// Declines an optional drill occurrence — neutral, never a skip.
    public func passOptionalExercise() {
        engine.passCurrentItem()
    }

    // MARK: - Timed exercises

    public func startTimedExercise() {
        engine.startTimedExercise()
    }

    public func pauseTimedExercise() {
        engine.pauseTimedExercise()
    }

    public func finishPartialTimedExercise() {
        engine.finishPartialTimedExercise()
    }

    public func completeTimedExercise(
        heartRateBPM: Double? = nil,
        watts: Int? = nil,
        cadence: Int? = nil,
        resistance: Int? = nil
    ) {
        if let watts { engine.setTimedMetric(.wattage, to: watts) }
        if let cadence { engine.setTimedMetric(.cadence, to: cadence) }
        if let resistance { engine.setTimedMetric(.resistance, to: resistance) }
        if let heartRateBPM {
            engine.recordTimedHeartRateSample(bpm: heartRateBPM)
        }
        engine.forceCompleteTimedExercise()
    }

    // MARK: - Tempo exercises

    /// Finishes the current tempo exercise with an outcome and persists
    /// it — the driver's equivalent of running out the real countdown.
    public func completeExercise(
        measurement: Double? = nil,
        leftMeasurement: Double? = nil,
        rightMeasurement: Double? = nil,
        weight: Double? = nil,
        note: String? = nil,
        reps: Int? = nil
    ) {
        guard let item = engine.currentItem else { return }
        if let weight {
            engine.setLoad(weight, field: LoggedSetField.totalLoadID, for: item.id)
        }
        if let measurement {
            engine.setMeasurement(String(measurement), side: nil, for: item.id)
        }
        if let leftMeasurement {
            engine.setMeasurement(String(leftMeasurement), side: .left, for: item.id)
        }
        if let rightMeasurement {
            engine.setMeasurement(String(rightMeasurement), side: .right, for: item.id)
        }
        if let note {
            engine.setNote(note, for: item.id)
        }
        if let reps {
            var entry = engine.entry(for: item.id)
            var tempo = entry.tempo ?? (engine.exercise(for: item).map(TempoRunner.initialState(for:)) ?? TempoState(totalPasses: reps))
            tempo.totalPasses = reps
            tempo.pass = reps
            tempo.mode = .complete
            entry.tempo = tempo
            engine.mutateState { $0[entry: item.id] = entry }
        }
        engine.completeTempoItem(item)
    }

    /// A giant-set station's "Swap" control.
    public func swapExercise(slot index: Int, to exerciseID: String) {
        guard let item = stationItems()[safe: index], let slotID = item.slotID else { return }
        engine.swap(slotID: slotID, to: exerciseID)
    }

    /// Editing an already-persisted round in place — finds `exerciseID`'s
    /// set in storage round `round` of the current session.
    public func editLoggedSet(
        round: Int,
        exerciseID: String,
        load: Double? = nil,
        reps: Double? = nil,
        note: String? = nil,
        clearNote: Bool = false
    ) {
        guard let sessionID = engine.activeSessionRowID,
              let set = fetchLoggedSets().first(where: {
                  $0.round?.session?.id == sessionID && $0.round?.roundNumber == round && $0.exerciseID == exerciseID
              }) else {
            return
        }
        engine.editLoggedSet(set, loadValue: load, reps: reps, note: note, clearNote: clearNote)
    }

    // MARK: - Session end

    @discardableResult
    public func endSession() -> Bool {
        engine.finish()
    }

    @discardableResult
    public func discardSession() -> Bool {
        engine.discard()
    }

    /// Resets in-progress state without persisting — force-quit.
    public func reset() {
        engine.reset()
    }

    // MARK: - History (for assertions)

    public func fetchSessions() -> [WorkoutSession] {
        (try? modelContext.fetch(FetchDescriptor<WorkoutSession>())) ?? []
    }

    public func fetchLoggedSets() -> [LoggedSet] {
        (try? modelContext.fetch(FetchDescriptor<LoggedSet>())) ?? []
    }
}
