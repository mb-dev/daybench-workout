import Foundation
import WorkoutCore

/// A cardio log as the planner reads it: totals and derived summaries, not
/// the per-second readings (a one-hour ride is thousands of rows and the
/// planner only needs the shape of the effort). Used both nested inside a
/// `SessionExport` and as the standalone `cardio` document.
public struct CardioLogExport: Codable, Equatable, Sendable {
    public var schemaVersion: Int
    public var id: String
    public var date: Date
    public var planID: String
    public var workoutName: String
    public var totalDurationSeconds: Int
    public var pausedDurationSeconds: Int
    public var mainPhaseDurationSeconds: Int
    public var conditioningDurationSeconds: Int
    public var averageHeartRate: Double?
    public var peakHeartRate: Double?
    public var activityKind: String
    public var distanceMeters: Double?
    public var activeEnergyKilocalories: Double?
    public var source: String
    public var externalIdentifier: String?
    public var note: String?
    public var averageWattage: Double?
    public var peakWattage: Int?
    public var averageResistance: Double?
    /// Mean watts while heart rate was near 130 bpm — the efficiency
    /// measure the Sunday-ride progression rule reads. `nil` without data.
    public var wattsAtHeartRate130: Double?
    /// Seconds spent in each heart-rate zone, zone 1 first.
    public var zoneSeconds: [Int]

    public init(_ log: CardioSessionLog) {
        schemaVersion = ExportCoding.schemaVersion
        id = log.id
        date = log.date
        planID = log.planID
        workoutName = log.workoutName
        totalDurationSeconds = log.totalDurationSeconds
        pausedDurationSeconds = log.pausedDurationSeconds
        mainPhaseDurationSeconds = log.mainPhaseDurationSeconds
        conditioningDurationSeconds = log.conditioningDurationSeconds
        averageHeartRate = log.averageHeartRate
        peakHeartRate = log.peakHeartRate
        activityKind = log.activityKindRawValue
        distanceMeters = log.distanceMeters
        activeEnergyKilocalories = log.activeEnergyKilocalories
        source = log.sourceRawValue
        externalIdentifier = log.externalIdentifier
        note = log.note
        averageWattage = log.averageWattage
        peakWattage = log.peakWattage
        averageResistance = log.averageResistance
        wattsAtHeartRate130 = log.wattsAtHeartRate(130)
        zoneSeconds = log.latestZoneDurations.map { max(Int($0.rounded()), 0) }
    }
}

/// A body-weight reading as its own document.
public struct BodyWeightExport: Codable, Equatable, Sendable {
    public var schemaVersion: Int
    public var id: String
    public var date: Date
    public var weight: LoggedWeight
    public var note: String?
    public var source: String

    public init(_ entry: BodyWeightEntry) {
        schemaVersion = ExportCoding.schemaVersion
        id = entry.id
        date = entry.date
        weight = entry.weight
        note = entry.note
        source = entry.sourceRawValue
    }
}
