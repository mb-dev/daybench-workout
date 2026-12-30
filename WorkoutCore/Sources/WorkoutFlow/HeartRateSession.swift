#if os(watchOS)
import Foundation
import HealthKit
import Observation
import WorkoutCore

/// `HealthKit` only exists on iOS/watchOS (no `HealthKit.framework` on
/// macOS) — this whole file compiles to nothing outside `#if os(watchOS)`,
/// so `WorkoutFlow` still ships cleanly on macOS for `ScenarioDriver`/
/// `swift test`.
public enum HeartRateActivity: Equatable {
    case cycling
    case running
    case stairClimbing
    case strengthTraining
    case flexibility
    case other

    var healthKitType: HKWorkoutActivityType {
        switch self {
        case .cycling: .cycling
        case .running: .running
        case .stairClimbing: .stairClimbing
        case .strengthTraining: .traditionalStrengthTraining
        case .flexibility: .flexibility
        case .other: .other
        }
    }

    var locationType: HKWorkoutSessionLocationType {
        self == .running ? .outdoor : .indoor
    }
}

private enum HeartRateHealthKit {
    static let heartRateType = HKQuantityType.quantityType(forIdentifier: .heartRate)!
    static let distanceType = HKQuantityType.quantityType(forIdentifier: .distanceWalkingRunning)!
    static let energyType = HKQuantityType.quantityType(forIdentifier: .activeEnergyBurned)!
    static let bpmUnit = HKUnit.count().unitDivided(by: .minute())
}

/// The watch's one piece of HealthKit machinery
/// pure HR broadcaster). Opens an `HKWorkoutSession`, mirrors it to the
/// paired phone so `HeartRateMirroringCoordinator` can attach, and
/// forwards each `HeartRateReading` broadcast over that mirrored
/// session's data channel — no phone-to-watch messages flow the other
/// way any more (the watch starts/stops from its own screen), so this
/// only ever sends, never listens.
@MainActor
@Observable
public class HeartRateSession: NSObject {
    public var currentHeartRate: Double?
    public var currentHeartRateSampleDate: Date?
    public var state: HeartRateSessionLifecycleState = .idle
    public var errorMessage: String?
    /// Fired when the phone requests a stop via a `.stopBroadcast`
    /// `WatchControlMessage` over the mirrored session's reverse channel —
    /// the same signal the phone sends on session end/discard. Set by
    /// `HeartRateBroadcastViewModel` to its own `stop()`, so a
    /// phone-initiated stop runs through the exact same teardown path as
    /// tapping the watch's own Stop button.
    public var onRemoteStopRequested: (() -> Void)?

    private let healthStore = HKHealthStore()
    private var session: HKWorkoutSession?
    private var builder: HKLiveWorkoutBuilder?
    private var finishContinuation: CheckedContinuation<HKWorkout?, Never>?
    private var hasRequestedAuthorization = false
    private var isFinishing = false
    /// The workout is being saved. HealthKit's own answer and the deadline
    /// both ask for that, and the second would end a workout already over.
    private var isSaving = false

    public override init() {
        super.init()
    }

    public func start(activity: HeartRateActivity, mirrorToCompanion: Bool = false) async throws {
        guard state.canStart else { return }
        guard HKHealthStore.isHealthDataAvailable() else {
            throw HeartRateSessionError.healthDataUnavailable
        }
        try await requestAuthorizationIfNeeded()

        let configuration = HKWorkoutConfiguration()
        configuration.activityType = activity.healthKitType
        configuration.locationType = activity.locationType

        let session = try HKWorkoutSession(healthStore: healthStore, configuration: configuration)
        let builder = session.associatedWorkoutBuilder()
        builder.dataSource = HKLiveWorkoutDataSource(healthStore: healthStore, workoutConfiguration: configuration)
        session.delegate = self
        builder.delegate = self

        self.session = session
        self.builder = builder
        errorMessage = nil
        currentHeartRate = nil
        currentHeartRateSampleDate = nil
        isFinishing = false
        state = .preparing

        do {
            if mirrorToCompanion {
                try await startMirroring(session)
            }

            session.prepare()
            // Real wall time on purpose (not the injectable engine clock):
            // this waits for HealthKit's sensor warm-up, hardware that only
            // moves at wall speed.
            try await Task.sleep(for: .seconds(3))
            try Task.checkCancellation()

            let startDate = Date()
            session.startActivity(with: startDate)
            try await builder.beginCollection(at: startDate)
            state = .running
        } catch {
            // A mirroring, warm-up, cancellation, or collection failure must
            // not leave the wrapper stuck in `.preparing`. Otherwise a retry
            // silently no-ops while the screen incorrectly says it is live.
            session.end()
            clearWorkoutObjects()
            state = .failed(error.localizedDescription)
            throw error
        }
    }

    public func authorizationRequestStatus() async throws -> HKAuthorizationRequestStatus {
        try await healthStore.statusForAuthorizationRequest(
            toShare: typesToShare,
            read: typesToRead
        )
    }

    public func pause() {
        guard state == .running else { return }
        session?.pause()
    }

    public func resume() {
        guard state == .running else { return }
        session?.resume()
    }

    public func sendRemoteMessage(_ message: HeartRateReading) {
        guard let data = HeartRateReadingCodec.encode(message), let session else { return }
        // One reading that does not arrive is no news: the next one follows,
        // and a phone that stays silent shows as "Waiting for iPhone".
        session.sendToRemoteWorkoutSession(data: data) { _, _ in }
    }

    public func end() async -> HKWorkout? {
        guard state.needsTeardown, let session, let builder else {
            // Nothing running (already `.idle`/`.ended`/`.failed`, or a
            // session was never opened) — a silent no-op, not an error;
            // this is what makes a redundant `.stopBroadcast` relay or a
            // Stop tap after the phone already stopped harmless.
            reset()
            return nil
        }
        guard !isFinishing else {
            return nil
        }
        isFinishing = true
        state = .stopping

        let endDate = Date()
        session.stopActivity(with: endDate)

        return await withCheckedContinuation { continuation in
            finishContinuation = continuation
            Task { @MainActor in
                // Real wall time on purpose: a deadline for HealthKit's
                // own delegate callback, not an engine countdown.
                try? await Task.sleep(for: .seconds(2))
                if self.finishContinuation != nil {
                    await self.finish(builder: builder, session: session, at: endDate)
                }
            }
        }
    }

    private func requestAuthorizationIfNeeded() async throws {
        guard !hasRequestedAuthorization else { return }

        try await healthStore.requestAuthorization(toShare: typesToShare, read: typesToRead)
        hasRequestedAuthorization = true
    }

    private var typesToShare: Set<HKSampleType> {
        [
            HKObjectType.workoutType(),
            HeartRateHealthKit.distanceType,
            HeartRateHealthKit.energyType,
        ]
    }

    private var typesToRead: Set<HKObjectType> {
        [
            HeartRateHealthKit.heartRateType,
            HeartRateHealthKit.distanceType,
            HeartRateHealthKit.energyType,
            HKObjectType.workoutType(),
        ]
    }

    private func startMirroring(_ session: HKWorkoutSession) async throws {
        try await withCheckedThrowingContinuation { continuation in
            session.startMirroringToCompanionDevice { success, error in
                if success {
                    continuation.resume()
                } else {
                    continuation.resume(throwing: error ?? HeartRateSessionError.mirroringUnavailable)
                }
            }
        }
    }

    private func update(from statistics: HKStatistics?) {
        guard let quantity = statistics?.mostRecentQuantity() else { return }
        currentHeartRate = quantity.doubleValue(for: HeartRateHealthKit.bpmUnit)
        currentHeartRateSampleDate = statistics?.mostRecentQuantityDateInterval()?.end
    }

    private func finish(builder: HKLiveWorkoutBuilder, session: HKWorkoutSession, at endDate: Date) async {
        guard isFinishing, !isSaving else { return }
        isSaving = true
        do {
            try await builder.endCollection(at: endDate)
            let workout = try await builder.finishWorkout()
            session.end()
            state = .ended
            clearWorkoutObjects()
            finishContinuation?.resume(returning: workout)
            finishContinuation = nil
        } catch {
            // Nothing is lost when it was over already: the phone keeps the
            // workout, and this Watch only its heart rate.
            if session.state != .ended { errorMessage = error.localizedDescription }
            session.end()
            clearWorkoutObjects()
            state = .failed(error.localizedDescription)
            finishContinuation?.resume(returning: nil)
            finishContinuation = nil
        }
    }

    private func reset() {
        currentHeartRate = nil
        currentHeartRateSampleDate = nil
        state = .idle
        clearWorkoutObjects()
    }

    private func clearWorkoutObjects() {
        session = nil
        builder = nil
        isFinishing = false
        isSaving = false
    }
}

extension HeartRateSession: HKWorkoutSessionDelegate {
    public nonisolated func workoutSession(
        _ workoutSession: HKWorkoutSession,
        didChangeTo toState: HKWorkoutSessionState,
        from fromState: HKWorkoutSessionState,
        date: Date
    ) {
        guard toState == .stopped else { return }
        Task { @MainActor in
            guard let builder = self.builder, self.finishContinuation != nil, self.isFinishing else { return }
            await self.finish(builder: builder, session: workoutSession, at: date)
        }
    }

    public nonisolated func workoutSession(_ workoutSession: HKWorkoutSession, didFailWithError error: Error) {
        let failed = ObjectIdentifier(workoutSession)
        Task { @MainActor in
            // A session that is ending or over has nothing left to fail:
            // the phone and the Stop button may both have ended it. Its late
            // error must not reach the next session either.
            guard !self.isFinishing, self.session.map(ObjectIdentifier.init) == failed else { return }
            self.errorMessage = error.localizedDescription
            self.state = .failed(error.localizedDescription)
        }
    }

    /// The phone sends a `.stopBroadcast` `WatchControlMessage` here when
    /// its own session ends or is discarded. Ignores anything that
    /// doesn't decode as that exact command (a stray/garbled frame
    /// shouldn't stop a live broadcast).
    public nonisolated func workoutSession(
        _ workoutSession: HKWorkoutSession,
        didReceiveDataFromRemoteWorkoutSession data: [Data]
    ) {
        guard data.compactMap(WatchControlMessageCodec.decode).contains(where: { $0.command == .stopBroadcast }) else { return }
        Task { @MainActor in
            self.onRemoteStopRequested?()
        }
    }
}

extension HeartRateSession: HKLiveWorkoutBuilderDelegate {
    public nonisolated func workoutBuilderDidCollectEvent(_ workoutBuilder: HKLiveWorkoutBuilder) {}

    public nonisolated func workoutBuilder(
        _ workoutBuilder: HKLiveWorkoutBuilder,
        didCollectDataOf collectedTypes: Set<HKSampleType>
    ) {
        guard collectedTypes.contains(HeartRateHealthKit.heartRateType) else { return }
        Task { @MainActor in
            self.update(from: workoutBuilder.statistics(for: HeartRateHealthKit.heartRateType))
        }
    }
}

public enum HeartRateSessionError: LocalizedError {
    case healthDataUnavailable
    case mirroringUnavailable

    public var errorDescription: String? {
        switch self {
        case .healthDataUnavailable:
            "Health data is not available on this device."
        case .mirroringUnavailable:
            "Workout mirroring is not available."
        }
    }
}
#endif
