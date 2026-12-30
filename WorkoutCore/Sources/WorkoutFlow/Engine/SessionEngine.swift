import Foundation
import Observation
import SwiftData
import WorkoutCore

/// Where the encoded `SessionState` lives between launches — decode and
/// continue is the whole crash-restore story.
public enum SessionStateStore {
    public static let key = "activeSessionState.v4"

    public static func load() -> SessionState? {
        guard let data = AppGroup.appDefaults.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(SessionState.self, from: data)
    }

    public static func save(_ state: SessionState) {
        guard let data = try? JSONEncoder().encode(state) else { return }
        AppGroup.appDefaults.set(data, forKey: key)
    }

    public static func clear() {
        AppGroup.appDefaults.removeObject(forKey: key)
    }
}

/// The outcome of the resume-or-reap rule — identical to the shipped
/// semantics: an empty in-flight shell is deleted; real logged content
/// is finalized as a genuine partial workout.
public enum SessionReapResult: Equatable, Sendable {
    case deleted
    case finalizedPartial(durationSeconds: Int)
}

public struct ResumeOffer: Equatable, Sendable {
    public let workoutName: String
    /// "Pull", without what the day trains.
    public let title: String
    public let sessionID: String
    /// Sets done so far, also those of a round that is not complete yet.
    public let setCount: Int
}

/// The session's step vocabulary — the same words the whole app
/// (and the haptics/Live Activity wiring) has always keyed off.
public enum SessionPhase: Equatable, Sendable {
    case notStarted
    case superset
    case exercise
    case rest
    case timed
    case complete
}

/// THE session engine — owns one Codable `SessionState`, one 1 Hz tick,
/// and the actions every surface calls. Decisions happen here; views
    /// render what the engine derives. Collaborators: `SessionRecorder`
    /// (the only writer), `HistoryService` (the only reader),
    /// `TargetService` (targets/judgments/load suggestions), `TempoRunner`
    /// (pure phase machine).
@MainActor
@Observable
public final class SessionEngine {
    public let clock: WorkoutClock
    public let programStore: ProgramProgressStore
    public let recorder: SessionRecorder
    public let history: HistoryService
    public let targets: TargetService
    let announcer: SessionAnnouncing

    public var modelContext: ModelContext? {
        didSet {
            recorder.modelContext = modelContext
            history.modelContext = modelContext
        }
    }

    public var heartRateProvider: HeartRateProviding?
    public var onSessionStarted: (() -> Void)?
    public var onSessionEnded: (() -> Void)?
    /// A lightweight projection hook for system surfaces that must react as
    /// soon as a deadline changes (notifications and timestamped Watch
    /// haptics). Consumers must derive from the engine; no state flows back.
    public var onSessionStateChanged: (() -> Void)?
    public var onWatchHapticCue: ((WatchHapticSchedule.Cue) -> Void)?

    public internal(set) var state: SessionState?
    /// Ticked once a second while a session runs — countdown reads
    /// derive from anchors plus this.
    public internal(set) var now: Date
    public var persistenceError: String? {
        get { recorder.persistenceError }
        set { recorder.persistenceError = newValue }
    }

    var activeSession: WorkoutSession?
    var groups: [StepGroups.Group] = []
    var currentTiming: WorkoutActivityTiming?
    struct SkipUndo {
        var before: SessionState
        var after: SessionState
        var skippedAt: Date
        var skippedTiming: WorkoutActivityTiming?
        var nextTiming: WorkoutActivityTiming?
        var loggedSetIDs: Set<String>
        /// The rows the skip itself wrote (a drill's partial work).
        var skipWrittenSetIDs: Set<String>
    }
    var skipUndo: SkipUndo?
    /// A set taken out of this workout, until the walk moves on.
    struct RemovalUndo {
        var removed: RemovedLoggedSets
        var itemID: String
        var entry: EntryState
        var groupIndex: Int
    }
    var removalUndo: RemovalUndo?
    /// Today's workout that the app was closed in, until it goes on or ends.
    public internal(set) var unfinishedWorkout: ResumeOffer?
    /// Heart-rate samples not yet written into `state`; see
    /// `recordSessionHeartRateSample`.
    @ObservationIgnored var pendingHeartRateSamples: [HeartRateSample] = []
    var tickTask: Task<Void, Never>?
    var graceTask: Task<Void, Never>?
    var spokenTask: Task<Void, Never>?
    /// The last "time left" mark spoken for a timed block (item + seconds),
    /// so one mark is never said twice.
    var lastTimeLeftCallout: String?
    /// The last second spoken in a timed block's closing count.
    var lastSpokenTimedCount: Int?
    /// True while the plan's final group has completed and the session
    /// has been finalized (phase reads `.complete` until `reset()`).
    var isFinalized = false

    /// UI-neutral event counters. Views animate/haptically acknowledge these
    /// transitions, while the engine remains the only place that decides a
    /// set was completed or a meaningful training win occurred.
    public internal(set) var setCompletionSequence = 0
    public internal(set) var liveWinSequence = 0
    public internal(set) var liveWin: TrainingAchievement?
    /// The logged row `liveWin` belongs to.
    public internal(set) var liveWinItemID: String?
    var celebratedExerciseIDs = Set<String>()

    public let regularRestSeconds = 60

    public let gyms: GymStore
    @ObservationIgnored nonisolated(unsafe) private var unitObserver: (any NSObjectProtocol)?
    /// The gym of a plan that is starting, before it is the session's state.
    private var startingGymID: String?

    public init(
        clock: WorkoutClock = SystemClock(),
        programStore: ProgramProgressStore = .shared,
        announcer: SessionAnnouncing = SilentAnnouncer(),
        gyms: GymStore = .shared
    ) {
        self.gyms = gyms
        self.clock = clock
        self.programStore = programStore
        self.announcer = announcer
        self.now = clock.now()
        self.recorder = SessionRecorder(clock: clock)
        self.history = HistoryService()
        self.targets = TargetService(history: history, clock: clock)
        targets.coachLoad = { [weak self] item in self?.state?.plan.coachLoad(for: item) }
        targets.gym = { [weak self] in
            gyms.gym(id: self?.startingGymID ?? self?.state?.plan.gymID) ?? gyms.usualGym
        }
        announcer.setTempoTimelineEndedHandler { [weak self] in
            guard let self, self.phase != .notStarted, self.phase != .complete else { return }
            self.tick()
            self.startTick()
        }
        // At once, before anything on screen shows the old number with the
        // new unit.
        unitObserver = NotificationCenter.default.addObserver(
            forName: AthleteStore.unitDidChange, object: nil, queue: nil
        ) { [weak self] _ in
            if Thread.isMainThread {
                MainActor.assumeIsolated { self?.followUnit() }
            } else {
                Task { @MainActor in self?.followUnit() }
            }
        }
    }

    deinit {
        unitObserver.map(NotificationCenter.default.removeObserver)
    }

    // MARK: - Phase

    /// The session's current step kind — same vocabulary the whole app
    /// has always used.
    public var phase: SessionPhase {
        guard let state, activeOrHeadless else { return .notStarted }
        if isFinalized || !groups.indices.contains(state.groupIndex) { return .complete }
        switch groups[state.groupIndex] {
        case .stations: return .superset
        case .single(let index):
            guard let item = state.plan.items[safe: index] else { return .complete }
            switch item.role {
            case .work, .restStretch: return item.prescription == .timed ? .timed : .exercise
            case .rest: return .rest
            }
        }
    }

    private var activeOrHeadless: Bool { state != nil }

    public var plan: SessionPlan? { state?.plan }
    public var workoutName: String { state?.plan.dayName ?? "" }
    public var isTestWeek: Bool { state?.plan.isTestWeek ?? false }
    public var startedAt: Date? { state?.startedAt }

    public var elapsedSeconds: Int {
        guard let startedAt = state?.startedAt else { return 0 }
        return max(0, Int(now.timeIntervalSince(startedAt)))
    }

    public var currentGroup: StepGroups.Group? {
        guard let state else { return nil }
        return groups[safe: state.groupIndex]
    }

    /// The single current item for `.single` groups; `nil` mid-round on
    /// a stations step.
    public var currentItem: PlannedItem? {
        guard let state, case .single(let index) = currentGroup else { return nil }
        return state.plan.items[safe: index]
    }

    public var stepNumber: Int { (state?.groupIndex ?? 0) + 1 }

    /// The live stations round number, for round-advance haptics.
    public var currentRoundNumber: Int? {
        if case .stations(let round, _) = currentGroup { return round }
        return nil
    }
    public var totalSteps: Int { groups.count }

    /// Where the athlete is in the work itself. Rests are not counted; while
    /// one runs, this is the set or round coming up.
    public struct WorkPosition: Equatable, Sendable {
        /// "Set", "Round" or "Exercise".
        public var noun: String
        public var number: Int
        public var total: Int

        public var text: String { "\(noun) \(number) of \(total)" }
    }

    /// `nil` when there is only one thing to do.
    public var workPosition: WorkPosition? {
        guard let state else { return nil }
        let isRest = groups.map { group -> Bool in
            guard case .single(let index) = group else { return false }
            return state.plan.items[safe: index]?.role != .work
        }
        let total = isRest.filter { !$0 }.count
        guard total > 1 else { return nil }
        let before = isRest.prefix(state.groupIndex).filter { !$0 }.count
        let noun: String
        if state.plan.ordering == .slotMajor {
            noun = "Set"
        } else {
            let rounds = groups.filter { if case .stations = $0 { true } else { false } }.count
            noun = rounds == 0 ? "Exercise" : (rounds == total ? "Round" : "Part")
        }
        return WorkPosition(noun: noun, number: min(before + 1, total), total: total)
    }

    public func item(withID itemID: String) -> PlannedItem? {
        state?.plan.items.first { $0.id == itemID }
    }

    public func exercise(for item: PlannedItem) -> Exercise? {
        guard let exerciseID = item.exerciseID else { return nil }
        if let known = Catalog.exercise(id: exerciseID) { return known }
        return Catalog.exercise(
            id: exerciseID,
            fallbackName: item.exerciseName ?? exerciseID,
            fallbackPattern: "",
            fallbackLogsAsSet: true
        )
    }

    public func entry(for itemID: String) -> EntryState {
        state?[entry: itemID] ?? EntryState()
    }

    public var activeSessionRowID: String? {
        guard phase != .notStarted, phase != .complete else { return nil }
        return activeSession?.id
    }

    public func isActiveSessionRow(_ session: WorkoutSession) -> Bool {
        activeSessionRowID == session.id
    }

    // MARK: - Lifecycle

    /// Starts a dated plan. A lingering in-flight session is reaped by
    /// content first — starting fresh never silently orphans one.
    @discardableResult
    public func start(plan: SessionPlan) -> Bool {
        var plan = plan
        // The session records where it ran.
        let gym = gyms.gymInUse(plan)
        plan.gymID = gym.isStandard ? nil : gym.id
        startingGymID = plan.gymID
        defer { startingGymID = nil }
        if let staleState = SessionStateStore.load() {
            reapInFlight(state: staleState)
        }
        unfinishedWorkout = nil
        recorder.persistenceError = nil
        let startDate = clock.now()
        pendingHeartRateSamples = []

        guard let session = recorder.beginSession(plan: plan, startedAt: startDate) ?? headlessSession() else {
            return false
        }

        var newState = SessionState(plan: plan, sessionRowID: session?.id ?? "", startedAt: startDate)
        newState.loadUnit = .current
        if let firstTimedID = plan.items.lazy.compactMap({ item -> String? in
            item.prescription == .timed ? item.exerciseID : nil
        }).first, let actuals = history.mostRecentTimedActuals(forExerciseID: firstTimedID) {
            newState.timedActuals = actuals
        }

        now = startDate
        activeSession = session ?? nil
        history.excludedSessionID = (session ?? nil)?.id
        if let session {
            let snapshots = plan.items.compactMap { item in
                targets.snapshot(
                    sessionID: session.id,
                    item: item,
                    exercise: item.exerciseID.flatMap(Catalog.exercise(id:))
                )
            }
            guard recorder.persistTargetSnapshots(snapshots) else {
                _ = recorder.discard(session)
                activeSession = nil
                history.excludedSessionID = nil
                return false
            }
        }
        isFinalized = false
        groups = StepGroups.groups(for: plan)
        state = newState
        enterCurrentGroup()
        startTick()

        onSessionStarted?()
        return true
    }

    /// A store-less run (watch/previews) still runs end to end.
    private func headlessSession() -> WorkoutSession?? {
        modelContext == nil ? .some(nil) : nil
    }

    /// Saves whatever was logged so far and marks the session complete.
    @discardableResult
    public func finish() -> Bool {
        guard finishPresentingSummary() else { return false }
        reset()
        return true
    }

    /// Saves a partial workout and retains its frozen state so the same
    /// completion summary used after a natural finish can be presented.
    /// `reset()` is deliberately deferred to the summary's Done action.
    @discardableResult
    public func finishPresentingSummary() -> Bool {
        cancelTasks()
        announcer.stop()

        var currentTimingSkipped = true
        if case .stations = currentGroup, hasPersistableRoundWork {
            guard persistCurrentRound(requireAll: false) else { return false }
            currentTimingSkipped = false
        }
        if let item = currentItem, hasTempoProgress(item) {
            guard persistTempo(item: item, fullCreditIfIdle: false) else { return false }
            currentTimingSkipped = false
        }
        if let state, case .single(let index) = currentGroup,
           state.plan.items[safe: index]?.prescription == .timed {
            if state.timed.servedSeconds(now: clock.now()) > 0 {
                currentTimingSkipped = false
            }
            finalizeCurrentTimedExercise()
        }
        guard recorder.finishTiming(currentTiming, skipped: currentTimingSkipped) else { return false }
        currentTiming = nil

        flushHeartRateSamples()
        if let activeSession, let state {
            recorder.persistCardioLog(ledger: state.cardio, session: activeSession)
            recorder.persistHeartRate(samples: state.heartRateSamples, session: activeSession)
            let endedEarly = state.endedEarly(loggedItemIDs: Set(activeSession.loggedSets.compactMap(\.plannedItemID)))
            guard recorder.finalize(activeSession, durationSeconds: elapsedSeconds, endedEarly: endedEarly) else { return false }
        }
        isFinalized = true
        SessionStateStore.clear()
        onSessionEnded?()
        return true
    }

    /// Discards the in-progress session and everything logged inside it.
    @discardableResult
    public func discard() -> Bool {
        cancelTasks()
        announcer.stop()
        guard recorder.finishTiming(currentTiming, skipped: true) else { return false }
        currentTiming = nil
        if let activeSession {
            guard recorder.discard(activeSession) else { return false }
        }
        onSessionEnded?()
        reset()
        return true
    }

    public func setSessionNote(_ note: String) {
        guard let activeSession else { return }
        recorder.setNote(note, on: activeSession)
    }

    public func reset() {
        cancelTasks()
        announcer.stop()
        SessionStateStore.clear()
        unfinishedWorkout = nil
        state = nil
        groups = []
        activeSession = nil
        liveWin = nil
        celebratedExerciseIDs = []
        history.excludedSessionID = nil
        currentTiming = nil
        removalUndo = nil
        isFinalized = false
        now = clock.now()
    }

    func cancelTasks() {
        tickTask?.cancel()
        graceTask?.cancel()
        spokenTask?.cancel()
        tickTask = nil
        graceTask = nil
        spokenTask = nil
    }

    // MARK: - Group walk

    func enterCurrentGroup(resumingStartedAt: Date? = nil) {
        guard var current = state else { return }
        guard groups.indices.contains(current.groupIndex) else {
            finalizeSession()
            return
        }
        let startedAt = resumingStartedAt ?? clock.now()
        now = clock.now()
        current.groupStartedAt = startedAt
        if resumingStartedAt == nil { current.restAdjustmentSeconds = nil }
        state = current
        beginTiming(startedAt: startedAt)

        switch groups[current.groupIndex] {
        case .stations(_, let indices):
            if resumingStartedAt == nil {
                for index in indices {
                    guard let item = current.plan.items[safe: index],
                          let exercise = exercise(for: item), exercise.tempo != nil,
                          state?[entry: item.id].tempo == nil else { continue }
                    var entry = current[entry: item.id]
                    entry.tempo = TempoRunner.initialState(for: exercise)
                    current[entry: item.id] = entry
                    state = current
                }
                current = state ?? current
            }
        case .single(let index):
            guard let item = current.plan.items[safe: index] else { break }
            switch item.role {
            case .work, .restStretch:
                // Presentation follows the PRESCRIPTION: only a tempo
                // item gets a runner and the "tap play" prompt. An
                // .effort single (slot-major straight set) is a station
                // — pills, target, confirm — never a dead tempo shell.
                if resumingStartedAt == nil, item.prescription == .tempo {
                    seedTempoEntry(for: item)
                    announceTempoEntry(item)
                } else if resumingStartedAt == nil, item.prescription == .timed {
                    var entryState = current
                    entryState.timed = TimedRunState()
                    entryState.cardio.blockSamples = []
                    entryState.cardio.blockReadings = []
                    state = entryState
                    if let exercise = exercise(for: item) {
                        announcer.speak("\(exercise.name). Tap play when ready.")
                    }
                }
            case .rest:
                announcer.speak("Rest")
            }
        }
        persistActiveState()
    }

    func seedTempoEntry(for item: PlannedItem) {
        guard var current = state, let exercise = exercise(for: item) else { return }
        var entry = current[entry: item.id]
        entry.tempo = TempoRunner.initialState(for: exercise)
        current[entry: item.id] = entry
        state = current
    }

    func normalizeTempoState(_ tempo: inout TempoState, for exercise: Exercise) {
        guard tempo.mode != .complete, let spec = exercise.tempo else { return }
        let perSideCount = spec.repRange == nil
            ? spec.repetitions
            : max(tempo.pendingRepCount, spec.repetitions)
        let expectedTotal = TempoRunner.totalPasses(
            perSideCount: max(perSideCount, 1),
            sides: exercise.sides
        )
        guard tempo.totalPasses != expectedTotal else { return }
        tempo.totalPasses = expectedTotal
        tempo.pass = min(max(tempo.pass, 1), expectedTotal)
    }

    func announceTempoEntry(_ item: PlannedItem) {
        guard let exercise = exercise(for: item) else { return }
        if let variation = exercise.roundVariation(forRound: circuitRound(of: item)) {
            announcer.speak("\(exercise.name), \(variation). Tap play when ready.")
        } else {
            announcer.speak("\(exercise.name). Tap play when ready.")
        }
    }

    /// The circuit round an item belongs to, for round-varying positions.
    func circuitRound(of item: PlannedItem) -> Int {
        max(1, item.round)
    }

    /// Advances past the current group.
    func advance(skipped: Bool = false) {
        guard var current = state else { return }
        graceTask?.cancel()
        spokenTask?.cancel()
        guard recorder.finishTiming(currentTiming, skipped: skipped) else { return }
        currentTiming = nil
        current.groupIndex += 1
        state = current
        enterCurrentGroup()
    }

    func finalizeSession() {
        guard !isFinalized else { return }
        now = clock.now()
        flushHeartRateSamples()
        if let activeSession, let state {
            recorder.persistCardioLog(ledger: state.cardio, session: activeSession)
            recorder.persistHeartRate(samples: state.heartRateSamples, session: activeSession)
            guard recorder.finalize(activeSession, durationSeconds: elapsedSeconds, endedEarly: false) else { return }
        }
        isFinalized = true
        SessionStateStore.clear()
        tickTask?.cancel()
        tickTask = nil
        announcer.stop()
        onSessionEnded?()
    }

    private func beginTiming(startedAt: Date) {
        currentTiming = nil
        guard let state, let activeSession,
              let metadata = timingMetadata(for: groups[safe: state.groupIndex]) else { return }
        currentTiming = recorder.beginTiming(
            session: activeSession,
            activityIndex: state.groupIndex,
            kind: metadata.kind,
            label: metadata.label,
            scheduledSeconds: metadata.scheduled,
            startedAt: startedAt
        )
        if let resumed = currentTiming, resumed.startedAt != startedAt {
            var current = state
            current.groupStartedAt = resumed.startedAt
            self.state = current
        }
    }

    private func timingMetadata(for group: StepGroups.Group?) -> (kind: WorkoutActivityTimingKind, label: String, scheduled: Int?)? {
        guard let state, let group else { return nil }
        switch group {
        case .stations:
            return (.superset, "Giant Set", nil)
        case .single(let index):
            guard let item = state.plan.items[safe: index] else { return nil }
            switch item.role {
            case .work, .restStretch:
                let exercise = exercise(for: item)
                if item.prescription == .timed {
                    return (.timed, exercise?.name ?? item.exerciseName ?? "Exercise", exercise?.durationSeconds)
                }
                return (.exercise, exercise?.name ?? item.exerciseName ?? "Exercise", exercise?.tempo?.totalTargetSeconds)
            case .rest:
                guard case .rest(let seconds) = item.prescription else { return (.rest, "Rest", nil) }
                return (.rest, "Rest", seconds)
            }
        }
    }

    // MARK: - Tick

    /// UI-automation seam: under `UITEST_FAST_TIMERS` every athlete-scale
    /// countdown collapses to seconds so a UI walk exercises TRANSITIONS,
    /// not durations. Survives the injected clock — a UI test runs out of
    /// process and can't drive a `ManualClock`.
    public static func uiTestClamped(_ seconds: Int) -> Int {
        ProcessInfo.processInfo.environment["UITEST_FAST_TIMERS"] != nil ? min(seconds, 2) : seconds
    }

    func startTick() {
        tickTask?.cancel()
        tickTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                try? await self.clock.sleep(seconds: 1)
                if Task.isCancelled { return }
                self.tick()
            }
        }
    }

    /// One engine second: refresh `now`, then let the current step react.
    func tick() {
        now = clock.now()
        followUnit()
        defer {
            announcer.updateTempoAudio(tempoAudioSchedule)
            onSessionStateChanged?()
        }
        guard let state, !isFinalized else { return }
        if let bpm = heartRateProvider?.currentHeartRate {
            recordSessionHeartRateSample(bpm: bpm)
        }
        switch groups[safe: state.groupIndex] {
        case .single(let index):
            guard let item = state.plan.items[safe: index] else { return }
            switch item.role {
            case .rest:
                tickRest(item: item)
            case .work, .restStretch:
                if item.prescription == .timed {
                    tickTimedExercise(item: item)
                } else {
                    tickTempo(item: item)
                }
            }
        case .stations(_, let indices):
            // A tempo exercise composed into a station runs the same
            // runner as a circuit drill — guidance only; logging stays
            // the station's confirm, so completion never advances.
            for index in indices {
                guard let item = state.plan.items[safe: index] else { continue }
                tickTempo(item: item, guidanceOnly: true)
            }
        case nil:
            break
        }
    }

    // MARK: - Rest

    public var restTotalSeconds: Int {
        guard let item = currentItem, case .rest(let seconds) = item.prescription else { return 0 }
        return max(0, Self.uiTestClamped(seconds) + (state?.restAdjustmentSeconds ?? 0))
    }

    /// Makes the running rest longer or shorter. Taking away more than is
    /// left ends it, as if the clock had run out.
    public func adjustRest(by seconds: Int) {
        now = clock.now()
        guard phase == .rest else { return }
        let change = max(seconds, -restSecondsRemaining)
        mutateState { $0.restAdjustmentSeconds = ($0.restAdjustmentSeconds ?? 0) + change }
        tick()
    }

    public var restSecondsRemaining: Int {
        guard phase == .rest, let startedAt = state?.groupStartedAt else { return 0 }
        let elapsed = max(0, Int(now.timeIntervalSince(startedAt)))
        return max(0, restTotalSeconds - elapsed)
    }

    public var restProgress: Double {
        guard restTotalSeconds > 0 else { return 1 }
        return 1 - Double(restSecondsRemaining) / Double(restTotalSeconds)
    }

    private func tickRest(item: PlannedItem) {
        let remaining = restSecondsRemaining
        if remaining > 0, remaining <= 3 {
            announcer.speak("\(remaining)")
        }
        if remaining <= 0 {
            advance()
        }
    }

    // MARK: - Tempo glue

    private func tickTempo(item: PlannedItem, guidanceOnly: Bool = false) {
        guard var current = state, var entry = current.entries[item.id],
              var tempo = entry.tempo, tempo.mode == .running,
              let exercise = exercise(for: item) else { return }
        normalizeTempoState(&tempo, for: exercise)
        let observedAt = clock.now()
        guard let lastAdvancedAt = tempo.lastAdvancedAt else {
            tempo.lastAdvancedAt = observedAt
            entry.tempo = tempo
            current[entry: item.id] = entry
            state = current
            persistActiveState()
            return
        }

        let interval = observedAt.timeIntervalSince(lastAdvancedAt)
        guard interval >= 0 else {
            // A manual clock correction or system-time adjustment must
            // never manufacture progress. Re-anchor at the new present.
            tempo.lastAdvancedAt = observedAt
            entry.tempo = tempo
            current[entry: item.id] = entry
            state = current
            persistActiveState()
            return
        }

        let elapsedWholeSeconds = Int(interval)
        guard elapsedWholeSeconds > 0 else {
            // `normalizeTempoState` may have repaired a legacy snapshot
            // even though no new wall-clock second is due yet.
            entry.tempo = tempo
            current[entry: item.id] = entry
            state = current
            persistActiveState()
            return
        }

        // Consume every elapsed wall-clock second so phase/pass state is
        // correct even after iOS delays execution. Only effects from the
        // latest consumed second remain relevant: replaying every missed
        // spoken cue on foregrounding would produce a burst of stale
        // instructions.
        var effects: [TempoEffect] = []
        for second in 1...elapsedWholeSeconds {
            guard tempo.mode == .running else { break }
            effects = TempoRunner.tick(&tempo, exercise: exercise)
            tempo.lastAdvancedAt = lastAdvancedAt.addingTimeInterval(TimeInterval(second))
        }
        if tempo.mode != .running {
            tempo.lastAdvancedAt = nil
        }
        if guidanceOnly {
            effects = effects.filter { $0 != .completed }
        }
        entry.tempo = tempo
        current[entry: item.id] = entry
        state = current
        handle(effects: effects, item: item, exercise: exercise)
        persistActiveState()
    }

    func handle(effects: [TempoEffect], item: PlannedItem, exercise: Exercise) {
        for effect in effects {
            switch effect {
            case .announce(let text, let short, let budget):
                // Tempo's final count-in is carried by the sample-aligned
                // click timeline. TTS startup latency is inherently variable,
                // so speaking the same 3-2-1 would create a second, drifting
                // clock. Phase labels and "Done" remain spoken guidance.
                if Int(text) != nil, tempoAudioSchedule != nil { continue }
                if let short, let budget {
                    announcer.speak(text, orShorter: short, budgetSeconds: budget)
                } else {
                    announcer.speak(text)
                }
            case .announceAndAwait(let text):
                spokenTask?.cancel()
                spokenTask = Task { @MainActor [weak self] in
                    guard let self else { return }
                    await self.announcer.speakAndWait(text)
                    if Task.isCancelled { return }
                    guard var current = self.state, var entry = current.entries[item.id],
                          var tempo = entry.tempo else { return }
                    self.normalizeTempoState(&tempo, for: exercise)
                    let next = TempoRunner.spokenFinished(&tempo, exercise: exercise)
                    tempo.lastAdvancedAt = tempo.mode == .running ? self.clock.now() : nil
                    entry.tempo = tempo
                    current[entry: item.id] = entry
                    self.state = current
                    self.handle(effects: next, item: item, exercise: exercise)
                    self.persistActiveState()
                }
            case .sideSwitch(let side):
                announcer.speak("Switch to \(side) side")
                onWatchHapticCue?(.sideSwitch)
            case .completed:
                // A drill with a result to type (a load, or a measurement
                // taken this session) stays put: the screen opens the entry
                // sheet and confirming it there logs and advances. Anything
                // else keeps its hands-free auto-advance.
                if !needsResultEntry(item, exercise: exercise) {
                    scheduleCompletionGrace(for: item)
                }
            }
        }
        persistActiveState()
    }

    /// Whether finishing this drill leaves something only the athlete can
    /// supply: the load used, or a measurement taken in this session.
    func needsResultEntry(_ item: PlannedItem, exercise: Exercise) -> Bool {
        if exercise.tracksWeight { return true }
        guard let plan = state?.plan else { return false }
        return exercise.measurement?.isTaken(in: plan) == true
    }

    /// The current drill, once its timer has finished and it is waiting
    /// for its result. The session screen opens the entry sheet for it.
    public var itemAwaitingResultID: String? {
        guard let item = currentItem, item.prescription == .tempo,
              state?.entries[item.id]?.tempo?.mode == .complete,
              let exercise = exercise(for: item),
              needsResultEntry(item, exercise: exercise) else { return nil }
        return item.id
    }

    /// The "Done" announcement gets a beat before the rail moves on.
    private func scheduleCompletionGrace(for item: PlannedItem) {
        graceTask?.cancel()
        graceTask = Task { @MainActor [weak self] in
            guard let self else { return }
            try? await self.clock.sleep(seconds: 1.2)
            if Task.isCancelled { return }
            self.completeTempoItem(item)
        }
    }

    /// Persists the current tempo item's outcome and advances — the same
    /// path a natural completion takes; a manual ✓ calls it directly
    /// (full credit for a never-started exercise).
    public func completeTempoItem(_ item: PlannedItem) {
        graceTask?.cancel()
        guard persistTempo(item: item, fullCreditIfIdle: true) else { return }
        registerSetCompletion()
        advance()
    }

    /// Whether the athlete actually worked a tempo item that has no row
    /// yet: its timer ran (so held time exists) or a pass finished. A drill
    /// that never started has nothing to write.
    func hasTempoProgress(_ item: PlannedItem) -> Bool {
        guard item.role == .work || item.role == .restStretch,
              let tempo = state?.entries[item.id]?.tempo, tempo.mode != .idle else { return false }
        return TempoRunner.completedPasses(tempo) > 0 || tempo.heldSeconds > 0
    }

    @discardableResult
    func persistTempo(item: PlannedItem, fullCreditIfIdle: Bool, at date: Date? = nil) -> Bool {
        guard var current = state, let exercise = exercise(for: item) else { return true }
        var entry = current[entry: item.id]
        guard let tempo = entry.tempo else { return true }
        if !fullCreditIfIdle, tempo.mode == .idle { return true }
        let completed = TempoRunner.completedPasses(tempo)
        guard completed > 0 || tempo.heldSeconds > 0 else {
            entry.status = .confirmed
            current[entry: item.id] = entry
            state = current
            return true
        }

        let ok = activeSession.map { session in
            recorder.persistTempoItem(
                item: item,
                exercise: exercise,
                entry: entry,
                completedPasses: completed,
                totalPasses: tempo.totalPasses,
                recordedDurations: tempo.recordedDurations,
                measuredTempo: tempo.mode == .idle ? nil : tempo,
                storageRound: StorageRounds.storageRound(forPlanRound: item.round),
                roundStartedAt: current.groupStartedAt ?? clock.now(),
                session: session,
                at: date
            )
        } ?? true
        guard ok else { return false }
        publishLiveWin(for: [item])
        entry.status = .confirmed
        current[entry: item.id] = entry
        state = current
        return true
    }

    // MARK: - Active-state persistence

    func persistActiveState() {
        guard let state, !isFinalized, activeSession?.isComplete != true else { return }
        var stored = state
        stored.savedAt = clock.now()
        SessionStateStore.save(stored)
        announcer.updateTempoAudio(tempoAudioSchedule)
        onSessionStateChanged?()
    }

    /// Nudge `@Observable` to republish when something the rows derive
    /// from changed outside `state` itself — e.g. a finished row's
    /// persisted `LoggedSet` was edited in place.
    public func republish() {
        history.invalidate()
        mutateState { _ in }
    }

    /// Mutate state through one funnel so every change persists.
    public func mutateState(_ mutate: (inout SessionState) -> Void) {
        guard var current = state else { return }
        drainHeartRateSamples(into: &current)
        mutate(&current)
        state = current
        persistActiveState()
    }
}
