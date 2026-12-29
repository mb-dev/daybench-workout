import Foundation

/// One heart-rate broadcast from the watch to the phone. The watch is a
/// pure HR broadcaster now — it has no session state to mirror
/// (no phases, resistance, cadence, or completion payload to hand off):
/// the phone owns every session start-to-finish and only ever needs a
/// live bpm feed for whatever timed exercise it's currently walking.
/// `sessionID` lets the phone notice the watch started a new broadcast
/// (e.g. after being relaunched) without needing any richer handshake.
public struct HeartRateReading: Codable, Equatable, Sendable {
    public var sessionID: String
    public var heartRate: Double?
    /// Timestamp of the underlying HealthKit heart-rate sample. This is not
    /// the transport timestamp: retransmitting an old BPM must not make it
    /// appear fresh.
    public var sampleTimestamp: Date?
    public var isSessionActive: Bool
    public var timestamp: Date

    public init(
        sessionID: String,
        heartRate: Double?,
        sampleTimestamp: Date? = nil,
        isSessionActive: Bool,
        timestamp: Date = .now
    ) {
        self.sessionID = sessionID
        self.heartRate = heartRate
        self.sampleTimestamp = sampleTimestamp
        self.isSessionActive = isSessionActive
        self.timestamp = timestamp
    }
}

public enum HeartRateFreshness: String, Codable, Equatable, Sendable {
    case acquiring
    case recent
    case delayed
    case unavailable
}

public struct HeartRateFreshnessPolicy: Equatable, Sendable {
    public var delayedAfter: TimeInterval
    public var unavailableAfter: TimeInterval

    /// Age is measured from the sensor sample's own time. The watch's live
    /// workout builder delivers heart rate only every few seconds, so a
    /// healthy link routinely shows samples 5-10 s old; "delayed" starts
    /// well past that, at 15 s.
    public init(delayedAfter: TimeInterval = 15, unavailableAfter: TimeInterval = 30) {
        self.delayedAfter = delayedAfter
        self.unavailableAfter = unavailableAfter
    }

    public func freshness(sampleTimestamp: Date?, sessionStartedAt: Date, now: Date) -> HeartRateFreshness {
        guard let sampleTimestamp else {
            return now.timeIntervalSince(sessionStartedAt) < unavailableAfter ? .acquiring : .unavailable
        }
        let age = max(0, now.timeIntervalSince(sampleTimestamp))
        if age >= unavailableAfter { return .unavailable }
        if age >= delayedAfter { return .delayed }
        return .recent
    }

    public func ageSeconds(sampleTimestamp: Date?, now: Date) -> Int? {
        sampleTimestamp.map { max(0, Int(now.timeIntervalSince($0))) }
    }

    public func recordableValue(_ bpm: Double?, freshness: HeartRateFreshness) -> Double? {
        freshness == .recent ? bpm : nil
    }

    public func displayableValue(_ bpm: Double?, freshness: HeartRateFreshness) -> Double? {
        switch freshness {
        case .recent, .delayed: bpm
        case .acquiring, .unavailable: nil
        }
    }
}

public enum HeartRateReadingCodec {
    public static func encode(_ message: HeartRateReading) -> Data? {
        try? JSONEncoder().encode(message)
    }

    public static func decode(_ data: Data) -> HeartRateReading? {
        try? JSONDecoder().decode(HeartRateReading.self, from: data)
    }
}
