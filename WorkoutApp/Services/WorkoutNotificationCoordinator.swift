import Foundation
@preconcurrency import UserNotifications
import WorkoutCore

/// System-owned fallback for a running rest/timed deadline. The in-app audio
/// remains richer; this alert is what survives suspension, route loss, or an
/// app termination after the deadline was scheduled.
@MainActor
final class WorkoutNotificationCoordinator: NSObject, UNUserNotificationCenterDelegate {
    static let shared = WorkoutNotificationCoordinator()

    private nonisolated static let requestID = "active-workout-countdown"
    /// Calls to the notification service wait for its reply, which can take
    /// tens of seconds the first time, so they run off the main thread. The
    /// queue is serial, so a cancel and a later schedule keep their order.
    private nonisolated static let requests = DispatchQueue(label: "workout.notification-requests", qos: .userInitiated)
    private var generation = UUID()
    private var scheduledDeadline: Date?

    private var schedulingTask: Task<Void, Never>?

    private override init() {
        super.init()
        UNUserNotificationCenter.current().delegate = self
    }

    /// Called at workout start, before the first deadline. Permission is no
    /// longer requested in the middle of a countdown where the athlete may
    /// miss the very alert they're deciding whether to allow.
    func prepareForWorkoutAlerts() {
        Task {
            let center = UNUserNotificationCenter.current()
            let settings = await center.notificationSettings()
            guard settings.authorizationStatus == .notDetermined else { return }
            _ = try? await center.requestAuthorization(options: [.alert, .sound])
        }
    }

    func sync(snapshot: SessionLiveActivitySnapshot?) {
        guard let snapshot,
              let deadline = snapshot.countdownEndsAt,
              deadline.timeIntervalSinceNow > 0 else {
            cancel()
            return
        }
        guard scheduledDeadline != deadline else { return }

        scheduledDeadline = deadline
        let currentGeneration = UUID()
        generation = currentGeneration
        let content = UNMutableNotificationContent()
        switch snapshot.kind {
        case .rest:
            content.title = "Rest complete"
            content.body = snapshot.nextStationName.map { "Next: \($0)" } ?? "Ready for the next exercise."
        case .timed:
            content.title = "Timed exercise complete"
            content.body = snapshot.title
        case .tempo, .working:
            cancel()
            return
        }
        content.sound = .default
        content.interruptionLevel = .timeSensitive

        schedulingTask?.cancel()
        schedulingTask = Task { @MainActor in
            let center = UNUserNotificationCenter.current()
            let settings = await center.notificationSettings()
            guard settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional,
                  generation == currentGeneration,
                  !Task.isCancelled else { return }
            let delay = deadline.timeIntervalSinceNow
            guard delay > 0 else { return }
            let trigger = UNTimeIntervalNotificationTrigger(timeInterval: max(1, delay), repeats: false)
            let request = UNNotificationRequest(
                identifier: Self.requestID,
                content: content,
                trigger: trigger
            )
            // Adding under the same identifier replaces the pending alert.
            Self.requests.async {
                UNUserNotificationCenter.current().add(request)
            }
        }
    }

    func cancel() {
        scheduledDeadline = nil
        generation = UUID()
        schedulingTask?.cancel()
        schedulingTask = nil
        Self.requests.async {
            UNUserNotificationCenter.current().removePendingNotificationRequests(
                withIdentifiers: [Self.requestID]
            )
        }
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .sound]
    }
}
