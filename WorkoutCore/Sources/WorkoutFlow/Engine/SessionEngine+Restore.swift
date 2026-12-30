import Foundation
import SwiftData
import WorkoutCore

/// Resume-or-reap, never linger — crash restore decodes the one
/// `SessionState` value and continues; anything stale resolves through
/// the content rule (empty shell deleted, real work finalized partial).
public extension SessionEngine {

    /// Peeks the saved in-flight state without consuming it. A stale
    /// (not-today) snapshot is silently reaped on the spot.
    @discardableResult
    func checkForResumeOffer(calendar: Calendar = .current) -> ResumeOffer? {
        unfinishedWorkout = nil
        guard state == nil else { return nil }
        guard let saved = SessionStateStore.load() else { return nil }

        guard calendar.isDate(saved.startedAt, inSameDayAs: clock.now()) else {
            reapInFlight(state: saved)
            return nil
        }
        guard let session = history.workoutSession(id: saved.sessionRowID), !session.isComplete else {
            SessionStateStore.clear()
            return nil
        }
        let logged = Set(session.loggedSets.compactMap(\.plannedItemID))
        let unwritten = saved.plan.items.filter {
            $0.role == .work && saved.entries[$0.id]?.status == .confirmed && !logged.contains($0.id)
        }
        unfinishedWorkout = ResumeOffer(
            workoutName: saved.plan.dayName, title: saved.plan.dayTitle, sessionID: session.id,
            setCount: (session.hardSetCount > 0 ? session.hardSetCount : session.totalSets) + unwritten.count
        )
        return unfinishedWorkout
    }

    /// "End workout" on the question after a restart: what was logged stays
    /// in history, the same as "Save and finish". Only a workout with
    /// nothing in it disappears.
    @discardableResult
    func declineResumeOffer() -> SessionReapResult? {
        guard let saved = SessionStateStore.load() else { return nil }
        return reapInFlight(state: saved)
    }

    /// Restores the in-flight session — same-day only; a session started
    /// on a different calendar day is reaped silently.
    @discardableResult
    func restoreActiveSessionIfNeeded(
        sessionID expectedSessionID: String? = nil,
        calendar: Calendar = .current
    ) -> Bool {
        guard state == nil, modelContext != nil else { return false }
        guard let saved = SessionStateStore.load() else { return false }
        guard expectedSessionID == nil || saved.sessionRowID == expectedSessionID else { return false }

        guard calendar.isDate(saved.startedAt, inSameDayAs: clock.now()) else {
            reapInFlight(state: saved)
            return false
        }
        guard let session = history.workoutSession(id: saved.sessionRowID), !session.isComplete else {
            SessionStateStore.clear()
            return false
        }

        activeSession = session
        history.excludedSessionID = session.id
        isFinalized = false
        groups = StepGroups.groups(for: saved.plan)
        var restored = saved
        restored.savedAt = nil
        restored.groupIndex = min(max(0, saved.groupIndex), max(0, groups.count - 1))
        // A tempo that was mid-run when the app died resumes paused —
        // the athlete taps ▶ to continue, never a timer running "behind"
        // a fresh launch.
        for (itemID, entry) in restored.entries {
            guard var tempo = entry.tempo else { continue }
            if let item = restored.plan.items.first(where: { $0.id == itemID }),
               let exercise = exercise(for: item) {
                normalizeTempoState(&tempo, for: exercise)
            }
            if tempo.mode == .running || tempo.mode == .speaking {
                tempo.mode = .paused
            }
            var updated = entry
            updated.tempo = tempo
            restored.entries[itemID] = updated
        }
        state = inUnitInUse(restored)
        unfinishedWorkout = nil
        now = clock.now()
        if let loggedAt = passLoggedSteps(in: session) {
            // A rest counts from the set before it; any other step opens anew.
            enterCurrentGroup(resumingStartedAt: phase == .rest ? loggedAt : nil)
            guard phase != .complete else { return true }
        } else {
            enterCurrentGroup(resumingStartedAt: saved.groupStartedAt)
        }
        startTick()
        persistActiveState()
        return true
    }

    /// The log is written first and the place in the workout right after it.
    /// When the app ended in between, the saved place is behind the log: a
    /// step that has its sets there is done, with the numbers logged, and
    /// must not be asked for or written again. Returns when the last of them
    /// was logged, or `nil` when the two agree.
    private func passLoggedSteps(in session: WorkoutSession) -> Date? {
        guard var current = state else { return nil }
        let logged = Dictionary(grouping: session.loggedSets.filter { $0.plannedItemID != nil }) { $0.plannedItemID ?? "" }
        func rows(_ index: Int) -> [LoggedSet] {
            current.plan.items[safe: index].flatMap { logged[$0.id] } ?? []
        }
        guard let last = groups.indices.last(where: { step in
            step >= current.groupIndex && groups[step].itemIndices.contains { !rows($0).isEmpty }
        }) else { return nil }

        for index in groups[current.groupIndex...last].flatMap(\.itemIndices) {
            guard let item = current.plan.items[safe: index], let set = rows(index).first else { continue }
            if current[entry: item.id].status == .pending {
                if set.exerciseID == item.exerciseID { carryLoggedNumbers(of: set, for: item, in: &current) }
                current[entry: item.id].status = .confirmed
            }
        }
        let loggedAt = groups[last].itemIndices.flatMap(rows).map(\.date).max() ?? clock.now()
        for timing in session.activityTimings where timing.endedAt == nil && timing.activityIndex <= last {
            timing.finish(at: loggedAt, skipped: false)
        }
        current.groupIndex = last + 1
        current.restAdjustmentSeconds = nil
        current.stopwatchItemID = nil
        current.stopwatchStartedAt = nil
        current.timed = TimedRunState()
        current.cardio.blockSamples = []
        current.cardio.blockReadings = []
        state = current
        return loggedAt
    }

    func applicationDidBecomeActive() {
        // Yesterday's unfinished workout is saved, not offered again.
        if unfinishedWorkout != nil { checkForResumeOffer() }
        guard phase != .notStarted, phase != .complete else { return }
        // Reconcile every deadline immediately. Background audio normally
        // keeps callbacks flowing, but interruption, memory pressure, or
        // a terminated audio route can still delay execution.
        tick()
        // The per-second loop doesn't reliably survive suspension —
        // re-arm it whenever a session is live.
        startTick()
        persistActiveState()
    }

    /// The one reap rule, by CONTENT: no logged outcomes anywhere means
    /// the shell is deleted; real work is finalized as a partial session
    /// whose duration spans start to the last real thing that happened.
    @discardableResult
    internal func reapInFlight(state saved: SessionState) -> SessionReapResult {
        defer {
            SessionStateStore.clear()
            unfinishedWorkout = nil
        }
        guard let modelContext,
              let session = history.workoutSession(id: saved.sessionRowID),
              !session.isComplete else {
            return .deleted
        }

        let servedCardioSeconds = saved.cardioSeconds(now: clock.now())
        let ended = keepUnsavedWork(of: saved, in: session)
        let lastLoggedDate = session.loggedSets.map(\.date).max()
        let hasLoggedOutcomes = lastLoggedDate != nil || servedCardioSeconds > 0

        // Both a deletion and a partial finalize are "this session is
        // over now" from the watch/Live Activity's point of view.
        onSessionEnded?()

        guard hasLoggedOutcomes else {
            modelContext.delete(session)
            _ = recorder.save(action: "Could not reap empty in-flight session")
            return .deleted
        }

        let secondsFromLogged = lastLoggedDate.map { max(0, Int($0.timeIntervalSince(session.date))) } ?? 0
        let duration = max(secondsFromLogged, servedCardioSeconds)
        session.durationSeconds = duration
        session.endedEarly = ended.endedEarly(loggedItemIDs: Set(session.loggedSets.compactMap(\.plannedItemID)))
        session.isComplete = true
        recorder.persistHeartRate(samples: saved.heartRateSamples, session: session)
        _ = recorder.save(action: "Could not finalize partial in-flight session")
        return .finalizedPartial(durationSeconds: duration)
    }

    /// Writes what only the in-flight state knows: the confirmed sets of a
    /// circuit round that was not complete yet, a drill whose timer ran, the
    /// time served on a timed step and the cardio of the whole workout.
    /// Returns the state after that; the engine itself is left as it was.
    private func keepUnsavedWork(of saved: SessionState, in session: WorkoutSession) -> SessionState {
        let live = (state: state, session: activeSession, groups: groups, finalized: isFinalized, win: liveWin)
        defer {
            state = live.state
            activeSession = live.session
            groups = live.groups
            isFinalized = live.finalized
            liveWin = live.win
        }
        state = inUnitInUse(saved)
        activeSession = session
        groups = StepGroups.groups(for: saved.plan)
        _ = passLoggedSteps(in: session)
        // Nothing here is a step of a running workout: no alerts, no Watch.
        isFinalized = true
        // When the work was done, not when the question was answered.
        let date = saved.savedAt ?? saved.groupStartedAt ?? saved.startedAt

        if case .stations = currentGroup, hasPersistableRoundWork {
            _ = persistCurrentRound(requireAll: false, at: date)
        }
        if let item = currentItem, hasTempoProgress(item) {
            _ = persistTempo(item: item, fullCreditIfIdle: false, at: date)
        }
        // A hold that was still running is not work on its own.
        if let item = currentItem, item.prescription == .timed,
           saved.plan.timedCountsAsCardio(item) || !session.loggedSets.isEmpty {
            finalizeCurrentTimedExercise(at: date)
        }
        let ended = state ?? saved
        recorder.persistCardioLog(ledger: ended.cardio, session: session)
        return ended
    }
}
