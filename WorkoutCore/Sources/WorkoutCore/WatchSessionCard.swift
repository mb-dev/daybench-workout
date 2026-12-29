import Foundation

/// What the Watch shows about the sets in front of the athlete: a display-only
/// card the phone derives from its own session rows and sends over
/// WatchConnectivity. The Watch never logs, confirms, or keeps session state;
/// an empty card (`heading == ""`, no lines) means "clear".
public struct WatchSessionCard: Codable, Equatable, Sendable {
    public struct Line: Codable, Equatable, Sendable, Identifiable {
        /// The row's item ID.
        public var id: String
        public var name: String
        public var variation: String?
        /// "125 lbs × 8"; nil when nothing is known.
        public var target: String?
        /// "3 × 8–10 reps".
        public var scheme: String?
        /// "35 + 5 per side"; "bar only" for an empty bar.
        public var plates: String?
        /// "Last: 125 lbs × 8".
        public var last: String?
        public var isDone: Bool

        public init(
            id: String,
            name: String,
            variation: String? = nil,
            target: String? = nil,
            scheme: String? = nil,
            plates: String? = nil,
            last: String? = nil,
            isDone: Bool = false
        ) {
            self.id = id
            self.name = name
            self.variation = variation
            self.target = target
            self.scheme = scheme
            self.plates = plates
            self.last = last
            self.isDone = isDone
        }
    }

    public var sessionID: String?
    public var heading: String
    public var countdownEndsAt: Date?
    public var lines: [Line]

    public init(
        sessionID: String? = nil,
        heading: String,
        countdownEndsAt: Date? = nil,
        lines: [Line]
    ) {
        self.sessionID = sessionID
        self.heading = heading
        self.countdownEndsAt = countdownEndsAt
        self.lines = lines
    }

    /// The "clear" card.
    public static func empty(sessionID: String? = nil) -> WatchSessionCard {
        WatchSessionCard(sessionID: sessionID, heading: "", countdownEndsAt: nil, lines: [])
    }

    public var isEmpty: Bool { heading.isEmpty && lines.isEmpty }
}

public enum WatchSessionCardCodec {
    public static func encode(_ card: WatchSessionCard) -> Data? {
        try? JSONEncoder().encode(card)
    }

    public static func decode(_ data: Data) -> WatchSessionCard? {
        try? JSONDecoder().decode(WatchSessionCard.self, from: data)
    }
}
