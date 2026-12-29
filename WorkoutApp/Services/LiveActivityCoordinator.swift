import Foundation
// ActivityKit doesn't exist on Mac Catalyst. Nothing that could run under
// Catalyst starts a real session/Live Activity, so this whole coordinator
// compiles out there rather than needing a parallel stub.
#if !targetEnvironment(macCatalyst)
// `@preconcurrency`: `Activity<Attributes>`'s `update`/`end` are
// `nonisolated async` without the framework itself declaring `Activity`
// `Sendable` in a way Swift 6's strict checking is satisfied by (as of
// this SDK) — every real call site here already hands off a freshly
// snapshotted local rather than a live `self`-rooted property access, so
// this suppresses a framework-side gap rather than papering over an
// actual data race in this file.
@preconcurrency import ActivityKit
import WorkoutCore
import WorkoutFlow

/// Starts, polls, and ends the one
/// `Activity<SessionLiveActivityAttributes>` for the current session.
/// Reads `SessionEngine.liveActivitySnapshot` on the same 1-second
/// cadence the in-app rail rows already redraw on — no parallel state,
/// no separate closures threaded through every rest/timed tick; this
/// just polls the same seam and only calls `Activity.update` when the
/// snapshot actually changed (`SessionLiveActivitySnapshot` is
/// `Hashable`/`Equatable`, so the comparison is trivial).
@MainActor
final class LiveActivityCoordinator {
    static let shared = LiveActivityCoordinator()

    private var activity: Activity<SessionLiveActivityAttributes>?
    private var pollTask: Task<Void, Never>?
    private var lastSnapshot: SessionLiveActivitySnapshot?

    private init() {}

    /// Called from `SessionEngine.onSessionStarted` (every session,
    /// not just timed-cardio days — unlike the watch launch hook, the
    /// Live Activity is useful for a strength/mobility-only day too:
    /// rest countdown + next station). Best-effort: if the user has
    /// disabled Live Activities system-wide, this just no-ops and the
    /// in-app UI is unaffected either way.
    func sessionStarted(viewModel: SessionEngine) {
        attachOrStart(viewModel: viewModel)
    }

    /// Called from `RootView`'s relaunch path (`restoreActiveSessionIfNeeded()`
    /// succeeding) — ActivityKit keeps a Live Activity alive across app
    /// termination, so a mid-session relaunch must find and resume
    /// updating the SAME activity rather than requesting a duplicate.
    func sessionResumed(viewModel: SessionEngine) {
        attachOrStart(viewModel: viewModel)
    }

    private func attachOrStart(viewModel: SessionEngine) {
        guard let snapshot = viewModel.liveActivitySnapshot else { return }

        if let existing = Activity<SessionLiveActivityAttributes>.activities.first {
            activity = existing
        } else if ActivityAuthorizationInfo().areActivitiesEnabled {
            activity = try? Activity.request(
                attributes: SessionLiveActivityAttributes(workoutName: viewModel.workoutName),
                content: .init(state: snapshot, staleDate: snapshot.countdownEndsAt)
            )
        }
        // Force the first poll tick to push an update even if the
        // snapshot is unchanged from some stale prior run.
        lastSnapshot = nil
        startPolling(viewModel: viewModel)
    }

    /// Called from `SessionEngine.onSessionEnded` — auto-complete,
    /// early save-and-finish, and discard all count as "the session is
    /// over," so the activity ends immediately rather than lingering
    /// until its (unset) stale date.
    func sessionEnded() {
        pollTask?.cancel()
        pollTask = nil
        let endingActivity = activity
        activity = nil
        lastSnapshot = nil
        Task {
            await endingActivity?.end(nil, dismissalPolicy: .immediate)
        }
    }

    private func startPolling(viewModel: SessionEngine) {
        pollTask?.cancel()
        pollTask = Task { [weak self, weak viewModel] in
            while !Task.isCancelled {
                guard let self, let viewModel else { return }
                guard let snapshot = viewModel.liveActivitySnapshot else { return }
                if snapshot != self.lastSnapshot {
                    self.lastSnapshot = snapshot
                    // Swift 6 strict concurrency: `Activity.update` isn't
                    // actor-isolated, so a live `self.activity` property
                    // access chained straight into the `await` reads as
                    // "sending" a MainActor-isolated value across —
                    // snapshotting to a local first hands off a plain
                    // value instead.
                    if let currentActivity = self.activity {
                        await currentActivity.update(.init(state: snapshot, staleDate: snapshot.countdownEndsAt))
                    }
                }
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }
}
#endif
