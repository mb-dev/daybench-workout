import Foundation
import Observation
import WorkoutCore
import WorkoutFlow

/// Drives the watch's one screen: heart rate, elapsed time, and a display-only
/// card of the sets the phone says are current (`sessionCard`, derived and sent
/// by the phone; the Watch never logs or confirms anything). Starting opens an
/// `HKWorkoutSession` (`HeartRateSession`), mirrors it to the paired phone, and sends a
/// `HeartRateReading` snapshot once a second for as long as
/// broadcasting continues; stopping ends the HealthKit session and sends
/// one final "not active" message so `HeartRateMirroringCoordinator`
/// clears its live reading immediately rather than waiting on a
/// disconnect callback. The watch never creates a `WorkoutSession` or
/// `CardioSessionLog` itself — the phone owns every session's history,
/// this view model only produces a live number for the phone's active
/// workout and holds the phone's latest card for display.
@MainActor
@Observable
final class HeartRateBroadcastViewModel {
    /// One shared instance so the phone-triggered application delegate and the
    /// Watch's own controls observe the same broadcast. The Watch cannot
    /// create a workout; it asks the phone.
    static let shared = HeartRateBroadcastViewModel()

    var state: HeartRateBroadcastState = .idle
    var elapsedSeconds: Int = 0
    var isReconnectRequested = false
    private(set) var startAttempt = WatchIdleView.Attempt.none
    private(set) var reconnectAttempt = WatchIdleView.Attempt.none
    /// What the phone last said about today and the next days, kept for a
    /// morning on which the phone was not opened yet.
    private(set) var today: WatchToday? = WatchTodayCodec.decode(from: UserDefaults.standard.data(forKey: WatchTodayCodec.key))
    /// The phone's current sets, applied under the same rule as haptics.
    private(set) var sessionCard: WatchSessionCard?
    /// The latest card that could not be applied yet (it can arrive before the
    /// first heartbeat binds `phoneSessionID`).
    private var unappliedSessionCard: WatchSessionCard?

    private let heartRateSession = HeartRateSession()
    private let companion = WatchCompanionCoordinator.shared
    private let haptics = WatchHapticCoordinator.shared
    private var sessionID = UUID().uuidString
    /// When this Watch opened its half; a reconnect opens a new one.
    private var startedAt: Date?
    /// When the workout began on the phone.
    private var workoutStartedAt: Date?
    private var tickTask: Task<Void, Never>?
    private var startTask: Task<Void, Never>?
    private var watchdogTask: Task<Void, Never>?
    private var phoneSessionID: String?
    private var lastCompanionHeartbeatAt: Date?
    private var isPausedForMissingHeartbeat = false

    private static let heartbeatPolicy = WatchHeartbeatPolicy()
    private static let heartRateFreshnessPolicy = HeartRateFreshnessPolicy()

    var currentHeartRate: Double? { heartRateSession.currentHeartRate }

    var heartRateFreshness: HeartRateFreshness {
        Self.heartRateFreshnessPolicy.freshness(
            sampleTimestamp: heartRateSession.currentHeartRateSampleDate,
            sessionStartedAt: startedAt ?? .now,
            now: .now
        )
    }

    var heartRateSampleAgeSeconds: Int? {
        Self.heartRateFreshnessPolicy.ageSeconds(
            sampleTimestamp: heartRateSession.currentHeartRateSampleDate,
            now: .now
        )
    }

    /// What the clock counts from: the workout's own start, as on the phone.
    var clockStart: Date? { workoutStartedAt ?? startedAt }

    var isBroadcasting: Bool {
        switch state {
        case .broadcasting, .pausedWaitingForPhone: true
        default: false
        }
    }

    var errorMessage: String? {
        if case .failed(let message) = state { return message }
        return heartRateSession.errorMessage
    }

    /// Whether a workout runs on the phone: its last sign of life is recent
    /// and nothing has ended it since.
    func phoneIsTraining(now: Date = .now) -> Bool {
        guard let lastCompanionHeartbeatAt else { return false }
        return Self.heartbeatPolicy.action(lastHeartbeatAt: lastCompanionHeartbeatAt, now: now) == .healthy
    }

    init() {
        companion.onToday = { [weak self] today in
            self?.today = today
            UserDefaults.standard.set(WatchTodayCodec.encode(today), forKey: WatchTodayCodec.key)
        }
        heartRateSession.onRemoteStopRequested = { [weak self] in self?.stop() }
        companion.onMessage = { [weak self] message in self?.receiveCompanionMessage(message) }
        companion.onHapticSchedule = { [weak self] schedule in self?.receiveHapticSchedule(schedule) }
        companion.onSessionCard = { [weak self] card in self?.receiveSessionCard(card) }
        companion.activate()
    }

    #if DEBUG
    /// Made-up values for the App Store picture (scripts/store-screenshots.sh).
    func showExample(_ name: String) {
        switch name {
        case "today":
            today = WatchToday(days: [.init(
                date: .now, title: "Pull", detail: "5 exercises, 16 sets",
                exercises: ["Lat Pulldown", "Seated Row", "Face Pull"], canStart: true
            )])
            return
        case "rest":
            today = WatchToday(days: [.init(date: .now, title: "Rest day", detail: "Next: Legs, Friday")])
            return
        case "done":
            today = WatchToday(days: [.init(date: .now, title: "Done today: Pull, 16 sets", detail: "Next: Legs, Friday")])
            return
        case "lost":
            lastCompanionHeartbeatAt = .now
            reconnectAttempt = .failed("No answer. Open Daybench on your iPhone, then try again.")
            return
        case "empty":
            today = nil
            return
        default:
            break
        }
        state = .broadcasting
        startedAt = .now
        elapsedSeconds = 17 * 60 + 24
        heartRateSession.currentHeartRate = 128
        heartRateSession.currentHeartRateSampleDate = .now
        sessionCard = WatchSessionCard(heading: "Round 2 of 3", lines: [
            .init(id: "press", name: "Dumbbell Bench Press", target: "40 lb each × 9",
                  scheme: "3 × 8–12 reps", last: "Last: 40 lb each × 8"),
        ])
    }
    #endif

    func startFromPhone(activity: HeartRateActivity) {
        // A repeated HealthKit handoff is the reconnect path. If the old
        // mirrored workout is still alive locally, tear it down before opening
        // a replacement so HealthKit never sees two simultaneous sessions.
        let replacesExistingBroadcast = state == .broadcasting || state == .pausedWaitingForPhone
        guard state.canStart || replacesExistingBroadcast else { return }
        state = .preparing
        isReconnectRequested = false
        sessionID = UUID().uuidString
        // WatchConnectivity application context can still contain the prior
        // workout's heartbeat. Start unbound; the newest fresh heartbeat wins.
        // A card that came with it waits for that heartbeat.
        phoneSessionID = nil
        sessionCard = nil
        lastCompanionHeartbeatAt = nil
        workoutStartedAt = nil
        startAttempt = .none
        reconnectAttempt = .none
        companion.sendStatus(.starting, sessionID: phoneSessionID)
        let start = Date.now
        startedAt = start
        elapsedSeconds = 0

        startTask?.cancel()
        startTask = Task { @MainActor in
            do {
                if replacesExistingBroadcast {
                    tickTask?.cancel()
                    tickTask = nil
                    watchdogTask?.cancel()
                    watchdogTask = nil
                    haptics.cancel()
                    sendSnapshot(isSessionActive: false)
                    _ = await heartRateSession.end()
                }
                if try await heartRateSession.authorizationRequestStatus() == .shouldRequest {
                    companion.sendStatus(.needsHealthAuthorization, sessionID: phoneSessionID)
                }
                try await heartRateSession.start(activity: activity, mirrorToCompanion: true)
                guard !Task.isCancelled else { return }
                state = .broadcasting
                isPausedForMissingHeartbeat = false
                lastCompanionHeartbeatAt = lastCompanionHeartbeatAt ?? .now
                companion.sendStatus(.connected, sessionID: phoneSessionID)
                startTicking()
                startWatchdog()
            } catch {
                guard !Task.isCancelled else { return }
                state = .failed(error.localizedDescription)
                companion.sendStatus(.failed, sessionID: phoneSessionID, detail: error.localizedDescription)
            }
        }
    }

    /// "Start" on the Watch: the phone starts today's workout, and this Watch
    /// opens its half of it.
    func startTodaysWorkout() {
        guard state.canStart, startAttempt != .running else { return }
        startAttempt = .running
        Task { @MainActor in
            guard let answer = await companion.requestStart() else {
                startAttempt = .failed("Could not reach your iPhone. Start the workout there.")
                return
            }
            guard let activity = answer.activity else {
                startAttempt = .failed(answer.refusal ?? "The workout did not start. Start it on your iPhone.")
                return
            }
            // The phone may have opened this half meanwhile.
            if state.canStart { startFromPhone(activity: HeartRateActivity(activity)) }
            startAttempt = .none
        }
    }

    /// The Watch cannot invent a workout configuration of its own. Instead it
    /// asks the still-active iPhone session to repeat HealthKit's launch
    /// handoff; `startFromPhone(activity:)` then starts (or replaces) the local
    /// broadcaster with the authoritative activity configuration.
    func requestReconnect() {
        guard state != .preparing else { return }
        isReconnectRequested = true
        reconnectAttempt = .running
        companion.requestReconnect(sessionID: phoneSessionID)
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(10))
            guard let self, self.isReconnectRequested else { return }
            self.isReconnectRequested = false
            self.reconnectAttempt = .failed("No answer. Open Daybench on your iPhone, then try again.")
        }
    }

    func stop() {
        // Agnostic no-op: a redundant `.stopBroadcast` relay (the phone
        // sends one on every session-ending path, not just the one that
        // launched this broadcast) or a Stop tap after the phone already
        // signaled must never re-run teardown or emit a spurious "not
        // active" reading — `canStop` is false once there's nothing left
        // to stop.
        guard state.canStop else { return }
        startTask?.cancel()
        startTask = nil
        tickTask?.cancel()
        tickTask = nil
        watchdogTask?.cancel()
        watchdogTask = nil
        haptics.cancel()
        sessionCard = nil
        unappliedSessionCard = nil
        sendSnapshot(isSessionActive: false)
        companion.sendStatus(.ended, sessionID: phoneSessionID)
        Task { @MainActor in
            _ = await heartRateSession.end()
            state = .idle
            elapsedSeconds = 0
            startedAt = nil
            workoutStartedAt = nil
            phoneSessionID = nil
            lastCompanionHeartbeatAt = nil
            isPausedForMissingHeartbeat = false
            isReconnectRequested = false
        }
    }

    private func receiveCompanionMessage(_ message: WatchCompanionMessage) {
        switch message.kind {
        case .heartbeat:
            guard let sessionID = message.sessionID,
                  Self.heartbeatPolicy.shouldAcceptHeartbeat(
                      timestamp: message.timestamp,
                      after: lastCompanionHeartbeatAt,
                      now: .now
                  ) else { return }
            // A newer heartbeat supersedes cached context even when it belongs
            // to a new phone session. Older out-of-order messages cannot rebind.
            phoneSessionID = sessionID
            lastCompanionHeartbeatAt = message.timestamp
            workoutStartedAt = message.workoutStartedAt
            if let pending = unappliedSessionCard { receiveSessionCard(pending) }
        case .stop:
            guard phoneSessionID == nil || phoneSessionID == message.sessionID,
                  Self.heartbeatPolicy.shouldAcceptStop(
                      timestamp: message.timestamp,
                      workoutStartedAt: startedAt
                  ) else { return }
            if !state.canStop {
                phoneSessionID = nil
                lastCompanionHeartbeatAt = nil
                reconnectAttempt = .none
            }
            stop()
        case .status, .reconnectRequest:
            break
        }
    }

    private func receiveHapticSchedule(_ schedule: WatchHapticSchedule) {
        // Application context is intentionally "latest state" and may
        // survive from a previous workout. Never let an old session vibrate
        // during a new one (or while no phone-owned workout is active).
        guard Self.shouldApplyHapticSchedule(
            schedule,
            activePhoneSessionID: phoneSessionID,
            state: state
        ) else { return }
        haptics.apply(schedule)
    }

    private func receiveSessionCard(_ card: WatchSessionCard) {
        guard Self.shouldApplySessionCard(card, activePhoneSessionID: phoneSessionID, state: state) else {
            // Keep the newest card until a heartbeat binds the session.
            unappliedSessionCard = card
            return
        }
        unappliedSessionCard = nil
        sessionCard = card.isEmpty ? nil : card
    }

    static func shouldApplySessionCard(
        _ card: WatchSessionCard,
        activePhoneSessionID: String?,
        state: HeartRateBroadcastState
    ) -> Bool {
        state.canStop
            && activePhoneSessionID != nil
            && card.sessionID == activePhoneSessionID
    }

    static func shouldApplyHapticSchedule(
        _ schedule: WatchHapticSchedule,
        activePhoneSessionID: String?,
        state: HeartRateBroadcastState
    ) -> Bool {
        state.canStop
            && activePhoneSessionID != nil
            && schedule.sessionID == activePhoneSessionID
    }

    private func startWatchdog() {
        watchdogTask?.cancel()
        watchdogTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(5))
                guard let self, !Task.isCancelled else { return }
                let lastHeartbeatAt = self.lastCompanionHeartbeatAt ?? self.startedAt ?? .now
                switch Self.heartbeatPolicy.action(lastHeartbeatAt: lastHeartbeatAt, now: .now) {
                case .end:
                    self.stop()
                    return
                case .pause:
                    if !self.isPausedForMissingHeartbeat {
                        self.heartRateSession.pause()
                        self.isPausedForMissingHeartbeat = true
                        self.state = .pausedWaitingForPhone
                        self.companion.sendStatus(.pausedWaitingForPhone, sessionID: self.phoneSessionID)
                    }
                case .healthy:
                    if self.isPausedForMissingHeartbeat {
                        self.heartRateSession.resume()
                        self.isPausedForMissingHeartbeat = false
                        self.state = .broadcasting
                        self.companion.sendStatus(.connected, sessionID: self.phoneSessionID)
                    }
                }
            }
        }
    }

    private func startTicking() {
        tickTask?.cancel()
        tickTask = Task { @MainActor [weak self] in
            guard let self else { return }
            while !Task.isCancelled {
                if let clockStart = self.clockStart {
                    self.elapsedSeconds = max(0, Int(Date.now.timeIntervalSince(clockStart)))
                }
                self.sendSnapshot(isSessionActive: true)
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    private func sendSnapshot(isSessionActive: Bool) {
        heartRateSession.sendRemoteMessage(
            HeartRateReading(
                sessionID: sessionID,
                heartRate: heartRateSession.currentHeartRate,
                sampleTimestamp: heartRateSession.currentHeartRateSampleDate,
                isSessionActive: isSessionActive
            )
        )
    }
}

extension HeartRateActivity {
    init(_ activity: WatchStartAnswer.Activity) {
        switch activity {
        case .strength: self = .strengthTraining
        case .mobility: self = .flexibility
        case .running: self = .running
        case .stairs: self = .stairClimbing
        case .cycling: self = .cycling
        case .other: self = .other
        }
    }
}
