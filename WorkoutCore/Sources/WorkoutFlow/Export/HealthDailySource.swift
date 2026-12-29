import Foundation

/// Why Health could not be read. Every case means "try again later" and
/// never "no data": a summary is only ever made from queries that all
/// answered.
public enum HealthDailyReadError: Error, Equatable {
    case locked
    case failed(String)
}

/// What happened to one metric's samples since an anchor.
public struct HealthDailyChanges: Sendable {
    public var anchor: Data
    /// When the added samples start and end. An edit in Health is a
    /// deletion plus an addition.
    public var added: [DateInterval]
    /// Health names a deleted sample only by an id, never by its date.
    public var hasDeletions: Bool

    public init(anchor: Data, added: [DateInterval], hasDeletions: Bool) {
        self.anchor = anchor
        self.added = added
        self.hasDeletions = hasDeletions
    }
}

/// The Apple Health seam. The app's implementation is the only code that
/// touches HealthKit; everything decided from its answers is tested here.
public protocol HealthDailySource: Sendable {
    /// Whether iOS still has a read-access question to put to the athlete.
    func needsToAsk() async throws -> Bool
    func ask() async throws

    /// For metrics the athlete shared only from some date on ("Past 30 Days
    /// and Future Data"), that date. iOS says this, unlike a refusal.
    func sharedFrom() async throws -> [HealthDailyMetric: Date]

    /// A marker for "everything up to now", without reading the samples.
    func currentAnchor(of metric: HealthDailyMetric) async throws -> Data
    func changes(of metric: HealthDailyMetric, since anchor: Data) async throws -> HealthDailyChanges
    func earliestSample(of metric: HealthDailyMetric) async throws -> Date?

    /// Health's own total or average per day, keyed by each day's first
    /// moment, for whole days in `interval`. Days without data are absent.
    func dailyValues(of metric: HealthDailyMetric, in interval: DateInterval, calendar: Calendar) async throws -> [Date: Double]
    /// Asleep stretches that overlap `interval`, from every source.
    func asleepIntervals(in interval: DateInterval) async throws -> [DateInterval]
}
