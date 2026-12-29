import Foundation

/// Lifecycle of the watch's own `HKWorkoutSession` wrapper
/// (`HeartRateSession`, watchOS-only). Kept in its own HealthKit-free
/// file — unlike `HeartRateSession` itself — so `swift test` on macOS can
/// exercise the start/end idempotency rules directly without a watchOS
/// test target.
public enum HeartRateSessionLifecycleState: Equatable, Sendable {
    case idle
    case preparing
    case running
    case stopping
    case ended
    case failed(String)

    /// `start()` is called by `WatchAppDelegate.handle(_:)` on an iPhone
    /// auto-launch. A session already opening/open/closing must not open a
    /// second `HKWorkoutSession` underneath it.
    public var canStart: Bool {
        switch self {
        case .idle, .ended, .failed: true
        case .preparing, .running, .stopping: false
        }
    }

    /// `end()` is called both by the manual Stop button and by the
    /// phone's relayed `.stopBroadcast` message. Tearing down a session
    /// that was never opened, or is already torn down, must be a silent
    /// no-op — never a user-facing error — because the watch's own
    /// `HKWorkoutSession` state is the only thing it knows about; it has
    /// no notion of "the phone's session went away" to react to.
    public var needsTeardown: Bool {
        switch self {
        case .preparing, .running, .stopping: true
        case .idle, .ended, .failed: false
        }
    }
}
