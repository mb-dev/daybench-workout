import Foundation

/// Where one planned item stands.
public enum EntryStatus: String, Codable, Sendable {
    case pending
    /// Logged — a real outcome exists.
    case confirmed
    /// Deliberately not done — visible as skipped everywhere skip renders.
    case skipped
    /// An optional occurrence declined — neutral, never a skip.
    case passed
}

/// One planned item's live/logged values — everything the athlete can
/// enter for it, plus its status and (for tempo items) the runner state.
public struct EntryState: Codable, Sendable, Equatable {
    /// Load field values keyed by field ID, in the field's own unit
    /// (`SessionState.loadUnit` for a field that names none).
    public var loads: [String: Double] = [:]
    public var effort: Double = 0
    /// A per-side stopwatch hold's two runs, left first. `effort` becomes
    /// the shorter of the two once both are in: the weaker side is the one
    /// the progression waits for.
    public var leftEffort: Double?
    public var rightEffort: Double?
    /// A rest-pause event's first mini-set — the load-progression gate.
    public var firstSetEffort: Double?
    /// Stable ID of an ordered technique/leverage progression option.
    public var progressionOptionID: String?
    public var note: String = ""
    public var measurementText: String = ""
    public var leftMeasurementText: String = ""
    public var rightMeasurementText: String = ""
    public var status: EntryStatus = .pending
    public var tempo: TempoState?

    public init() {}
}

/// A fixed-duration exercise's run position — anchors, not stored
/// countdowns, so a relaunch mid-ride counts wall time the app was
/// closed as performed time.
public struct TimedRunState: Codable, Sendable, Equatable {
    public enum Mode: String, Codable, Sendable {
        case idle, running, paused
    }

    public var mode: Mode = .idle
    /// Seconds actually served before the current running stretch began.
    public var elapsedBeforePause: Int = 0
    /// The real clock moment the current running stretch began; `nil`
    /// when idle or paused.
    public var runStartedAt: Date?

    public init() {}

    public func servedSeconds(now: Date) -> Int {
        var served = elapsedBeforePause
        if mode == .running, let runStartedAt {
            // Match rest, tempo, and WidgetKit timer boundaries: a displayed
            // second is consumed only after the whole second elapsed.
            served += max(0, Int(now.timeIntervalSince(runStartedAt)))
        }
        return served
    }
}

/// Equipment metric actuals, carried across timed exercises within a
/// session.
public struct TimedExerciseActuals: Codable, Sendable, Equatable {
    public var resistance: Int
    public var cadence: Int
    public var wattage: Int

    public init(resistance: Int = 30, cadence: Int = 80, wattage: Int = 100) {
        self.resistance = resistance
        self.cadence = cadence
        self.wattage = wattage
    }

    public func value(for metric: ExerciseMetric) -> Int {
        switch metric {
        case .resistance: resistance
        case .cadence: cadence
        case .wattage: wattage
        }
    }

    public mutating func setValue(_ value: Int, for metric: ExerciseMetric) {
        switch metric {
        case .resistance: resistance = value
        case .cadence: cadence = value
        case .wattage: wattage = value
        }
    }
}

/// The whole session's cardio ledger — every timed exercise's served time
/// and samples, accumulated as the session is walked and persisted once
/// at session end.
public struct CardioLedger: Codable, Sendable, Equatable {
    public var pendingSamples: [HeartRateSample] = []
    public var pendingReadings: [CardioMetricReading] = []
    public var pendingDurationSeconds: Int = 0
    public var elapsedBase: Int = 0
    /// The exercise currently in progress — folded into the pendings
    /// when it finishes.
    public var blockSamples: [HeartRateSample] = []
    public var blockReadings: [CardioMetricReading] = []

    public init() {}

    /// Rolls the just-finished block's served duration and captured
    /// samples into the session ledger.
    public mutating func finalizeBlock(servedSeconds: Int) {
        pendingSamples.append(contentsOf: blockSamples.map {
            HeartRateSample(elapsedSeconds: elapsedBase + $0.elapsedSeconds, bpm: $0.bpm)
        })
        pendingReadings.append(contentsOf: blockReadings.map {
            var reading = $0
            reading.elapsedSeconds = elapsedBase + $0.elapsedSeconds
            return reading
        })
        pendingDurationSeconds += servedSeconds
        elapsedBase += servedSeconds
        blockSamples = []
        blockReadings = []
    }
}

/// THE session's whole live state — one Codable value. Crash persistence
/// encodes this; restore decodes it and continues. Replaces the
/// hand-mirrored `ActiveSessionState` family.
public struct SessionState: Codable, Sendable, Equatable {
    public var plan: SessionPlan
    /// The persisted `WorkoutSession` row this session writes into.
    public var sessionRowID: String
    public var startedAt: Date
    /// Index into `StepGroups.groups(for: plan)` — the current step.
    public var groupIndex: Int = 0
    /// The clock moment the current group was entered.
    public var groupStartedAt: Date?
    public var entries: [String: EntryState] = [:]
    public var timed: TimedRunState = TimedRunState()
    public var timedActuals: TimedExerciseActuals = TimedExerciseActuals()
    /// Optional backing keeps v4 crash-resume snapshots decodable when
    /// they predate whole-session telemetry.
    private var heartRateSamplesStorage: [HeartRateSample]? = nil
    /// Samples spanning the entire workout. CardioLedger remains the
    /// narrower timed-exercise ledger used for conditioning metrics.
    public var heartRateSamples: [HeartRateSample] {
        get { heartRateSamplesStorage ?? [] }
        set { heartRateSamplesStorage = newValue }
    }
    public var cardio: CardioLedger = CardioLedger()
    /// Seconds the athlete added to (or took from) the running rest. Not in
    /// states saved by older builds.
    public var restAdjustmentSeconds: Int?
    /// The unit of the entries' loads, for every field that names none. Not
    /// in states saved by older builds.
    public var loadUnit: WeightUnit?
    /// When this copy was written; set on stored copies only. Dates work a
    /// killed app left unfinished.
    public var savedAt: Date?
    /// The item whose duration-effort stopwatch is running, if any.
    public var stopwatchItemID: String?
    public var stopwatchStartedAt: Date?

    public init(plan: SessionPlan, sessionRowID: String, startedAt: Date) {
        self.plan = plan
        self.sessionRowID = sessionRowID
        self.startedAt = startedAt
    }

    public subscript(entry itemID: String) -> EntryState {
        get { entries[itemID] ?? EntryState() }
        set { entries[itemID] = newValue }
    }
}

/// How a plan's items group into steps the engine walks: a stations
/// round is one step (every station live); everything else is its own
/// step.
public enum StepGroups {
    public enum Group: Equatable, Sendable {
        /// One stations round's item indices.
        case stations(round: Int, items: [Int])
        /// A single walked item (circuit exercise, rest, stretch, timed exercise).
        case single(Int)

        public var itemIndices: [Int] {
            switch self {
            case .stations(_, let indices): indices
            case .single(let index): [index]
            }
        }
    }

    public static func groups(for plan: SessionPlan) -> [Group] {
        var groups: [Group] = []
        var index = 0
        let items = plan.items
        while index < items.count {
            let item = items[index]
            switch item.role {
            case .work where plan.roundStyle == .stations && plan.ordering == .roundMajor && item.prescription.isLoggedEffortShaped:
                let round = item.round
                var indices: [Int] = []
                while index < items.count,
                      items[index].role == .work,
                      items[index].round == round,
                      items[index].prescription.isLoggedEffortShaped {
                    indices.append(index)
                    index += 1
                }
                groups.append(.stations(round: round, items: indices))
            case .work, .restStretch, .rest:
                groups.append(.single(index))
                index += 1
            }
        }
        return groups
    }
}
