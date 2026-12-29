import SwiftUI
import WatchKit
import HealthKit
import WorkoutFlow

/// The watchOS half of the zero-touch auto-launch handoff.
/// `HKHealthStore.startWatchApp(with:)`, called from the phone
/// when any workout starts, asks watchOS to launch
/// (or wake) our app and deliver the workout configuration through this
/// delegate — the same mechanism `WKExtensionDelegate` used pre-watchOS 9,
/// now expressed as `WKApplicationDelegate` via `@WKApplicationDelegateAdaptor`.
/// `handle(_:)` is the only path allowed to start a Watch workout. The Watch
/// UI intentionally has no standalone Start action; the iPhone owns workout
/// creation and keeps the Watch alive with a companion heartbeat.
final class WatchAppDelegate: NSObject, WKApplicationDelegate {
    func handle(_ workoutConfiguration: HKWorkoutConfiguration) {
        Task { @MainActor in
            let activity: HeartRateActivity
            switch workoutConfiguration.activityType {
            case .traditionalStrengthTraining:
                activity = .strengthTraining
            case .flexibility:
                activity = .flexibility
            case .cycling:
                activity = .cycling
            case .running:
                activity = .running
            case .stairClimbing:
                activity = .stairClimbing
            default:
                activity = .other
            }
            HeartRateBroadcastViewModel.shared.startFromPhone(activity: activity)
        }
    }
}

/// The watch broadcasts heart rate and displays the phone's current sets
/// (a read-only `WatchSessionCard`) — no session state of its own, no
/// SwiftData, no exercise catalog, nothing to restore across launches. `HeartRateBroadcastView` is the whole app.
@main
struct WorkoutWatchApp: App {
    @WKApplicationDelegateAdaptor(WatchAppDelegate.self) private var appDelegate

    #if DEBUG
    init() {
        if ProcessInfo.processInfo.environment["WATCH_CAPTURE"] != nil {
            HeartRateBroadcastViewModel.shared.showExample()
        }
    }
    #endif

    var body: some Scene {
        WindowGroup {
            HeartRateBroadcastView()
        }
    }
}
