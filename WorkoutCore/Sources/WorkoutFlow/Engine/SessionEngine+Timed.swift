import Foundation
import WorkoutCore

/// Fixed-duration exercise engine: countdown from anchors, live HR
/// sampling, exercise-authored metric controls, and booking performed
/// time — into the cardio ledger for a cardio plan, as a held `LoggedSet`
/// for any other timed item — when the exercise finishes.
public extension SessionEngine {

    var currentTimedExercise: Exercise? {
        guard let item = currentItem, item.prescription == .timed else { return nil }
        return exercise(for: item)
    }

    var timedState: TimedRunState.Mode {
        state?.timed.mode ?? .idle
    }

    var timedTotalSeconds: Int {
        guard let seconds = currentTimedExercise?.durationSeconds else { return 0 }
        return Self.uiTestClamped(seconds)
    }

    var timedSecondsRemaining: Int {
        guard let state, currentTimedExercise != nil else { return 0 }
        return max(0, timedTotalSeconds - state.timed.servedSeconds(now: now))
    }

    var timedProgress: Double {
        guard timedTotalSeconds > 0 else { return 1 }
        return 1 - Double(timedSecondsRemaining) / Double(timedTotalSeconds)
    }

    var currentTimedHeartRate: Double? {
        currentHeartRate
    }

    /// The current watch reading is meaningful throughout a workout,
    /// even when the current step is a strength station or rest.
    var currentHeartRate: Double? {
        heartRateProvider?.currentHeartRate
    }

    func recordSessionHeartRateSample(bpm: Double) {
        guard let state else { return }
        let elapsed = max(0, Int(clock.now().timeIntervalSince(state.startedAt)))
        let sample = HeartRateSample(elapsedSeconds: elapsed, bpm: bpm)
        // One engine tick should produce at most one whole-session
        // sample even if a manually-driven test ticks twice without
        // advancing its clock.
        if pendingHeartRateSamples.last?.elapsedSeconds == elapsed {
            pendingHeartRateSamples[pendingHeartRateSamples.count - 1] = sample
        } else {
            pendingHeartRateSamples.append(sample)
        }
        // A sample a second must not redraw the session screen or rewrite
        // the saved session. Samples wait here and join the state with the
        // next real change, or after this many have gathered.
        if pendingHeartRateSamples.count >= Self.heartRateFlushThreshold {
            flushHeartRateSamples()
        }
    }

    static let heartRateFlushThreshold = 30

    /// Moves waiting samples into `current`.
    func drainHeartRateSamples(into current: inout SessionState) {
        guard !pendingHeartRateSamples.isEmpty else { return }
        if let first = pendingHeartRateSamples.first,
           current.heartRateSamples.last?.elapsedSeconds == first.elapsedSeconds {
            current.heartRateSamples.removeLast()
        }
        current.heartRateSamples.append(contentsOf: pendingHeartRateSamples)
        pendingHeartRateSamples.removeAll(keepingCapacity: true)
    }

    /// Writes waiting samples into the session state now. Called before
    /// anything reads the samples (ending the session) and periodically.
    func flushHeartRateSamples() {
        guard !pendingHeartRateSamples.isEmpty else { return }
        mutateState { _ in }
    }

    var timedActuals: TimedExerciseActuals {
        state?.timedActuals ?? TimedExerciseActuals()
    }

    func adjustTimedMetric(_ metric: ExerciseMetric, by delta: Int) {
        mutateState { state in
            state.timedActuals.setValue(max(0, state.timedActuals.value(for: metric) + delta), for: metric)
        }
    }

    func setTimedMetric(_ metric: ExerciseMetric, to value: Int) {
        mutateState { $0.timedActuals.setValue(max(0, value), for: metric) }
    }

    func toggleTimedExercise() {
        guard currentTimedExercise != nil else { return }
        switch timedState {
        case .idle, .paused:
            startTimedExercise()
        case .running:
            pauseTimedExercise()
        }
    }

    func startTimedExercise() {
        guard currentTimedExercise != nil, timedState != .running else { return }
        let startedAt = clock.now()
        now = startedAt
        mutateState { state in
            state.timed.mode = .running
            state.timed.runStartedAt = startedAt
        }
    }

    func pauseTimedExercise() {
        guard timedState == .running else { return }
        let pausedAt = clock.now()
        now = pausedAt
        mutateState { state in
            state.timed.elapsedBeforePause = state.timed.servedSeconds(now: pausedAt)
            state.timed.runStartedAt = nil
            state.timed.mode = .paused
        }
    }

    func recordTimedHeartRateSample(bpm: Double) {
        guard let state, let exercise = currentTimedExercise else { return }
        let elapsed = state.timed.servedSeconds(now: clock.now())
        mutateState { current in
            current.cardio.blockSamples.append(HeartRateSample(elapsedSeconds: elapsed, bpm: bpm))
            current.cardio.blockReadings.append(CardioMetricReading(
                elapsedSeconds: elapsed,
                phaseID: exercise.id,
                phaseName: exercise.name,
                resistance: current.timedActuals.resistance,
                cadence: current.timedActuals.cadence,
                wattage: current.timedActuals.wattage,
                heartRate: bpm,
                heartRateZoneIndex: nil
            ))
        }
    }

    func forceCompleteTimedExercise() {
        guard let exercise = currentTimedExercise, let durationSeconds = exercise.durationSeconds else { return }
        mutateState { state in
            state.timed.mode = .idle
            state.timed.runStartedAt = nil
            state.timed.elapsedBeforePause = durationSeconds
        }
        finalizeCurrentTimedExercise()
        advance()
    }

    func finishPartialTimedExercise() {
        guard currentTimedExercise != nil, timedState == .paused, timedSecondsRemaining < timedTotalSeconds else { return }
        finalizeCurrentTimedExercise()
        advance()
    }

    /// Books the finished (or abandoned) timed item's served seconds. A
    /// cardio plan's block folds into the cardio ledger. Any other timed
    /// item — a stretch between strength rounds, a rest-period stretch — is
    /// held time: it is written as a `LoggedSet` with `heldSeconds` and
    /// never reaches the ledger, so it can't be counted as conditioning.
    internal func finalizeCurrentTimedExercise(at date: Date? = nil) {
        guard let item = currentItem, let exercise = currentTimedExercise,
              let durationSeconds = exercise.durationSeconds, let current = state else { return }
        let served = min(durationSeconds, current.timed.servedSeconds(now: clock.now()))
        if current.plan.timedCountsAsCardio(item) {
            mutateState { state in
                state.cardio.finalizeBlock(servedSeconds: served)
                state.timed = TimedRunState()
            }
            return
        }
        if let activeSession {
            _ = recorder.persistTimedHold(
                item: item,
                exercise: exercise,
                servedSeconds: served,
                completed: served >= durationSeconds,
                storageRound: StorageRounds.storageRound(forPlanRound: item.round),
                roundStartedAt: current.groupStartedAt ?? clock.now(),
                session: activeSession,
                at: date
            )
        }
        mutateState { state in
            state.cardio.blockSamples = []
            state.cardio.blockReadings = []
            state.timed = TimedRunState()
        }
    }

    internal func tickTimedExercise(item: PlannedItem) {
        let isRunning = timedState == .running
        if let bpm = heartRateProvider?.currentHeartRate, isRunning {
            recordTimedHeartRateSample(bpm: bpm)
        }
        guard isRunning else { return }
        let remaining = timedSecondsRemaining
        // "10 seconds left" opens the count; the digits follow from 9.
        if remaining > 0, remaining <= 3
            || (remaining < TimeLeftCallout.finalCountSeconds(total: timedTotalSeconds)
                && remaining != lastSpokenTimedCount) {
            lastSpokenTimedCount = remaining
            announcer.speak("\(remaining)")
        } else if let timeLeft = TimeLeftCallout.text(remaining: remaining, total: timedTotalSeconds) {
            // The remaining time is read off the clock, so two ticks can
            // land in the same second: say each mark once.
            let mark = "\(item.id)-\(remaining)"
            if mark != lastTimeLeftCallout {
                lastTimeLeftCallout = mark
                announcer.speak(timeLeft)
            }
        }
        if remaining <= 0 {
            announcer.speak("Done")
            finalizeCurrentTimedExercise()
            advance()
        }
    }

    var timedZoneState: HeartRateZoneState? {
        HeartRateZone.judge(bpm: currentTimedHeartRate, range: currentTimedExercise?.target?.heartRateRange)
    }
}
