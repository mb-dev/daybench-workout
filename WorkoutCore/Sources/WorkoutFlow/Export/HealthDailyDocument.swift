import Foundation

/// The Apple Health fields a daily summary carries; the raw value is the
/// JSON key. Nothing else is read for a summary.
public enum HealthDailyMetric: String, CaseIterable, Sendable {
    case sleep, restingHeartRate, heartRateVariability, steps, exerciseMinutes, activeEnergy, vo2Max, bodyWeight
}

/// What Health holds per calendar day ("2026-11-03"). A day that is not a
/// key has no data, which is never the same as zero.
public struct HealthDailyReadings: Equatable, Sendable {
    public var sleep: [String: HealthDailySleep]
    public var values: [HealthDailyMetric: [String: Double]]

    public init(sleep: [String: HealthDailySleep] = [:], values: [HealthDailyMetric: [String: Double]] = [:]) {
        self.sleep = sleep
        self.values = values
    }

    var firstDay: String? {
        (Array(sleep.keys) + values.values.flatMap(\.keys)).min()
    }
}

/// One month's file, `daily/2026-11.json`. This file is the whole format:
/// field names, units, rounding, and what a missing value looks like. The
/// receiver's side of it is `health_daily_problem` in
/// `scripts/progress/server.py`.
///
/// It carries no "made at" time, so unchanged data gives identical bytes.
public struct HealthDailyDocument: Encodable {
    static let schemaVersion = 1
    static let kind = "health-daily"
    static let units: [String: String] = [
        "restingHeartRate": "count/min", "heartRateVariability": "ms", "steps": "count",
        "exerciseMinutes": "min", "activeEnergy": "kcal", "vo2Max": "mL/kg/min", "bodyWeight": "kg",
    ]

    let id: String
    let days: [Day]

    /// `days` are the dates to list; `today` is the one still in progress.
    init(month: String, days: [String], today: String, readings: HealthDailyReadings, timeZone: TimeZone) {
        id = month
        self.days = days.map { Day(date: $0, partial: $0 == today, readings: readings, timeZone: timeZone) }
    }

    func encoded() throws -> Data {
        try ExportCoding.encode(self)
    }

    private enum CodingKeys: String, CodingKey {
        case schemaVersion, kind, id, units, days
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(Self.schemaVersion, forKey: .schemaVersion)
        try container.encode(Self.kind, forKey: .kind)
        try container.encode(id, forKey: .id)
        try container.encode(Self.units, forKey: .units)
        try container.encode(days, forKey: .days)
    }

    struct Day: Encodable {
        let date: String
        let partial: Bool
        let readings: HealthDailyReadings
        let timeZone: TimeZone

        private enum CodingKeys: String, CodingKey {
            case date, timeZone, partial
            case sleep, restingHeartRate, heartRateVariability, steps, exerciseMinutes, activeEnergy, vo2Max, bodyWeight
        }

        private enum SleepKeys: String, CodingKey {
            case asleepMinutes, bedtime, wakeTime
        }

        /// Every key is written on every day, `null` when there is no data.
        func encode(to encoder: any Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)
            try container.encode(date, forKey: .date)
            try container.encode(timeZone.identifier, forKey: .timeZone)
            try container.encode(partial, forKey: .partial)

            // Always an object; without sleep its three values are null.
            let slept = readings.sleep[date]
            var sleep = container.nestedContainer(keyedBy: SleepKeys.self, forKey: .sleep)
            try sleep.encode(slept?.asleepMinutes, forKey: .asleepMinutes)
            try sleep.encode(slept.map { localTime($0.bedtime) }, forKey: .bedtime)
            try sleep.encode(slept.map { localTime($0.wakeTime) }, forKey: .wakeTime)

            try container.encode(rounded(.restingHeartRate, 1), forKey: .restingHeartRate)
            try container.encode(rounded(.heartRateVariability, 1), forKey: .heartRateVariability)
            try container.encode(rounded(.steps, 0).map { Int($0) }, forKey: .steps)
            try container.encode(rounded(.exerciseMinutes, 0).map { Int($0) }, forKey: .exerciseMinutes)
            try container.encode(rounded(.activeEnergy, 1), forKey: .activeEnergy)
            try container.encode(rounded(.vo2Max, 1), forKey: .vo2Max)
            try container.encode(rounded(.bodyWeight, 2), forKey: .bodyWeight)
        }

        /// A positive amount too small for the format becomes its smallest
        /// step, because a zero must mean Health itself holds a zero.
        private func rounded(_ metric: HealthDailyMetric, _ places: Int) -> Double? {
            guard let value = readings.values[metric]?[date] else { return nil }
            let scale = pow(10, Double(places))
            let steps = (value * scale).rounded()
            return (steps == 0 && value > 0 ? 1 : steps) / scale
        }

        /// ISO-8601 with that moment's own offset, so a night across a
        /// clock change shows both offsets.
        private func localTime(_ date: Date) -> String {
            date.formatted(Date.ISO8601FormatStyle(timeZoneSeparator: .colon, timeZone: timeZone)
                .year().month().day().dateSeparator(.dash)
                .time(includingFractionalSeconds: false).timeSeparator(.colon)
                .timeZone(separator: .colon))
        }
    }
}
