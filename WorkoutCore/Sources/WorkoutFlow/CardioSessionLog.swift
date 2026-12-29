import SwiftData
import Foundation
import WorkoutCore

@Model
public class CardioSessionLog {
    @Attribute(.unique) public var id: String = UUID().uuidString
    public var date: Date
    public var planID: String = "standalone-cardio"
    public var workoutName: String
    public var totalDurationSeconds: Int
    public var pausedDurationSeconds: Int
    public var mainPhaseDurationSeconds: Int
    public var averageHeartRate: Double?
    public var activityKindRawValue: String = CardioActivityKind.cycling.rawValue
    public var distanceMeters: Double?
    public var activeEnergyKilocalories: Double?
    public var sourceRawValue: String = CardioLogSource.iphone.rawValue
    public var externalIdentifier: String?
    public var note: String?
    public var readings: [CardioMetricReading] = []
    public var heartRateSamples: [HeartRateSample] = []
    public var zoneSamples: [HeartRateZoneSample] = []
    public var events: [CardioSessionEvent] = []
    public var session: WorkoutSession?

    public init(
        date: Date = .now,
        planID: String,
        workoutName: String,
        totalDurationSeconds: Int = 0,
        pausedDurationSeconds: Int = 0,
        mainPhaseDurationSeconds: Int = 0,
        averageHeartRate: Double? = nil,
        activityKind: CardioActivityKind = .other,
        distanceMeters: Double? = nil,
        activeEnergyKilocalories: Double? = nil,
        source: CardioLogSource = .iphone,
        externalIdentifier: String? = nil,
        note: String? = nil,
        readings: [CardioMetricReading] = [],
        heartRateSamples: [HeartRateSample] = [],
        zoneSamples: [HeartRateZoneSample] = [],
        events: [CardioSessionEvent] = []
    ) {
        self.date = date
        self.planID = planID
        self.workoutName = workoutName
        self.totalDurationSeconds = totalDurationSeconds
        self.pausedDurationSeconds = pausedDurationSeconds
        self.mainPhaseDurationSeconds = mainPhaseDurationSeconds
        self.averageHeartRate = averageHeartRate
        self.activityKindRawValue = activityKind.rawValue
        self.distanceMeters = distanceMeters
        self.activeEnergyKilocalories = activeEnergyKilocalories
        self.sourceRawValue = source.rawValue
        self.externalIdentifier = externalIdentifier
        self.note = note
        self.readings = readings
        self.heartRateSamples = heartRateSamples
        self.zoneSamples = zoneSamples
        self.events = events
    }

    /// The workout's name as screens show it.
    public var displayName: String { SessionPlan.displayName(ofStored: workoutName) }

    public var source: CardioLogSource {
        get { CardioLogSource(rawValue: sourceRawValue) ?? .iphone }
        set { sourceRawValue = newValue.rawValue }
    }

    public var activityKind: CardioActivityKind {
        get { CardioActivityKind(rawValue: activityKindRawValue) ?? .other }
        set { activityKindRawValue = newValue.rawValue }
    }

    public var distanceMiles: Double? {
        get { distanceMeters.map { $0 / 1_609.344 } }
        set { distanceMeters = newValue.map { $0 * 1_609.344 } }
    }

    public var averagePaceSecondsPerMile: Double? {
        guard let distanceMiles, distanceMiles > 0, activeDurationSeconds > 0 else { return nil }
        return Double(activeDurationSeconds) / distanceMiles
    }

    public var activeDurationSeconds: Int {
        max(totalDurationSeconds - pausedDurationSeconds, 0)
    }

    public var conditioningDurationSeconds: Int {
        mainPhaseDurationSeconds > 0 ? mainPhaseDurationSeconds : activeDurationSeconds
    }

    public var latestZoneDurations: [TimeInterval] {
        zoneSamples.max { $0.elapsedSeconds < $1.elapsedSeconds }?.durations ?? []
    }

    public func zoneDurationSeconds(zoneNumber: Int) -> Int {
        let index = zoneNumber - 1
        guard latestZoneDurations.indices.contains(index) else { return 0 }
        return max(Int(latestZoneDurations[index].rounded()), 0)
    }

    public var zoneTwoDurationSeconds: Int {
        zoneDurationSeconds(zoneNumber: 2)
    }

    public var peakHeartRate: Double? {
        let samplePeak = heartRateSamples.map(\.bpm).max()
        let readingPeak = readings.compactMap(\.heartRate).max()
        switch (samplePeak, readingPeak) {
        case let (sample?, reading?):
            return max(sample, reading)
        case let (sample?, nil):
            return sample
        case let (nil, reading?):
            return reading
        case (nil, nil):
            return nil
        }
    }

    public func wattsAtHeartRate(_ targetBPM: Double, tolerance: Double = 5, fallbackTolerance: Double = 12) -> Double? {
        let candidates = readings.compactMap { reading -> (wattage: Int, distance: Double)? in
            guard let heartRate = reading.heartRate, reading.wattage > 0 else { return nil }
            return (reading.wattage, abs(heartRate - targetBPM))
        }
        guard !candidates.isEmpty else { return nil }

        let inBand = candidates.filter { $0.distance <= tolerance }
        if !inBand.isEmpty {
            return inBand.map { Double($0.wattage) }.average
        }

        let nearest = candidates
            .filter { $0.distance <= fallbackTolerance }
            .sorted { $0.distance < $1.distance }
            .prefix(3)
        guard !nearest.isEmpty else { return nil }
        return nearest.map { Double($0.wattage) }.average
    }

    public var peakResistance: Int? { readings.map(\.resistance).max() }
    public var peakWattage: Int? { readings.map(\.wattage).max() }
    public var averageResistance: Double? { readings.map(\.resistance).average }
    public var averageWattage: Double? { readings.map(\.wattage).average }
}
