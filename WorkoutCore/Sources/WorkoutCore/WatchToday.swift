import Foundation

/// What the Watch shows while no workout runs: today and the next days, as
/// Home on the phone would say them. The Watch keeps the last one it got and
/// shows only the entry of the current day.
public struct WatchToday: Codable, Equatable, Sendable {
    public struct Day: Codable, Equatable, Sendable {
        /// Any moment of the day.
        public var date: Date
        /// "Pull", "Rest day", "Done today: Pull, 16 sets".
        public var title: String
        /// "5 exercises, 16 sets", "Next: Legs, Friday".
        public var detail: String?
        /// The first exercises, for a day with a workout to do.
        public var exercises: [String]
        /// Whether the day's workout can be started.
        public var canStart: Bool

        public init(date: Date, title: String, detail: String? = nil, exercises: [String] = [], canStart: Bool = false) {
            self.date = date
            self.title = title
            self.detail = detail
            self.exercises = exercises
            self.canStart = canStart
        }
    }

    public var days: [Day]

    public init(days: [Day]) { self.days = days }

    public func day(on now: Date, calendar: Calendar = .current) -> Day? {
        days.first { calendar.isDate($0.date, inSameDayAs: now) }
    }
}

public extension WatchToday {
    /// The entry of a day. `done` is what was logged that day, such as
    /// "Pull, 16 sets"; `isOpen` whether its workout is still to be done.
    static func day(
        on date: Date, start: SessionPlan?, isOpen: Bool, done: [String], next: String?
    ) -> Day {
        if !done.isEmpty, !isOpen {
            return Day(date: date, title: "Done today: \(done.joined(separator: "; "))", detail: next)
        }
        guard isOpen, let start else { return Day(date: date, title: "Rest day", detail: next) }
        let names = start.lineupNames
        return Day(
            date: date, title: start.dayTitle, detail: start.sizeText,
            exercises: Array(names.prefix(3)), canStart: true
        )
    }
}

public extension SessionPlan {
    /// "5 exercises, 16 sets".
    var sizeText: String {
        let exercises = lineupNames.count
        let sets = items.filter { item in
            guard item.role == .work, !item.optional else { return false }
            switch item.prescription {
            case .effort, .tempo, .restPause: return true
            case .timed, .rest: return false
            }
        }.count
        return [
            exercises == 0 ? nil : "\(exercises) exercise\(exercises == 1 ? "" : "s")",
            sets == 0 ? nil : "\(sets) set\(sets == 1 ? "" : "s")",
        ].compactMap(\.self).joined(separator: ", ")
    }
}

/// The phone's answer to "Start" on the Watch.
public struct WatchStartAnswer: Codable, Equatable, Sendable {
    public enum Activity: String, Codable, Sendable {
        case strength, mobility, running, stairs, cycling, other
    }

    /// The workout that runs on the phone now.
    public var activity: Activity?
    /// Why none does, for the person to read.
    public var refusal: String?

    public static func running(_ plan: SessionPlan?) -> WatchStartAnswer {
        WatchStartAnswer(activity: Activity(plan))
    }

    public static func refused(_ reason: String) -> WatchStartAnswer {
        WatchStartAnswer(refusal: reason)
    }

    /// The keys of the request and of the answer.
    public static let request = "startTodaysWorkout"
    public static let key = "startAnswer"
}

public extension WatchStartAnswer.Activity {
    init(_ plan: SessionPlan?) {
        switch plan?.category ?? .strength {
        case .strength: self = .strength
        case .mobility: self = .mobility
        case .cardio:
            switch plan?.cardioActivityKind {
            case .running: self = .running
            case .stairClimbing: self = .stairs
            case .cycling: self = .cycling
            case .other, .none: self = .other
            }
        }
    }
}

public enum WatchTodayCodec {
    public static let key = "watchToday"

    public static func encode<Value: Encodable>(_ value: Value) -> Data? { try? JSONEncoder().encode(value) }
    public static func decode<Value: Decodable>(_ type: Value.Type = Value.self, from data: Data?) -> Value? {
        data.flatMap { try? JSONDecoder().decode(type, from: $0) }
    }
}
