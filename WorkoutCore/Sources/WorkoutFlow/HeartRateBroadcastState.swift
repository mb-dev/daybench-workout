import Foundation

/// Lifecycle for the watch's one HR broadcast, shared by the low-level
/// `HeartRateSession` (the `HKWorkoutSession` wrapper, watchOS-only) and
/// `HeartRateBroadcastViewModel` (the watch app's screen state). Plain
/// Swift, no HealthKit — this is what makes the start/stop idempotency
/// rules unit-testable from `swift test` on macOS, without a watchOS test
/// target: the watch has exactly two verbs, "start broadcasting" and
/// "stop broadcasting", and both must be safe to call from any state,
/// any number of times, from either the phone's auto-launch hint or the
/// watch's own button.
public enum HeartRateBroadcastState: Equatable, Sendable {
    case idle
    case preparing
    case broadcasting
    case pausedWaitingForPhone
    case failed(String)

    /// A phone auto-launch (`WatchAppDelegate.handle(_:)`) routes through this
    /// guard. It must be true from `.idle`/`.failed` and false while a Watch
    /// session is opening, running, paused, or closing so duplicate launch
    /// hints cannot stack `HKWorkoutSession` instances.
    public var canStart: Bool {
        switch self {
        case .idle, .failed: true
        case .preparing, .broadcasting, .pausedWaitingForPhone: false
        }
    }

    /// Ending the broadcast — from the watch's own Stop button or a
    /// `.stopBroadcast` message relayed from the phone — must be a silent
    /// no-op when there is nothing running: the watch never surfaces "the
    /// workout session is no longer there" as a user-facing condition,
    /// because it has no concept of the phone's session to begin with.
    /// True only while there is an actual `HKWorkoutSession` to tear
    /// down.
    public var canStop: Bool {
        switch self {
        case .preparing, .broadcasting, .pausedWaitingForPhone: true
        case .idle, .failed: false
        }
    }
}
