import Foundation

/// A tempo exercise's live position — a pure Codable value the engine
/// ticks through `TempoRunner`. Replaces the timer view-model's mutable
/// task state, so crash restore is "decode and continue" and a test
/// drives phases by advancing the clock.
public struct TempoState: Codable, Sendable, Equatable {
    public enum Mode: String, Codable, Sendable {
        case idle
        /// Waiting for the athlete to dial in a rep count (rep-range
        /// exercises) before the first pass starts.
        case awaitingRepCount
        case running
        /// A `.spoken` step is being spoken — no countdown; the engine
        /// reports back when speech finishes.
        case speaking
        case paused
        case complete
    }

    public var mode: Mode = .idle
    /// 1-based pass counter. For a per-side exercise every rep is two
    /// passes; `totalPasses` is already doubled.
    public var pass: Int = 1
    public var stepIndex: Int = 0
    public var remainingInStep: Int = 0
    /// Wall-clock boundary through which `remainingInStep` has already
    /// been reduced. The flow engine advances from this anchor instead
    /// of assuming every callback represents exactly one second, so a
    /// delayed/background callback catches up without stretching tempo.
    public var lastAdvancedAt: Date?
    public var totalPasses: Int
    public var pendingRepCount: Int = 0
    /// Stable for one uninterrupted automatic run. Audio can project and
    /// queue several phase buffers under this identity without restarting at
    /// every phase boundary. Pause/resume deliberately creates a new run.
    public var audioGeneration: String?
    /// Seconds actually run for each adjustable step, in confirm order.
    public var recordedDurations: [Int] = []
    /// Measured held time for the current exercise, by side key ("L", "R",
    /// or "" for a bilateral exercise). One second is added for every
    /// engine second the runner spent in `.running` — a fixed or adjustable
    /// step counting down. A step's spoken announcement and its 3-2-1
    /// count-in overlap that countdown (they never extend it), so they are
    /// inside the count; `.spoken` steps (no countdown), pauses, side-switch
    /// waits, the rep-count dial-in, and time with nothing running are
    /// outside it. Reset by `TempoRunner.start`.
    public private(set) var heldSecondsBySide: [String: Int] = [:]

    /// Total measured held seconds across every side.
    public var heldSeconds: Int { heldSecondsBySide.values.reduce(0, +) }

    /// Measured held seconds for one side's rows; `nil` is bilateral.
    public func heldSeconds(side: ExerciseSide?) -> Int {
        heldSecondsBySide[side?.label ?? ""] ?? 0
    }

    mutating func addHeldSecond(sideLabel: String?) {
        heldSecondsBySide[sideLabel ?? "", default: 0] += 1
    }

    mutating func resetHeldSeconds() {
        heldSecondsBySide = [:]
    }

    public init(totalPasses: Int) {
        self.totalPasses = totalPasses
    }

    private enum CodingKeys: String, CodingKey {
        case mode, pass, stepIndex, remainingInStep, lastAdvancedAt, totalPasses
        case pendingRepCount, audioGeneration, recordedDurations, heldSecondsBySide
    }

    /// A crash-restore snapshot written before held time was measured has
    /// no `heldSecondsBySide` key: it decodes as nothing held yet.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        mode = try container.decode(Mode.self, forKey: .mode)
        pass = try container.decode(Int.self, forKey: .pass)
        stepIndex = try container.decode(Int.self, forKey: .stepIndex)
        remainingInStep = try container.decode(Int.self, forKey: .remainingInStep)
        lastAdvancedAt = try container.decodeIfPresent(Date.self, forKey: .lastAdvancedAt)
        totalPasses = try container.decode(Int.self, forKey: .totalPasses)
        pendingRepCount = try container.decode(Int.self, forKey: .pendingRepCount)
        audioGeneration = try container.decodeIfPresent(String.self, forKey: .audioGeneration)
        recordedDurations = try container.decode([Int].self, forKey: .recordedDurations)
        heldSecondsBySide = try container.decodeIfPresent([String: Int].self, forKey: .heldSecondsBySide) ?? [:]
    }
}

/// What a tempo tick asks the outside world to do.
public enum TempoEffect: Sendable, Equatable {
    /// Speak `text`, falling back to `short` when the estimated duration
    /// overruns `budgetSeconds`.
    case announce(text: String, short: String?, budgetSeconds: TimeInterval?)
    /// Speak and report back via `.spokenFinished` — the step lasts
    /// exactly as long as the speech.
    case announceAndAwait(text: String)
    /// The first side is done; wait for the athlete to set up the other
    /// side and tap Start again.
    case sideSwitch(side: String)
    /// The final pass finished.
    case completed
}

/// The tempo state machine, pure over (`ExerciseTempo`, `SideMode`).
/// Autopilot contract: after start, every phase advances on the clock
/// with only voice announcements; blocked per-side drills and single-rep
/// per-side drills pause at the side boundary so setup-heavy switches
/// require a fresh Start tap.
public enum TempoRunner {

    public static func initialState(for exercise: Exercise) -> TempoState {
        let repetitions = exercise.tempo?.repetitions ?? 1
        return TempoState(totalPasses: totalPasses(perSideCount: repetitions, sides: exercise.sides))
    }

    public static func totalPasses(perSideCount: Int, sides: SideMode) -> Int {
        perSideCount * (sides.isPerSide ? 2 : 1)
    }

    /// "L"/"R" for the current pass of a per-side exercise, honoring the
    /// exercise's ordering; `nil` for bilateral.
    public static func sideLabel(pass: Int, totalPasses: Int, sides: SideMode) -> String? {
        switch sides {
        case .bilateral:
            return nil
        case .alternating:
            return pass % 2 == 1 ? "L" : "R"
        case .blocked:
            return pass <= totalPasses / 2 ? "L" : "R"
        }
    }

    /// Athlete-facing repetition number. The state stores a global pass
    /// counter, but per-side work counts independently on each side.
    public static func repetitionNumber(pass: Int, totalPasses: Int, sides: SideMode) -> Int {
        let pass = min(max(pass, 1), max(totalPasses, 1))
        let repsPerSide = max(totalPasses / 2, 1)
        switch sides {
        case .bilateral:
            return pass
        case .alternating:
            return min((pass + 1) / 2, repsPerSide)
        case .blocked:
            return ((pass - 1) % repsPerSide) + 1
        }
    }

    // MARK: - Actions

    /// Start (or restart) the exercise. Rep-range exercises stop in
    /// `.awaitingRepCount` for a dial-in first.
    public static func start(_ state: inout TempoState, exercise: Exercise) -> [TempoEffect] {
        guard let tempo = exercise.tempo, !tempo.steps.isEmpty,
              state.mode == .idle || state.mode == .complete else { return [] }
        state.pass = 1
        state.stepIndex = 0
        state.recordedDurations = []
        state.resetHeldSeconds()
        state.audioGeneration = UUID().uuidString
        if let repRange = tempo.repRange {
            state.pendingRepCount = repRange.lowerBound
            state.mode = .awaitingRepCount
            return []
        }
        state.totalPasses = totalPasses(perSideCount: tempo.repetitions, sides: exercise.sides)
        return enterStep(&state, exercise: exercise)
    }

    public static func confirmRepCount(_ state: inout TempoState, exercise: Exercise) -> [TempoEffect] {
        guard state.mode == .awaitingRepCount else { return [] }
        state.totalPasses = totalPasses(perSideCount: max(state.pendingRepCount, 1), sides: exercise.sides)
        return enterStep(&state, exercise: exercise)
    }

    public static func adjustPendingRepCount(_ state: inout TempoState, exercise: Exercise, by delta: Int) {
        guard let repRange = exercise.tempo?.repRange else { return }
        state.pendingRepCount = min(max(state.pendingRepCount + delta, repRange.lowerBound), repRange.upperBound)
    }

    public static func pause(_ state: inout TempoState) {
        guard state.mode == .running || state.mode == .speaking else { return }
        state.mode = .paused
    }

    public static func resume(_ state: inout TempoState, exercise: Exercise) -> [TempoEffect] {
        guard state.mode == .paused else { return [] }
        state.audioGeneration = UUID().uuidString
        guard state.remainingInStep <= 0 else {
            state.mode = .running
            return []
        }
        return enterStep(&state, exercise: exercise)
    }

    /// A `.spoken` step's speech finished — move on.
    public static func spokenFinished(_ state: inout TempoState, exercise: Exercise) -> [TempoEffect] {
        guard state.mode == .speaking else { return [] }
        return advanceStep(&state, exercise: exercise)
    }

    /// Whether the running step is one the athlete ends: an adjustable
    /// hold lasts as long as they can hold it, up to its maximum.
    public static func isAthleteEndedHold(_ state: TempoState, exercise: Exercise) -> Bool {
        guard state.mode == .running || state.mode == .paused,
              case .adjustable? = currentStep(state, exercise: exercise)?.timing else { return false }
        return true
    }

    /// The athlete let go: the hold is over and counts for the seconds it
    /// actually lasted, not the maximum the autopilot was counting toward.
    public static func endHold(_ state: inout TempoState, exercise: Exercise) -> [TempoEffect] {
        guard isAthleteEndedHold(state, exercise: exercise),
              case .adjustable(_, let max)? = currentStep(state, exercise: exercise)?.timing else { return [] }
        let held = max - state.remainingInStep
        guard held > 0 else { return [] }
        if !state.recordedDurations.isEmpty {
            state.recordedDurations[state.recordedDurations.count - 1] = held
        }
        state.mode = .running
        state.remainingInStep = 0
        return advanceStep(&state, exercise: exercise)
    }

    public static func stop(_ state: inout TempoState, exercise: Exercise) {
        state = initialState(for: exercise)
    }

    /// One engine-clock second while `.running`.
    public static func tick(_ state: inout TempoState, exercise: Exercise) -> [TempoEffect] {
        guard state.mode == .running else { return [] }
        state.addHeldSecond(sideLabel: sideLabel(pass: state.pass, totalPasses: state.totalPasses, sides: exercise.sides))
        state.remainingInStep -= 1
        if state.remainingInStep > 0 {
            if state.remainingInStep <= 3 {
                return [.announce(text: "\(state.remainingInStep)", short: nil, budgetSeconds: nil)]
            }
            let step = currentStep(state, exercise: exercise)
            if case .fixed(let seconds)? = step?.timing,
               let callout = step?.callouts.first(where: { $0.afterSeconds == seconds - state.remainingInStep }) {
                return [.announce(text: callout.text, short: nil, budgetSeconds: nil)]
            }
            if let total = step?.timing.countdownSeconds,
               let timeLeft = TimeLeftCallout.text(remaining: state.remainingInStep, total: total) {
                return [.announce(text: timeLeft, short: nil, budgetSeconds: nil)]
            }
            return []
        }
        return advanceStep(&state, exercise: exercise)
    }

    // MARK: - Progression

    private static func advanceStep(_ state: inout TempoState, exercise: Exercise) -> [TempoEffect] {
        guard let tempo = exercise.tempo else { return complete(&state) }
        var nextStepIndex = state.stepIndex + 1
        if state.pass == state.totalPasses {
            while tempo.steps.indices.contains(nextStepIndex), tempo.steps[nextStepIndex].betweenRepsOnly {
                nextStepIndex += 1
            }
        }
        if tempo.steps.indices.contains(nextStepIndex) {
            state.stepIndex = nextStepIndex
            return enterStep(&state, exercise: exercise)
        }
        if state.pass < state.totalPasses {
            let currentSide = sideLabel(pass: state.pass, totalPasses: state.totalPasses, sides: exercise.sides)
            state.pass += 1
            state.stepIndex = 0
            let nextSide = sideLabel(pass: state.pass, totalPasses: state.totalPasses, sides: exercise.sides)
            if shouldPauseBeforeSideSwitch(state: state, exercise: exercise),
               let nextSide,
               currentSide != nextSide {
                state.mode = .paused
                state.remainingInStep = 0
                return [.sideSwitch(side: nextSide)]
            }
            return enterStep(&state, exercise: exercise)
        }
        return complete(&state)
    }

    private static func shouldPauseBeforeSideSwitch(state: TempoState, exercise: Exercise) -> Bool {
        guard exercise.sides.isPerSide else { return false }
        if exercise.sides == .blocked { return true }
        return state.totalPasses == 2
    }

    private static func complete(_ state: inout TempoState) -> [TempoEffect] {
        state.mode = .complete
        state.remainingInStep = 0
        return [.announce(text: "Done", short: nil, budgetSeconds: nil), .completed]
    }

    private static func enterStep(_ state: inout TempoState, exercise: Exercise) -> [TempoEffect] {
        guard let tempo = exercise.tempo, tempo.steps.indices.contains(state.stepIndex) else {
            return complete(&state)
        }
        let step = tempo.steps[state.stepIndex]
        let isFirstStep = state.stepIndex == 0
        let announcement: String
        if isFirstStep, let side = sideLabel(pass: state.pass, totalPasses: state.totalPasses, sides: exercise.sides) {
            let sideName = side == "L" ? "Left" : "Right"
            let rep = repetitionNumber(pass: state.pass, totalPasses: state.totalPasses, sides: exercise.sides)
            announcement = "\(sideName), rep \(rep). \(step.label)"
        } else if state.pass > 1, isFirstStep {
            announcement = "Rep \(state.pass). \(step.label)"
        } else {
            announcement = step.label
        }

        switch step.timing {
        case .spoken:
            state.mode = .speaking
            state.remainingInStep = 0
            return [.announceAndAwait(text: announcement)]
        case .fixed(let seconds):
            state.mode = .running
            state.remainingInStep = seconds
            // The announcement's budget is everything BEFORE the 3-2-1
            // count-in starts, never the whole window.
            let budget = TimeInterval(max(seconds - 3, 1))
            return [.announce(text: announcement, short: step.label, budgetSeconds: budget)]
        case .adjustable(_, let max):
            // Autopilot: auto-select the prescribed maximum (full effort,
            // the safe end of a range that varies by capability, not by
            // session) and log exactly that.
            state.mode = .running
            state.remainingInStep = max
            state.recordedDurations.append(max)
            let budget = TimeInterval(Swift.max(max - 3, 1))
            return [.announce(text: announcement, short: step.label, budgetSeconds: budget)]
        }
    }

    // MARK: - Reads

    /// Whether the running step is inside its closing count: the last 10
    /// seconds of a step of 30 seconds or more, the last 3 of a shorter one.
    public static func isInFinalCount(_ state: TempoState, exercise: Exercise) -> Bool {
        let total = currentStep(state, exercise: exercise)?.timing.countdownSeconds ?? 0
        return state.remainingInStep <= TimeLeftCallout.finalCountSeconds(total: total)
    }

    public static func currentStep(_ state: TempoState, exercise: Exercise) -> TempoStep? {
        guard let tempo = exercise.tempo, tempo.steps.indices.contains(state.stepIndex) else { return nil }
        return tempo.steps[state.stepIndex]
    }

    /// Passes that actually finished — full credit for `.idle` (a manual
    /// ✓ on a never-started exercise logs the prescribed work) and
    /// `.complete`; `pass - 1` mid-run.
    public static func completedPasses(_ state: TempoState) -> Int {
        switch state.mode {
        case .complete, .idle:
            return state.totalPasses
        default:
            return max(0, state.pass - 1)
        }
    }
}
