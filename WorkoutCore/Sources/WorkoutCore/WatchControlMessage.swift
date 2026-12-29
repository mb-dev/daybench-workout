import Foundation

/// a control signal from the PHONE back
/// to the WATCH, riding the same mirrored `HKWorkoutSession`'s data
/// channel `HeartRateReading` already uses in the other direction —
/// `sendToRemoteWorkoutSession`/`didReceiveDataFromRemoteWorkoutSession`
/// work symmetrically in both directions once a session is mirrored, the
/// watch just never had anything to say back before now. The phone owns
/// every session's start/stop; this is how ending or discarding the
/// PHONE session also stops a watch broadcast the phone auto-launched,
/// without the athlete reaching for the watch (the watch's own Start/Stop
/// button remains a manual fallback either way).
public struct WatchControlMessage: Codable, Equatable, Sendable {
    public enum Command: String, Codable, Sendable {
        case stopBroadcast
    }

    public var command: Command

    public init(command: Command) {
        self.command = command
    }
}

public enum WatchControlMessageCodec {
    public static func encode(_ message: WatchControlMessage) -> Data? {
        try? JSONEncoder().encode(message)
    }

    public static func decode(_ data: Data) -> WatchControlMessage? {
        try? JSONDecoder().decode(WatchControlMessage.self, from: data)
    }
}
