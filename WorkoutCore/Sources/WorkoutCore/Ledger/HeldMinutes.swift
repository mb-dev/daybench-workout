import Foundation

/// Seconds held per region for one Monday-first week (rule 18).
public struct WeeklyHold: Sendable, Equatable {
    public let weekStart: Date
    public let secondsByRegion: [String: Int]

    public func minutes(region: String) -> Double {
        Double(secondsByRegion[region] ?? 0) / 60
    }
}

public extension ExposureLedger {
    /// Measured hold seconds per region in the Monday-first week
    /// containing `date`, counted per muscle: a one-sided hold doses one
    /// side only, so left and right are averaged rather than added (2 min
    /// left + 2 min right is 2 min, the same as a 2-minute hold that works
    /// both sides at once). The weekly targets are minutes per muscle.
    /// Sets with no region or no measurement are ignored; every session
    /// counts, plan or not, since this is dose and not a slot exposure.
    /// Bucketed by each set's own date.
    func heldSeconds(inWeekOf date: Date) -> [String: Int] {
        heldSeconds(from: date, through: date).first?.secondsByRegion ?? [:]
    }

    /// One entry per Monday-first week from the week of `from` through the
    /// week of `through`, empty weeks included, oldest first.
    func heldSeconds(from: Date, through: Date) -> [WeeklyHold] {
        let first = weekStart(containing: min(from, through))
        let last = weekStart(containing: max(from, through))
        var buckets: [Date: [String: Int]] = [:]
        var cursor = first
        var starts: [Date] = []
        while cursor <= last {
            starts.append(cursor)
            buckets[cursor] = [:]
            guard let next = calendar.date(byAdding: .weekOfYear, value: 1, to: cursor), next > cursor else { break }
            cursor = next
        }
        for session in loggedSessions {
            for set in session.sets {
                guard let region = set.regionID, let seconds = set.heldSeconds else { continue }
                let start = weekStart(containing: set.date)
                guard buckets[start] != nil else { continue }
                // Half-seconds, so a one-sided second counts half.
                buckets[start, default: [:]][region, default: 0] += set.side == nil ? seconds * 2 : seconds
            }
        }
        return starts.map { WeeklyHold(weekStart: $0, secondsByRegion: (buckets[$0] ?? [:]).mapValues { $0 / 2 }) }
    }
}
