import Foundation

/// The ONE data shape describing "what's
/// happening in the session right now," read by `SessionViewModel` (the
/// exact same properties the in-app rail rows read — `restSecondsRemaining`,
/// `timedSecondsRemaining`, `currentTimedHeartRate`, ...) and consumed by
/// the app's `LiveActivityCoordinator` and the `WorkoutWidgets` extension.
///
/// Deliberately plain `Codable`/`Hashable`, no `ActivityKit` import: this
/// type lives in `WorkoutCore`, which also ships to watchOS and (via
/// `swift test`) macOS, neither of which has `ActivityKit`. The app
/// target's `SessionLiveActivityAttributes` (a tiny `ActivityAttributes`
/// conformance, shared verbatim between the app and the widget extension)
/// uses this struct directly as its `ContentState` — one shape, never two
/// copies to keep in sync.
public struct SessionLiveActivitySnapshot: Codable, Hashable, Sendable {
    public enum Kind: String, Codable, Sendable {
        /// A genuine `.rest` step (a mobility circuit's between-round
        /// gap) — countdown + what's coming up next.
        case rest
        /// A timed exercise — countdown, live HR, and zone state when
        /// a heart-rate sample exists.
        case timed
        /// A phone-guided tempo phase. Its deadline uses the same absolute
        /// anchor as audible beats and Watch haptics.
        case tempo
        /// Any other step (`.exercise`/`.superset`) — just what's currently
        /// being worked, so the
        /// activity stays live and correct across the whole session
        /// rather than only existing for rest/timed stretches.
        case working
    }

    /// The zone judgment lives in `HeartRateZone` (one implementation);
    /// this alias keeps the Live Activity contract's spelling.
    public typealias ZoneState = HeartRateZoneState

    public var workoutName: String
    public var kind: Kind
    public var title: String
    public var subtitle: String?
    /// `.rest` only — the station coming up right after this rest ends;
    /// `nil` for the last rest before session end.
    public var nextStationName: String?
    /// `.rest`/timed exercise only. `countdownEndsAt` is the authoritative
    /// value while a countdown is running: WidgetKit can render it without
    /// waking the host app. `secondsRemaining` is retained for paused states
    /// and non-widget consumers.
    public var secondsRemaining: Int?
    public var totalSeconds: Int?
    public var countdownStartedAt: Date?
    public var countdownEndsAt: Date?
    /// Timed exercise only, and only once a live sample exists.
    public var liveHeartRate: Int?
    public var zoneState: ZoneState?
    public var stepNumber: Int
    public var totalSteps: Int
    /// "Set 3 of 16"; `nil` when there is only one thing to do.
    public var positionText: String?

    public init(
        workoutName: String,
        kind: Kind,
        title: String,
        subtitle: String? = nil,
        nextStationName: String? = nil,
        secondsRemaining: Int? = nil,
        totalSeconds: Int? = nil,
        countdownStartedAt: Date? = nil,
        countdownEndsAt: Date? = nil,
        liveHeartRate: Int? = nil,
        zoneState: ZoneState? = nil,
        stepNumber: Int,
        totalSteps: Int,
        positionText: String? = nil
    ) {
        self.workoutName = workoutName
        self.kind = kind
        self.title = title
        self.subtitle = subtitle
        self.nextStationName = nextStationName
        self.secondsRemaining = secondsRemaining
        self.totalSeconds = totalSeconds
        self.countdownStartedAt = countdownStartedAt
        self.countdownEndsAt = countdownEndsAt
        self.liveHeartRate = liveHeartRate
        self.zoneState = zoneState
        self.stepNumber = stepNumber
        self.totalSteps = totalSteps
        self.positionText = positionText
    }

    public var countdownRange: ClosedRange<Date>? {
        guard let countdownStartedAt, let countdownEndsAt,
              countdownEndsAt >= countdownStartedAt else { return nil }
        return countdownStartedAt...countdownEndsAt
    }
}
