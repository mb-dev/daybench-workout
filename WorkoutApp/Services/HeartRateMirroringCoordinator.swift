import Foundation
import HealthKit
import Observation
import WatchConnectivity
import WorkoutCore
import WorkoutFlow

enum WatchConnectionState: Equatable {
    case idle
    case starting
    case needsPermissions
    case connected
    case pausedWaitingForPhone
    case failed(String)
}

/// The line about the Watch at the top of a running workout.
struct WatchWorkoutStatus: Equatable {
    var text: String
    /// Tapping it connects again, or asks for what is missing.
    var canConnect: Bool

    /// Nothing to say without a paired Watch, and nothing while heart rate
    /// arrives: the number next to the clock says it.
    init?(isPaired: Bool, state: WatchConnectionState, freshness: HeartRateFreshness) {
        guard isPaired else { return nil }
        switch state {
        case .needsPermissions: (text, canConnect) = ("Add heart rate", true)
        case .idle, .pausedWaitingForPhone, .failed: (text, canConnect) = ("Watch not connected", true)
        case .starting: (text, canConnect) = ("Connecting Watch…", false)
        case .connected:
            canConnect = false
            switch freshness {
            case .recent: return nil
            case .acquiring: text = "Reading heart rate…"
            case .delayed: text = "Heart rate delayed"
            case .unavailable: text = "No heart rate"
            }
        }
    }
}

/// The production `HeartRateProviding` for every workout on iPhone. Starting
/// an iPhone workout launches the Watch's primary `HKWorkoutSession`; HealthKit
/// mirroring carries live BPM, while WatchConnectivity carries pre-session
/// status, a five-second iPhone heartbeat, and a reliable stop fallback.
@MainActor
@Observable
final class HeartRateMirroringCoordinator: NSObject, HeartRateProviding {
    static let shared = HeartRateMirroringCoordinator()

    var workoutStatus: WatchWorkoutStatus? {
        WatchWorkoutStatus(isPaired: isWatchPaired, state: connectionState, freshness: heartRateFreshness)
    }

    private(set) var isWatchPaired = false
    var isMirroring = false
    var statusText = "Not connected"
    var errorMessage: String?
    var connectionState: WatchConnectionState = .idle
    var heartRateFreshness: HeartRateFreshness = .acquiring
    var heartRateSampleAgeSeconds: Int?
    /// Last-known BPM for presentation. Unlike `currentHeartRate`, this may
    /// remain visible while explicitly labeled `.delayed`; it is never exposed
    /// to `SessionEngine` for recording once it is no longer recent.
    var displayedHeartRate: Double?
    /// Latest heart-rate sample mirrored from the watch's broadcast —
    /// `nil` whenever nothing is currently broadcasting. Read by
    /// `SessionEngine.heartRateProvider` once a second while a workout
    /// runs.
    var currentHeartRate: Double?

    private let healthStore = HKHealthStore()
    private var mirroredSession: HKWorkoutSession?
    private var hasRequestedAuthorization = false
    private var phoneSessionID: String?
    private var heartbeatTask: Task<Void, Never>?
    private var watchLaunchTask: Task<Void, Never>?
    private var watchLaunchTimeoutTask: Task<Void, Never>?
    private var watchLaunchAttemptID: UUID?
    /// Launch attempts the coordinator may still repeat by itself before
    /// leaving the Reconnect control to the athlete. Refilled by a new
    /// workout, a manual retry and every heart-rate sample that arrives.
    private var automaticRetriesLeft = 0
    /// The current workout's connection diagnostics and the session they
    /// are saved under.
    private var connectionLog: WatchConnectionLog?
    private var connectionLogSessionID: String?
    private let connectionLogStore = WatchConnectionLogStore.shared
    private var automaticRetryTask: Task<Void, Never>?
    private static let automaticRetryBudget = 3
    private var activePlan: SessionPlan?
    /// When the Watch was last asked to open its half.
    private var watchWorkoutStartedAt: Date?
    /// When the workout itself began, also before this app was reopened.
    private var workoutStartedAt: Date?
    private var latestHeartRateSampleAt: Date?
    private var latestHeartRateValue: Double?
    private let heartRateFreshnessPolicy = HeartRateFreshnessPolicy()
    private var lastHapticGeneration: String?
    private var pendingHapticSchedule: WatchHapticSchedule?
    private var lastWatchSessionCard: WatchSessionCard?
    private var pendingWatchSessionCard: WatchSessionCard?
    private var watchToday: WatchToday?
    private var sentWatchToday: WatchToday?
    private var outboundApplicationContext: [String: Any] = [:]
    /// The Watch asked for the workout that starts now and opens its own
    /// half as soon as it has the answer; it needs no launch.
    var nextWorkoutStartsOnWatch = false
    /// "Start" on the Watch. Set at launch, also when no screen is up.
    var onStartRequest: (@MainActor () -> WatchStartAnswer)?
    /// "Reconnect" on the Watch, when no workout runs in this process.
    var onResumeRequest: (@MainActor () -> Void)?

    private override init() {
        super.init()
    }

    /// Call once at app launch. Asks for nothing.
    func configureMirroringHandler() {
        healthStore.workoutSessionMirroringStartHandler = { [weak self] mirroredSession in
            Task { @MainActor in
                self?.attach(mirroredSession)
            }
        }
        activateCompanionSession()
    }

    /// Called from `SessionEngine`'s session-start hook. `startWatchApp` asks
    /// watchOS to launch (or wake) `WorkoutWatchApp` and deliver this
    /// configuration to `WatchAppDelegate.handle(_:)`, the Watch app's only
    /// workout-start path. A failure is reflected on the active workout screen.
    func launchWatchApp(for plan: SessionPlan?, sessionID: String?, startedAt: Date?, startsItself: Bool = false) {
        // The Watch would save the made-up workout to Apple Health.
        guard !SampleData.isActive else { return }
        phoneSessionID = UUID().uuidString
        workoutStartedAt = startedAt
        activePlan = plan
        // A resumed workout carries on with the log it already has.
        connectionLogSessionID = sessionID
        connectionLog = sessionID.flatMap(connectionLogStore.log(for:)) ?? WatchConnectionLog(startedAt: .now)
        automaticRetriesLeft = Self.automaticRetryBudget
        startCompanionHeartbeat()
        if startsItself || nextWorkoutStartsOnWatch {
            expectWatchWorkout()
        } else {
            launchWatchUnlessItWouldAsk()
        }
    }

    /// The Watch is opening its half of the workout by itself. If it does
    /// not appear, the usual launch follows.
    func expectWatchWorkout() {
        guard heartbeatTask != nil else { return }
        let attemptID = UUID()
        watchLaunchAttemptID = attemptID
        connectionState = .starting
        statusText = "Starting Watch"
        watchWorkoutStartedAt = .now
        sendHeartbeat()
        startWatchLaunchTimeout(for: attemptID)
    }

    /// Someone without a Watch, or who has not turned heart rate on, sees no
    /// question when a workout starts: "Add heart rate" asks.
    private func launchWatchUnlessItWouldAsk() {
        guard isWatchPaired else { return }
        Task { @MainActor in
            let mustAsk = await mustAskForHeartRate()
            guard heartbeatTask != nil else { return }
            if mustAsk {
                connectionState = .needsPermissions
            } else {
                attemptWatchLaunch(for: activePlan)
            }
        }
    }

    private func mustAskForHeartRate() async -> Bool {
        guard !hasRequestedAuthorization, HKHealthStore.isHealthDataAvailable() else { return false }
        let status = try? await healthStore.statusForAuthorizationRequest(
            toShare: Self.typesToShare, read: Self.typesToRead
        )
        return status == .shouldRequest
    }

    private func updateWatchPairing() {
        let session = WCSession.default
        let isPaired = session.activationState == .activated && session.isPaired
        guard isPaired != isWatchPaired else { return }
        isWatchPaired = isPaired
        // The workout began before the phone knew about its Watch.
        if isPaired, heartbeatTask != nil, connectionState == .idle { launchWatchUnlessItWouldAsk() }
    }

    /// Repeats the Watch launch handshake without replacing the phone-owned
    /// workout identity. This is callable from the active iPhone UI and from a
    /// Watch `.reconnectRequest` received over WatchConnectivity.
    func retryWatchConnection(for plan: SessionPlan?) {
        retryWatchConnection(for: plan, requestedByWatch: false)
    }

    private func retryWatchConnection(for plan: SessionPlan?, requestedByWatch: Bool) {
        guard heartbeatTask != nil else { return }
        activePlan = plan ?? activePlan
        automaticRetriesLeft = Self.automaticRetryBudget
        if requestedByWatch {
            connectionLog?.watchReconnectRequests += 1
        } else {
            connectionLog?.manualReconnects += 1
        }
        attemptWatchLaunch(for: activePlan)
    }

    private func saveConnectionLog() {
        guard let connectionLog, let connectionLogSessionID else { return }
        connectionLogStore.save(connectionLog, for: connectionLogSessionID)
    }

    private func logFailure(_ keyPath: WritableKeyPath<WatchConnectionLog, Int>, _ reason: String) {
        connectionLog?[keyPath: keyPath] += 1
        connectionLog?.lastFailure = reason
        saveConnectionLog()
    }

    /// Repeats the launch handshake after a failed launch, a launch that
    /// never connected, or a dropped connection: what the athlete otherwise
    /// does by tapping Reconnect. Bounded, and never after the Watch ended
    /// the workout itself. Returns whether a retry was scheduled.
    @discardableResult
    private func retryAutomatically() -> Bool {
        guard heartbeatTask != nil, automaticRetriesLeft > 0 else { return false }
        automaticRetriesLeft -= 1
        connectionLog?.automaticRetries += 1
        automaticRetryTask?.cancel()
        connectionState = .starting
        statusText = "Starting Watch"
        automaticRetryTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(2))
            guard let self, !Task.isCancelled, self.heartbeatTask != nil else { return }
            self.attemptWatchLaunch(for: self.activePlan)
        }
        return true
    }

    private func attemptWatchLaunch(for plan: SessionPlan?) {
        watchLaunchTask?.cancel()
        watchLaunchTimeoutTask?.cancel()
        automaticRetryTask?.cancel()
        automaticRetryTask = nil
        // A relaunch makes the Watch replace its workout, which disconnects
        // the session mirrored so far. Let go of it first, so that expected
        // drop is not reported as a lost link and retried again.
        mirroredSession?.delegate = nil
        mirroredSession = nil
        let attemptID = UUID()
        watchLaunchAttemptID = attemptID
        connectionLog?.launchAttempts += 1
        saveConnectionLog()
        connectionState = .starting
        statusText = "Starting Watch"
        errorMessage = nil
        watchWorkoutStartedAt = .now
        latestHeartRateSampleAt = nil
        latestHeartRateValue = nil
        heartRateFreshness = .acquiring
        heartRateSampleAgeSeconds = nil
        currentHeartRate = nil
        displayedHeartRate = nil
        sendHeartbeat()

        let configuration = watchConfiguration(for: plan)
        watchLaunchTask = Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                // Authorization must finish before asking HealthKit to launch
                // the companion. Previously these raced and the launch error
                // was silently discarded on a first run.
                try await self.requestAuthorizationIfNeeded()
                try Task.checkCancellation()
                try await self.startWatchApp(with: configuration)
                try Task.checkCancellation()
                guard self.watchLaunchAttemptID == attemptID else { return }
                self.watchLaunchTask = nil
                self.startWatchLaunchTimeout(for: attemptID)
            } catch is CancellationError {
                return
            } catch {
                guard self.watchLaunchAttemptID == attemptID else { return }
                self.watchLaunchTask = nil
                self.logFailure(\.launchFailures, error.localizedDescription)
                guard !self.retryAutomatically() else { return }
                // Status, not an interruption: the workout screen shows
                // "Watch unavailable" with Reconnect.
                self.statusText = "Watch not launched: \(error.localizedDescription)"
                self.connectionState = .failed(error.localizedDescription)
            }
        }
    }

    private func watchConfiguration(for plan: SessionPlan?) -> HKWorkoutConfiguration {
        let configuration = HKWorkoutConfiguration()
        switch plan?.category ?? .strength {
        case .strength:
            configuration.activityType = .traditionalStrengthTraining
            configuration.locationType = .indoor
        case .mobility:
            configuration.activityType = .flexibility
            configuration.locationType = .indoor
        case .cardio:
            switch plan?.cardioActivityKind {
            case .running:
                configuration.activityType = .running
                configuration.locationType = .outdoor
            case .stairClimbing:
                configuration.activityType = .stairClimbing
                configuration.locationType = .indoor
            case .cycling:
                configuration.activityType = .cycling
                configuration.locationType = .indoor
            case .other, .none:
                configuration.activityType = .other
                configuration.locationType = .indoor
            }
        }
        return configuration
    }

    private func startWatchApp(with configuration: HKWorkoutConfiguration) async throws {
        try await withCheckedThrowingContinuation { continuation in
            healthStore.startWatchApp(with: configuration) { success, error in
                if success {
                    continuation.resume()
                } else {
                    continuation.resume(throwing: error ?? HeartRateMirroringError.watchLaunchFailed)
                }
            }
        }
    }

    private func startWatchLaunchTimeout(for attemptID: UUID) {
        watchLaunchTimeoutTask?.cancel()
        watchLaunchTimeoutTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(15))
            guard let self,
                  !Task.isCancelled,
                  self.watchLaunchAttemptID == attemptID,
                  self.connectionState == .starting else { return }
            self.logFailure(\.launchTimeouts, "Watch app launched but did not connect in 15 s")
            guard !self.retryAutomatically() else { return }
            let message = "Watch did not connect. Check that it is unlocked, then retry."
            self.statusText = message
            self.connectionState = .failed(message)
        }
    }

    /// The watch already pushes `HeartRateReading` HR snapshots to
    /// the phone via `sendToRemoteWorkoutSession`; this pushes a stop
    /// command the other way, called from `onSessionEnded` (session
    /// complete, early save-and-finish, or discard) so a watch broadcast
    /// the phone auto-launched also stops without the athlete reaching
    /// for the watch. No-ops if nothing is currently mirroring — nothing
    /// to stop, e.g. a strength-only day that never launched the watch.
    func sendStopSignal() {
        cancelWatchHaptics()
        saveConnectionLog()
        connectionLog = nil
        connectionLogSessionID = nil
        sendCompanionMessage(WatchCompanionMessage(
            kind: .stop,
            sessionID: phoneSessionID
        ))
        heartbeatTask?.cancel()
        heartbeatTask = nil
        watchLaunchTask?.cancel()
        watchLaunchTask = nil
        watchLaunchTimeoutTask?.cancel()
        watchLaunchTimeoutTask = nil
        watchLaunchAttemptID = nil
        automaticRetryTask?.cancel()
        automaticRetryTask = nil
        automaticRetriesLeft = 0
        activePlan = nil
        connectionState = .idle
        // `sendToRemoteWorkoutSession` itself is unavailable on Mac
        // Catalyst (there's no paired watch to mirror to, or a phone to
        // mirror from) — this whole coordinator only exists for the real
        // app's iOS build; DesignWall (the only Catalyst target) never
        // has a `mirroredSession` to begin with since nothing in its
        // fixtures drives real HealthKit mirroring.
        #if !targetEnvironment(macCatalyst)
        guard let mirroredSession, let data = WatchControlMessageCodec.encode(WatchControlMessage(command: .stopBroadcast)) else { return }
        mirroredSession.sendToRemoteWorkoutSession(data: data) { [weak self] success, error in
            guard !success, let error else { return }
            Task { @MainActor in
                // Same fire-and-forget contract as the launch hint: a
                // stop signal that could not reach the watch is status,
                // not an interruption.
                self?.statusText = "Watch stop signal not delivered: \(error.localizedDescription)"
            }
        }
        #endif
    }

    func reset() {
        heartbeatTask?.cancel()
        heartbeatTask = nil
        watchLaunchTask?.cancel()
        watchLaunchTask = nil
        watchLaunchTimeoutTask?.cancel()
        watchLaunchTimeoutTask = nil
        watchLaunchAttemptID = nil
        automaticRetryTask?.cancel()
        automaticRetryTask = nil
        automaticRetriesLeft = 0
        activePlan = nil
        mirroredSession = nil
        isMirroring = false
        statusText = "Not connected"
        errorMessage = nil
        currentHeartRate = nil
        displayedHeartRate = nil
        connectionState = .idle
        phoneSessionID = nil
        watchWorkoutStartedAt = nil
        latestHeartRateSampleAt = nil
        latestHeartRateValue = nil
        heartRateFreshness = .acquiring
        heartRateSampleAgeSeconds = nil
        lastHapticGeneration = nil
        pendingHapticSchedule = nil
        lastWatchSessionCard = nil
        pendingWatchSessionCard = nil
    }

    func syncWatchHaptics(_ schedule: WatchHapticSchedule?) {
        guard let schedule else {
            cancelWatchHaptics()
            return
        }
        guard schedule.generation != lastHapticGeneration else { return }
        var scoped = schedule
        scoped.sessionID = phoneSessionID
        pendingHapticSchedule = scoped
        if sendHapticSchedule(scoped) {
            lastHapticGeneration = schedule.generation
            pendingHapticSchedule = nil
        }
    }

    func sendWatchHapticCue(_ cue: WatchHapticSchedule.Cue) {
        _ = sendHapticSchedule(WatchHapticSchedule(
            sessionID: phoneSessionID,
            generation: "immediate-\(UUID().uuidString)",
            events: [.init(date: .now, cue: cue)]
        ))
    }

    private func cancelWatchHaptics() {
        guard lastHapticGeneration != nil || pendingHapticSchedule != nil else { return }
        lastHapticGeneration = nil
        let cancellation = WatchHapticSchedule(
            sessionID: phoneSessionID,
            generation: "cancel-\(UUID().uuidString)",
            events: []
        )
        pendingHapticSchedule = cancellation
        if sendHapticSchedule(cancellation) {
            pendingHapticSchedule = nil
        }
    }

    @discardableResult
    private func sendHapticSchedule(_ schedule: WatchHapticSchedule) -> Bool {
        guard WCSession.isSupported(), let data = WatchHapticScheduleCodec.encode(schedule) else { return false }
        let session = WCSession.default
        guard session.activationState == .activated else {
            pendingHapticSchedule = schedule
            return false
        }
        outboundApplicationContext["watchHapticSchedule"] = data
        do {
            try session.updateApplicationContext(outboundApplicationContext)
        } catch {
            pendingHapticSchedule = schedule
            return false
        }
        if session.isReachable {
            session.sendMessageData(data, replyHandler: nil)
        }
        return true
    }

    /// Mirrors the phone's current sets to the Watch display. `nil` sends the
    /// empty "clear" card once; an unchanged card is never resent.
    func syncWatchSessionCard(_ card: WatchSessionCard?) {
        var scoped = card ?? .empty()
        scoped.sessionID = phoneSessionID
        guard scoped != lastWatchSessionCard else { return }
        pendingWatchSessionCard = scoped
        if sendWatchSessionCard(scoped) {
            lastWatchSessionCard = scoped
            pendingWatchSessionCard = nil
        }
    }

    @discardableResult
    private func sendWatchSessionCard(_ card: WatchSessionCard) -> Bool {
        guard WCSession.isSupported(), let data = WatchSessionCardCodec.encode(card) else { return false }
        let session = WCSession.default
        guard session.activationState == .activated else {
            pendingWatchSessionCard = card
            return false
        }
        outboundApplicationContext["watchSessionCard"] = data
        do {
            try session.updateApplicationContext(outboundApplicationContext)
        } catch {
            pendingWatchSessionCard = card
            return false
        }
        if session.isReachable {
            session.sendMessageData(data, replyHandler: nil)
        }
        return true
    }

    /// Today and the next days, for the Watch without a workout. Travels in
    /// the same application context as the card, under its own name.
    func syncWatchToday(_ today: WatchToday) {
        watchToday = today
        sendWatchToday()
    }

    private func sendWatchToday() {
        guard let watchToday, watchToday != sentWatchToday, WCSession.isSupported(),
              WCSession.default.activationState == .activated,
              let data = WatchTodayCodec.encode(watchToday) else { return }
        outboundApplicationContext[WatchTodayCodec.key] = data
        guard (try? WCSession.default.updateApplicationContext(outboundApplicationContext)) != nil else { return }
        sentWatchToday = watchToday
        if WCSession.default.isReachable {
            WCSession.default.sendMessage([WatchTodayCodec.key: data], replyHandler: nil)
        }
    }

    private func flushPendingWatchSessionCard() {
        guard let pendingWatchSessionCard, sendWatchSessionCard(pendingWatchSessionCard) else { return }
        lastWatchSessionCard = pendingWatchSessionCard
        self.pendingWatchSessionCard = nil
    }

    private func flushPendingHapticSchedule() {
        guard let pendingHapticSchedule, sendHapticSchedule(pendingHapticSchedule) else { return }
        lastHapticGeneration = pendingHapticSchedule.generation
        self.pendingHapticSchedule = nil
    }

    private func attach(_ session: HKWorkoutSession) {
        watchLaunchTimeoutTask?.cancel()
        watchLaunchTimeoutTask = nil
        mirroredSession = session
        mirroredSession?.delegate = self
        isMirroring = true
        statusText = "Connected to Watch"
        errorMessage = nil
        connectionState = .connected
    }

    private static let typesToShare: Set<HKSampleType> = [HKObjectType.workoutType()]
    private static let typesToRead: Set<HKObjectType> = [HKObjectType.workoutType(), HKQuantityType(.heartRate)]

    private func requestAuthorizationIfNeeded() async throws {
        guard !hasRequestedAuthorization else { return }
        guard HKHealthStore.isHealthDataAvailable() else {
            throw HeartRateMirroringError.healthDataUnavailable
        }

        try await healthStore.requestAuthorization(toShare: Self.typesToShare, read: Self.typesToRead)
        hasRequestedAuthorization = true
    }

    private func activateCompanionSession() {
        guard WCSession.isSupported() else { return }
        let session = WCSession.default
        session.delegate = self
        session.activate()
        receiveApplicationContext(session.receivedApplicationContext)
    }

    private func startCompanionHeartbeat() {
        heartbeatTask?.cancel()
        sendHeartbeat()
        heartbeatTask = Task { @MainActor [weak self] in
            var secondsSinceHeartbeat = 0
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard let self, !Task.isCancelled else { return }
                secondsSinceHeartbeat += 1
                if secondsSinceHeartbeat >= 5 {
                    self.sendHeartbeat()
                    secondsSinceHeartbeat = 0
                }
                self.refreshHeartRateFreshness()
                self.connectionLog?.observeSecond(freshness: self.heartRateFreshness)
            }
        }
    }

    private func refreshHeartRateFreshness(now: Date = .now) {
        let startedAt = watchWorkoutStartedAt ?? now
        heartRateFreshness = heartRateFreshnessPolicy.freshness(
            sampleTimestamp: latestHeartRateSampleAt,
            sessionStartedAt: startedAt,
            now: now
        )
        heartRateSampleAgeSeconds = heartRateFreshnessPolicy.ageSeconds(
            sampleTimestamp: latestHeartRateSampleAt,
            now: now
        )
        currentHeartRate = heartRateFreshnessPolicy.recordableValue(
            latestHeartRateValue,
            freshness: heartRateFreshness
        )
        displayedHeartRate = heartRateFreshnessPolicy.displayableValue(
            latestHeartRateValue,
            freshness: heartRateFreshness
        )
    }

    private func sendHeartbeat() {
        sendCompanionMessage(WatchCompanionMessage(
            kind: .heartbeat,
            sessionID: phoneSessionID,
            workoutStartedAt: workoutStartedAt
        ))
    }

    private func sendCompanionMessage(_ message: WatchCompanionMessage) {
        guard WCSession.isSupported(), let data = WatchCompanionMessageCodec.encode(message) else { return }
        let session = WCSession.default
        outboundApplicationContext["watchCompanionMessage"] = data
        try? session.updateApplicationContext(outboundApplicationContext)
        if session.isReachable {
            session.sendMessageData(data, replyHandler: nil)
        }
    }

    private func receiveApplicationContext(_ context: [String: Any]) {
        guard let data = context["watchCompanionMessage"] as? Data else { return }
        receiveCompanionData(data)
    }

    private func receiveCompanionData(_ data: Data) {
        guard let message = WatchCompanionMessageCodec.decode(data) else { return }
        receiveCompanionMessage(message)
    }

    private func receiveCompanionMessage(_ message: WatchCompanionMessage) {
        if message.kind == .reconnectRequest {
            // The iPhone closed the app during the workout: the Watch woke
            // it, so the workout goes on first.
            if heartbeatTask == nil, Date.now.timeIntervalSince(message.timestamp) < 15 {
                onResumeRequest?()
                return
            }
            guard heartbeatTask != nil,
                  Date.now.timeIntervalSince(message.timestamp) < 15,
                  message.sessionID == nil || message.sessionID == phoneSessionID,
                  connectionState != .starting else { return }
            retryWatchConnection(for: activePlan, requestedByWatch: true)
            return
        }
        guard message.kind == .status,
              message.sessionID == nil || message.sessionID == phoneSessionID,
              let startedAt = watchWorkoutStartedAt,
              message.timestamp >= startedAt.addingTimeInterval(-1),
              let status = message.status else { return }
        switch status {
        case .starting:
            connectionState = .starting
        case .needsHealthAuthorization:
            connectionState = .needsPermissions
        case .connected:
            watchLaunchTimeoutTask?.cancel()
            watchLaunchTimeoutTask = nil
            connectionState = .connected
        case .pausedWaitingForPhone:
            connectionState = .pausedWaitingForPhone
        case .ended:
            connectionState = .idle
        case .failed:
            watchLaunchTimeoutTask?.cancel()
            watchLaunchTimeoutTask = nil
            logFailure(\.watchFailures, message.detail ?? "Watch workout could not start")
            guard !retryAutomatically() else { return }
            connectionState = .failed(message.detail ?? "Watch workout could not start")
        }
    }
}

extension HeartRateMirroringCoordinator: HKWorkoutSessionDelegate {
    nonisolated func workoutSession(
        _ workoutSession: HKWorkoutSession,
        didChangeTo toState: HKWorkoutSessionState,
        from fromState: HKWorkoutSessionState,
        date: Date
    ) {
        Task { @MainActor in
            switch toState {
            case .running:
                self.statusText = "Running on Watch"
                self.isMirroring = true
                self.connectionState = .connected
            case .paused:
                self.statusText = "Paused on Watch"
            case .ended, .stopped:
                self.statusText = "Watch broadcast ended"
                self.isMirroring = false
                self.currentHeartRate = nil
                self.displayedHeartRate = nil
                self.connectionState = .idle
            default:
                self.statusText = "Watch state: \(toState.rawValue)"
            }
        }
    }

    nonisolated func workoutSession(_ workoutSession: HKWorkoutSession, didFailWithError error: Error) {
        Task { @MainActor in
            self.errorMessage = error.localizedDescription
            self.statusText = "Watch connection failed"
            self.isMirroring = false
            self.currentHeartRate = nil
            self.displayedHeartRate = nil
            self.connectionState = .failed(error.localizedDescription)
        }
    }

    nonisolated func workoutSession(
        _ workoutSession: HKWorkoutSession,
        didReceiveDataFromRemoteWorkoutSession data: [Data]
    ) {
        let messages = data.compactMap(HeartRateReadingCodec.decode)
        guard let latest = messages.last else { return }
        Task { @MainActor in
            guard Date.now.timeIntervalSince(latest.timestamp) < 10 else { return }
            self.isMirroring = latest.isSessionActive
            if latest.isSessionActive {
                self.latestHeartRateSampleAt = latest.sampleTimestamp
                self.latestHeartRateValue = latest.heartRate
                if latest.heartRate != nil, self.heartbeatTask != nil {
                    self.automaticRetriesLeft = Self.automaticRetryBudget
                    if self.connectionLog?.secondsToFirstReading == nil {
                        self.connectionLog?.observeReading(at: .now)
                        self.saveConnectionLog()
                    }
                }
                self.refreshHeartRateFreshness()
            } else {
                self.currentHeartRate = nil
                self.displayedHeartRate = nil
                self.latestHeartRateSampleAt = nil
                self.latestHeartRateValue = nil
            }
            if !latest.isSessionActive {
                self.statusText = "Watch broadcast ended"
            }
        }
    }

    nonisolated func workoutSession(
        _ workoutSession: HKWorkoutSession,
        didDisconnectFromRemoteDeviceWithError error: Error?
    ) {
        Task { @MainActor in
            // Only the session in use can lose the link.
            guard workoutSession === self.mirroredSession else { return }
            self.statusText = "Disconnected from Watch"
            self.isMirroring = false
            self.currentHeartRate = nil
            self.displayedHeartRate = nil
            self.mirroredSession = nil
            if self.heartbeatTask != nil {
                self.logFailure(\.disconnects, error?.localizedDescription ?? "Watch disconnected")
            }
            if self.heartbeatTask != nil, !self.retryAutomatically() {
                self.connectionState = .pausedWaitingForPhone
            }
        }
    }
}

extension HeartRateMirroringCoordinator: WCSessionDelegate {
    nonisolated func session(
        _ session: WCSession,
        activationDidCompleteWith activationState: WCSessionActivationState,
        error: Error?
    ) {
        let message = (session.receivedApplicationContext["watchCompanionMessage"] as? Data)
            .flatMap(WatchCompanionMessageCodec.decode)
        // A context replaces the one before it, so what an earlier launch
        // said about today is carried along.
        let today = session.applicationContext[WatchTodayCodec.key] as? Data
        Task { @MainActor in
            self.updateWatchPairing()
            if let today, self.outboundApplicationContext[WatchTodayCodec.key] == nil {
                self.outboundApplicationContext[WatchTodayCodec.key] = today
            }
            self.sendWatchToday()
            if let message { self.receiveCompanionMessage(message) }
            self.flushPendingHapticSchedule()
            self.flushPendingWatchSessionCard()
        }
    }

    #if !targetEnvironment(macCatalyst)
    nonisolated func sessionWatchStateDidChange(_ session: WCSession) {
        Task { @MainActor in
            self.updateWatchPairing()
            // A Watch app that was just installed has heard nothing yet.
            self.sentWatchToday = nil
            self.sendWatchToday()
        }
    }
    #endif

    nonisolated func sessionDidBecomeInactive(_ session: WCSession) {}

    nonisolated func sessionDidDeactivate(_ session: WCSession) {
        session.activate()
    }

    nonisolated func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) {
        guard let data = applicationContext["watchCompanionMessage"] as? Data,
              let message = WatchCompanionMessageCodec.decode(data) else { return }
        Task { @MainActor in
            self.receiveCompanionMessage(message)
        }
    }

    nonisolated func session(
        _ session: WCSession, didReceiveMessage message: [String: Any], replyHandler: @escaping ([String: Any]) -> Void
    ) {
        let answer = WatchReply(send: replyHandler)
        guard message[WatchStartAnswer.request] != nil else { return answer.send([:]) }
        Task { @MainActor in
            let result = self.onStartRequest?() ?? .refused("Open Daybench on your iPhone first.")
            answer.send([WatchStartAnswer.key: WatchTodayCodec.encode(result) ?? Data()])
        }
    }

    nonisolated func session(_ session: WCSession, didReceiveMessageData messageData: Data) {
        guard let message = WatchCompanionMessageCodec.decode(messageData) else { return }
        Task { @MainActor in
            self.receiveCompanionMessage(message)
        }
    }
}

/// WatchConnectivity's reply may be sent from any thread.
private struct WatchReply: @unchecked Sendable {
    let send: ([String: Any]) -> Void
}

enum HeartRateMirroringError: LocalizedError {
    case healthDataUnavailable
    case watchLaunchFailed

    var errorDescription: String? {
        switch self {
        case .healthDataUnavailable:
            "Health data is not available on this iPhone."
        case .watchLaunchFailed:
            "The iPhone could not launch the Watch workout."
        }
    }
}
