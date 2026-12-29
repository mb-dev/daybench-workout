import Foundation

/// A compact, timestamped haptic program sent from the phone to Watch.
/// WatchConnectivity latency therefore shifts neither the final count-in nor
/// the completion cue: the Watch schedules against these absolute dates.
public struct WatchHapticSchedule: Codable, Equatable, Sendable {
    public enum Cue: String, Codable, Sendable {
        case phase
        case countdown
        case sideSwitch
        case completion
    }

    public struct Event: Codable, Equatable, Sendable {
        public var date: Date
        public var cue: Cue

        public init(date: Date, cue: Cue) {
            self.date = date
            self.cue = cue
        }
    }

    public var sessionID: String?
    public var generation: String
    public var events: [Event]

    public init(sessionID: String?, generation: String, events: [Event]) {
        self.sessionID = sessionID
        self.generation = generation
        self.events = events.sorted { $0.date < $1.date }
    }
}

public enum WatchHapticScheduleCodec {
    public static func encode(_ schedule: WatchHapticSchedule) -> Data? {
        try? JSONEncoder().encode(schedule)
    }

    public static func decode(_ data: Data) -> WatchHapticSchedule? {
        try? JSONDecoder().decode(WatchHapticSchedule.self, from: data)
    }
}
