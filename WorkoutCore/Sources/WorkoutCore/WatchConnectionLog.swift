import Foundation

/// What happened to the Watch heart-rate link during one workout: how many
/// times the launch had to be repeated and by whom, how long the first
/// reading took, and how the readout's seconds split between fresh,
/// delayed and missing. Counted on the iPhone, saved per session and
/// published with it, so the link's reliability can be measured rather
/// than recalled.
public struct WatchConnectionLog: Codable, Equatable, Sendable {
    public var startedAt: Date
    /// Every Watch launch handshake, the first one included.
    public var launchAttempts = 0
    /// Launches the app repeated by itself after a failure, timeout or drop.
    public var automaticRetries = 0
    /// Reconnect taps on the iPhone.
    public var manualReconnects = 0
    /// Reconnect requests that came from the Watch.
    public var watchReconnectRequests = 0
    /// The iPhone could not launch the Watch app at all.
    public var launchFailures = 0
    /// The Watch app launched but never connected within the timeout.
    public var launchTimeouts = 0
    /// The Watch reported that its workout could not start.
    public var watchFailures = 0
    /// An established link dropped.
    public var disconnects = 0
    /// Seconds from the first launch to the first heart-rate reading;
    /// `nil` when none ever arrived.
    public var secondsToFirstReading: Int?
    public var secondsRecent = 0
    public var secondsDelayed = 0
    /// Seconds with nothing to show: still acquiring, or gone.
    public var secondsWithoutReading = 0
    public var lastFailure: String?

    public init(startedAt: Date) {
        self.startedAt = startedAt
    }

    /// One second of the workout, with the readout in `freshness`.
    public mutating func observeSecond(freshness: HeartRateFreshness) {
        switch freshness {
        case .recent: secondsRecent += 1
        case .delayed: secondsDelayed += 1
        case .acquiring, .unavailable: secondsWithoutReading += 1
        }
    }

    public mutating func observeReading(at date: Date) {
        guard secondsToFirstReading == nil else { return }
        secondsToFirstReading = max(0, Int(date.timeIntervalSince(startedAt).rounded()))
    }
}
