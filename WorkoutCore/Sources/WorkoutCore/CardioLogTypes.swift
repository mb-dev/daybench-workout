import Foundation

public struct CardioMetricReading: Codable, Equatable, Sendable {
    public var elapsedSeconds: Int
    public var phaseID: String?
    public var phaseName: String?
    public var resistance: Int
    public var cadence: Int
    public var wattage: Int
    public var heartRate: Double?
    public var heartRateZoneIndex: Int?

    public init(
        elapsedSeconds: Int,
        phaseID: String?,
        phaseName: String?,
        resistance: Int,
        cadence: Int,
        wattage: Int,
        heartRate: Double?,
        heartRateZoneIndex: Int?
    ) {
        self.elapsedSeconds = elapsedSeconds
        self.phaseID = phaseID
        self.phaseName = phaseName
        self.resistance = resistance
        self.cadence = cadence
        self.wattage = wattage
        self.heartRate = heartRate
        self.heartRateZoneIndex = heartRateZoneIndex
    }
}

public struct HeartRateSample: Codable, Equatable, Sendable {
    public var elapsedSeconds: Int
    public var bpm: Double

    public init(elapsedSeconds: Int, bpm: Double) {
        self.elapsedSeconds = elapsedSeconds
        self.bpm = bpm
    }
}

public struct HeartRateZoneSample: Codable, Equatable, Sendable {
    public var elapsedSeconds: Int
    public var zoneCount: Int
    public var currentZoneIndex: Int?
    public var durations: [TimeInterval]

    public init(elapsedSeconds: Int, zoneCount: Int, currentZoneIndex: Int?, durations: [TimeInterval]) {
        self.elapsedSeconds = elapsedSeconds
        self.zoneCount = zoneCount
        self.currentZoneIndex = currentZoneIndex
        self.durations = durations
    }
}

public struct CardioSessionEvent: Codable, Equatable, Sendable {
    public enum Kind: String, Codable, Sendable {
        case started
        case paused
        case resumed
        case phaseChanged
        case finished
    }

    public var elapsedSeconds: Int
    public var kind: Kind
    public var phaseID: String?
    public var note: String?

    public init(elapsedSeconds: Int, kind: Kind, phaseID: String?, note: String?) {
        self.elapsedSeconds = elapsedSeconds
        self.kind = kind
        self.phaseID = phaseID
        self.note = note
    }
}

public enum CardioActivityKind: String, Codable, CaseIterable, Sendable {
    case cycling = "Cycling"
    case running = "Running"
    case stairClimbing = "Stair Climbing"
    case other = "Cardio"

    public var systemImage: String {
        switch self {
        case .cycling: "bicycle"
        case .running: "figure.run"
        case .stairClimbing: "figure.stairs"
        case .other: "heart.circle"
        }
    }
}

/// Every `CardioSessionLog` comes from a real session the app actually
/// ran or a completed workout read from Apple Health. Metadata remains
/// editable, but the fixed schedule never creates history rows.
public enum CardioLogSource: String, Codable, CaseIterable, Sendable {
    case iphone = "iPhone"
    case watch = "Apple Watch"
    case healthKit = "Apple Health"
}
