import Foundation
import Observation
@preconcurrency import UserNotifications
import WorkoutCore

/// System-owned fallback for a running rest/timed deadline. The in-app audio
/// remains richer; this alert is what survives suspension, route loss, or an
/// app termination after the deadline was scheduled.
@MainActor
@Observable
final class WorkoutNotificationCoordinator: NSObject, UNUserNotificationCenterDelegate {
    static let shared = WorkoutNotificationCoordinator()

    /// One identifier per deadline: a new countdown must not replace the
    /// alert that is being delivered for the one before it.
    private nonisolated static func requestID(for deadline: Date) -> String {
        "active-workout-countdown-\(Int(deadline.timeIntervalSince1970))"
    }
    /// Calls to the notification service wait for its reply, which can take
    /// tens of seconds the first time, so they run off the main thread. The
    /// queue is serial, so a cancel and a later schedule keep their order.
    private nonisolated static let requests = DispatchQueue(label: "workout.notification-requests", qos: .userInitiated)
    @ObservationIgnored private var generation = UUID()
    @ObservationIgnored private var scheduledDeadline: Date?

    @ObservationIgnored private var schedulingTask: Task<Void, Never>?
    @ObservationIgnored private var latestSnapshot: SessionLiveActivitySnapshot?

    /// Whether the first rest still has to ask about alerts.
    private(set) var asksAboutRestAlerts = false
    private static let declinedKey = "restAlerts.declined"
    /// Said no in the app; iOS was never asked, so its Settings can't help.
    private(set) var isDeclined = UserDefaults.standard.bool(forKey: declinedKey)

    private override init() {
        super.init()
        UNUserNotificationCenter.current().delegate = self
    }

    /// Called at workout start. iOS's question comes from the first rest,
    /// where a person can tell what the alert is for.
    func prepareForWorkoutAlerts() {
        guard !isDeclined else { return }
        Task {
            let settings = await UNUserNotificationCenter.current().notificationSettings()
            asksAboutRestAlerts = settings.authorizationStatus == .notDetermined
        }
    }

    func answerRestAlerts(_ wanted: Bool) {
        asksAboutRestAlerts = false
        isDeclined = !wanted
        UserDefaults.standard.set(!wanted, forKey: Self.declinedKey)
        guard wanted else { return }
        Task {
            _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
            // The rest that asked gets its alert too.
            scheduledDeadline = nil
            sync(snapshot: latestSnapshot)
        }
    }

    func sync(snapshot: SessionLiveActivitySnapshot?) {
        latestSnapshot = snapshot
        guard let snapshot,
              let deadline = snapshot.countdownEndsAt,
              deadline.timeIntervalSinceNow > 0 else {
            // The countdown ran out rather than being skipped: iOS is
            // delivering this alert right now. Taking the request back here
            // is what used to swallow it whenever the app kept running
            // behind another one.
            if let scheduledDeadline, scheduledDeadline.timeIntervalSinceNow <= Self.dueMargin {
                letDueAlertThrough()
            } else {
                cancel()
            }
            return
        }
        guard scheduledDeadline != deadline else { return }
        if let scheduledDeadline, scheduledDeadline.timeIntervalSinceNow > Self.dueMargin { cancel() }

        scheduledDeadline = deadline
        let currentGeneration = UUID()
        generation = currentGeneration
        let content = UNMutableNotificationContent()
        switch snapshot.kind {
        case .rest:
            content.title = "Rest is over"
            content.body = snapshot.nextStationName.map { "Next: \($0)" } ?? "Ready for the next exercise."
        case .timed:
            content.title = "Time is up"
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
                identifier: Self.requestID(for: deadline),
                content: content,
                trigger: trigger
            )
            Self.requests.async {
                UNUserNotificationCenter.current().add(request)
            }
        }
    }

    /// The engine may move on a moment before the alert's own second.
    private nonisolated static let dueMargin: TimeInterval = 0.5

    private func letDueAlertThrough() {
        scheduledDeadline = nil
        schedulingTask = nil
    }

    func cancel() {
        let deadline = scheduledDeadline
        scheduledDeadline = nil
        generation = UUID()
        schedulingTask?.cancel()
        schedulingTask = nil
        Self.requests.async {
            let center = UNUserNotificationCenter.current()
            if let deadline {
                center.removePendingNotificationRequests(withIdentifiers: [Self.requestID(for: deadline)])
            }
        }
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        // The workout on screen has counted down and moved on already.
        []
    }
}
