import Foundation

/// Lightweight control/status channel between the iPhone workout and the
/// Watch broadcaster. HealthKit mirroring remains the live-metric transport;
/// this message travels over WatchConnectivity so permission and liveness can
/// be reported before a mirrored workout session exists.
public struct WatchCompanionMessage: Codable, Equatable, Sendable {
    public enum Kind: String, Codable, Sendable {
        case heartbeat
        case status
        case stop
        /// Sent by the Watch when its screen is idle/failed but a fresh
        /// iPhone heartbeat proves a phone-owned workout is still active.
        /// The iPhone responds by repeating HealthKit's Watch launch handoff.
        case reconnectRequest
    }

    public enum Status: String, Codable, Sendable {
        case starting
        case needsHealthAuthorization
        case connected
        case pausedWaitingForPhone
        case ended
        case failed
    }

    public var kind: Kind
    public var status: Status?
    public var sessionID: String?
    public var timestamp: Date
    public var detail: String?
    /// When the workout began, for the Watch's clock. An app before this
    /// field leaves it out.
    public var workoutStartedAt: Date?

    public init(
        kind: Kind,
        status: Status? = nil,
        sessionID: String? = nil,
        timestamp: Date = .now,
        detail: String? = nil,
        workoutStartedAt: Date? = nil
    ) {
        self.kind = kind
        self.status = status
        self.sessionID = sessionID
        self.timestamp = timestamp
        self.detail = detail
        self.workoutStartedAt = workoutStartedAt
    }
}

public enum WatchCompanionMessageCodec {
    public static func encode(_ message: WatchCompanionMessage) -> Data? {
        try? JSONEncoder().encode(message)
    }

    public static func decode(_ data: Data) -> WatchCompanionMessage? {
        try? JSONDecoder().decode(WatchCompanionMessage.self, from: data)
    }
}

public enum WatchHeartbeatAction: Equatable, Sendable {
    case healthy
    case pause
    case end
}

/// Deterministic watchdog thresholds shared with tests. A transient gap pauses
/// HealthKit collection; a sustained gap proves the owning iPhone workout is no
/// longer supervising the Watch and ends it.
public struct WatchHeartbeatPolicy: Equatable, Sendable {
    public var pauseAfter: TimeInterval
    public var endAfter: TimeInterval

    public init(pauseAfter: TimeInterval = 5 * 60, endAfter: TimeInterval = 30 * 60) {
        precondition(endAfter > pauseAfter, "The terminal watchdog timeout must follow the pause timeout")
        self.pauseAfter = pauseAfter
        self.endAfter = endAfter
    }

    public func action(lastHeartbeatAt: Date, now: Date) -> WatchHeartbeatAction {
        let gap = max(0, now.timeIntervalSince(lastHeartbeatAt))
        if gap >= endAfter { return .end }
        if gap >= pauseAfter { return .pause }
        return .healthy
    }

    /// A stop is honoured only when it was sent after the Watch workout it
    /// would end began. WatchConnectivity keeps the last application
    /// context, so a Watch launched for a new workout can be handed the
    /// previous workout's stop before the new heartbeat arrives; obeying it
    /// ended the workout that had just started.
    public func shouldAcceptStop(timestamp: Date, workoutStartedAt: Date?) -> Bool {
        guard let workoutStartedAt else { return true }
        return timestamp >= workoutStartedAt
    }

    /// Accept only a fresh heartbeat that is newer than the last one observed.
    /// The session ID may legitimately change when a new phone-owned workout
    /// replaces cached WatchConnectivity context from the previous workout.
    public func shouldAcceptHeartbeat(
        timestamp: Date,
        after lastAcceptedAt: Date?,
        now: Date
    ) -> Bool {
        guard action(lastHeartbeatAt: timestamp, now: now) == .healthy else { return false }
        guard let lastAcceptedAt else { return true }
        return timestamp > lastAcceptedAt
    }
}
