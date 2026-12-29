import Foundation

/// A target to hold during a fixed-duration exercise.
public struct ExerciseTarget: Equatable, Sendable, Codable {
    public var heartRateRange: ClosedRange<Int>?
    public var cadenceRange: ClosedRange<Int>?
    /// Power target — schema-reserved for interval formats; display
    /// wiring comes with the interval milestone.
    public var wattsRange: ClosedRange<Int>?

    public init(heartRateRange: ClosedRange<Int>? = nil, cadenceRange: ClosedRange<Int>? = nil, wattsRange: ClosedRange<Int>? = nil) {
        self.heartRateRange = heartRateRange
        self.cadenceRange = cadenceRange
        self.wattsRange = wattsRange
    }

    public var isEmpty: Bool { heartRateRange == nil && cadenceRange == nil && wattsRange == nil }

    public var summary: String? {
        var parts: [String] = []
        if let heartRateRange {
            parts.append("\(heartRateRange.lowerBound)-\(heartRateRange.upperBound) bpm")
        }
        if let cadenceRange {
            parts.append("\(cadenceRange.lowerBound)-\(cadenceRange.upperBound) rpm")
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}

/// A metric the athlete can record for a fixed-duration exercise.
public enum ExerciseMetric: String, Codable, Sendable, CaseIterable {
    case resistance
    case cadence
    case wattage

    public var displayOrder: Int {
        switch self {
        case .cadence: 0
        case .wattage: 1
        case .resistance: 2
        }
    }

    public var label: String {
        switch self {
        case .resistance: "RES"
        case .cadence: "RPM"
        case .wattage: "W"
        }
    }
}
