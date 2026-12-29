import Foundation

/// Calendar days ("2026-11-03") and months ("2026-11") in the phone's time
/// zone. Both sort correctly as plain strings. Always Gregorian, whatever
/// calendar the phone displays.
struct HealthDailyCalendar: Sendable {
    let calendar: Calendar

    init(timeZone: TimeZone) {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        self.calendar = calendar
    }

    var timeZone: TimeZone { calendar.timeZone }

    func day(of date: Date) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    static func month(ofDay day: String) -> String { String(day.prefix(7)) }

    /// The first moment of a day.
    func start(ofDay day: String) -> Date {
        let parts = day.split(separator: "-").compactMap { Int($0) }
        let noon = calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2], hour: 12)) ?? .distantPast
        return calendar.startOfDay(for: noon)
    }

    func day(_ day: String, adding count: Int) -> String {
        let noon = start(ofDay: day).addingTimeInterval(12 * 3600)
        return self.day(of: calendar.date(byAdding: .day, value: count, to: noon) ?? noon)
    }

    /// Every day from `first` through `last`; empty when they are reversed.
    func days(from first: String, through last: String) -> [String] {
        var days: [String] = []
        var day = first
        while day <= last {
            days.append(day)
            day = self.day(day, adding: 1)
        }
        return days
    }

    func days(inMonth month: String) -> [String] {
        let first = month + "-01"
        let count = calendar.range(of: .day, in: .month, for: start(ofDay: first))?.count ?? 0
        return (1...max(count, 1)).map { String(format: "%@-%02d", month, $0) }
    }

    /// Every month touched by the days `first` through `last`.
    func months(from first: String, through last: String) -> [String] {
        let parts = first.split(separator: "-").compactMap { Int($0) }
        var (year, month) = (parts[0], parts[1])
        var months: [String] = []
        let final = Self.month(ofDay: last)
        while true {
            let id = String(format: "%04d-%02d", year, month)
            guard id <= final else { return months }
            months.append(id)
            (year, month) = month == 12 ? (year + 1, 1) : (year, month + 1)
        }
    }
}
