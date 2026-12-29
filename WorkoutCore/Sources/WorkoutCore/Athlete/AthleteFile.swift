import Foundation

/// Who trains on what (`athlete.json` on the athlete's computer): the
/// programs and when each starts, the unit, and the usual gym.
public struct AthleteFile: Codable, Equatable, Sendable {
    public static let kind = "athlete"
    public static let currentSchemaVersion = 1

    /// One program and the day it starts. The latest start that has come is
    /// the active program; a later one is what comes next.
    public struct Entry: Codable, Equatable, Sendable {
        public var program: String
        /// A calendar day, "2026-03-02", in the athlete's own time zone.
        public var startDate: String

        public init(program: String, startDate: String) {
            self.program = program
            self.startDate = startDate
        }

        var key: String { "\(program)@\(startDate)" }

        public func start(calendar: Calendar = .current) -> Date? {
            let parts = startDate.split(separator: "-").compactMap { Int($0) }
            guard parts.count == 3,
                  let date = calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2])),
                  calendar.component(.day, from: date) == parts[2] else { return nil }
            return date
        }

        public static func dayText(_ date: Date, calendar: Calendar = .current) -> String {
            let parts = calendar.dateComponents([.year, .month, .day], from: date)
            return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
        }
    }

    public var schemaVersion: Int
    public var kind: String
    /// ISO-8601. The latest edit wins between the phone and the computer.
    public var updatedAt: String?
    public var units: WeightUnit?
    public var usualGym: String?
    public var programs: [Entry]

    public init(updatedAt: String? = nil, units: WeightUnit? = nil, usualGym: String? = nil, programs: [Entry] = []) {
        self.schemaVersion = Self.currentSchemaVersion
        self.kind = Self.kind
        self.updatedAt = updatedAt
        self.units = units
        self.usualGym = usualGym
        self.programs = programs
    }

    enum CodingKeys: String, CodingKey {
        case schemaVersion = "schema_version"
        case kind, updatedAt, units, usualGym, programs
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try values.decode(Int.self, forKey: .schemaVersion)
        kind = try values.decode(String.self, forKey: .kind)
        updatedAt = try values.decodeIfPresent(String.self, forKey: .updatedAt)
        units = try values.decodeIfPresent(WeightUnit.self, forKey: .units)
        usualGym = try values.decodeIfPresent(String.self, forKey: .usualGym)
        programs = try values.decodeIfPresent([Entry].self, forKey: .programs) ?? []
    }

    public var edited: Date { EditStamp.date(updatedAt) }
}

/// The `updatedAt` both sides compare.
public enum EditStamp {
    public static func text(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.string(from: date)
    }

    /// No stamp counts as oldest.
    public static func date(_ text: String?) -> Date {
        guard let text else { return .distantPast }
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = formatter.date(from: text) { return date }
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.date(from: text) ?? .distantPast
    }
}
