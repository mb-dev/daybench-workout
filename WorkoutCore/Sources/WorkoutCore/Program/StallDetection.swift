import Foundation

/// One session's worth of progress at a station — `progressScore` is
/// whatever `LoggedSetScoring.estimated1RM`/`estimatedProgress1RM`
/// produced for that exposure, so "more reps at the same load" already
/// reads as a higher score (the Epley formula both are built on
/// increases with reps at a fixed load) without `StallDetection` having
/// to know about load/reps at all.
public struct SlotExposure: Equatable, Sendable {
    public var date: Date
    public var progressScore: Double

    public init(date: Date, progressScore: Double) {
        self.date = date
        self.progressScore = progressScore
    }
}

/// Proposal §6's early-rotate trigger: "two consecutive sessions without
/// a logbook beat -> rotate now" — a station that isn't producing new
/// numbers is a signal to rotate to the next variant early rather than
/// waiting out the scheduled cadence.
public enum StallDetection {
    /// True when the two most recent (chronologically) exposures each
    /// failed to beat the best score of every exposure strictly before
    /// them. "Beat" means strictly greater — a tie doesn't count as
    /// progress. Needs at least 3 exposures (two to test, at least one
    /// to set a bar) to have an opinion; fewer always reads as not
    /// stalled, since there's no logbook yet to fail to beat.
    public static func isStalled(_ exposures: [SlotExposure]) -> Bool {
        let sorted = exposures.sorted { $0.date < $1.date }
        guard sorted.count >= 3 else { return false }

        for index in (sorted.count - 2)..<sorted.count {
            let priorBest = sorted[..<index].map(\.progressScore).max() ?? -Double.infinity
            if sorted[index].progressScore > priorBest {
                return false
            }
        }
        return true
    }
}
