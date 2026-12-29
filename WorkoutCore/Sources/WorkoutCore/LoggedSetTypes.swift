import Foundation

/// Which side a per-side pass ran on.
public enum ExerciseSide: String, Codable, CaseIterable, Sendable {
    case left
    case right

    public var label: String {
        switch self {
        case .left: "L"
        case .right: "R"
        }
    }

    public var displayName: String {
        switch self {
        case .left: "Left"
        case .right: "Right"
        }
    }
}

/// Hand orientation for movements where grip is a technique variant, not
/// a separate progression identity (for example pull-ups and chin-ups).
public enum ExerciseGrip: String, Codable, CaseIterable, Sendable, Equatable {
    case pronated
    case neutral
    case supinated

    public var displayName: String {
        switch self {
        case .pronated: "Pronated"
        case .neutral: "Neutral"
        case .supinated: "Supinated"
        }
    }
}

/// A weight value plus the unit it was entered in — carries its own unit
/// so conversions are explicit at the point of use instead of assuming a
/// global unit.
public struct LoggedWeight: Codable, Equatable, Hashable, Sendable {
    public var value: Double
    public var unit: WeightUnit

    public init(value: Double, unit: WeightUnit) {
        self.value = value
        self.unit = unit
    }

    public func value(in targetUnit: WeightUnit) -> Double {
        switch (unit, targetUnit) {
        case (.kg, .kg), (.lbs, .lbs):
            return value
        case (.kg, .lbs):
            return value * 2.20462
        case (.lbs, .kg):
            return value / 2.20462
        }
    }

    public func display(decimals: Int = 1) -> String {
        "\(Format.compact(value, decimals: decimals)) \(unit.label)"
    }

    /// As it was lifted in `exercise`: "30 lb each" for a pair of dumbbells.
    public func display(for exercise: Exercise?, decimals: Int = 1) -> String {
        "\(Format.compact(value, decimals: decimals)) \(unit.label(for: exercise))"
    }

    public func display(in targetUnit: WeightUnit, decimals: Int = 1) -> String {
        LoggedWeight(value: value(in: targetUnit), unit: targetUnit).display(decimals: decimals)
    }
}

public enum LoggedSetFieldKind: String, Codable, Sendable {
    case weight
    case number
    case text
}

public struct LoggedSetField: Codable, Equatable, Identifiable, Sendable {
    public static let totalLoadID = "total-load"
    public static let ironLoadID = "iron-load"
    public static let airLoadID = "air-load"
    public static let bandLoadID = "band-load"
    public static let assistanceLoadID = "assistance-load"
    public static let repsID = "reps"
    /// A rest-pause event's first mini-set (total lives in `reps`).
    public static let firstSetRepsID = "first-set-reps"
    public static let gripID = "grip"
    public static let progressionOptionID = "progression-option"

    public var id: String
    public var label: String
    public var kind: LoggedSetFieldKind
    public var numberValue: Double?
    public var weightValue: LoggedWeight?
    public var textValue: String?
    public var contributesToTotalLoad: Bool

    public init(
        id: String,
        label: String,
        kind: LoggedSetFieldKind,
        numberValue: Double? = nil,
        weightValue: LoggedWeight? = nil,
        textValue: String? = nil,
        contributesToTotalLoad: Bool
    ) {
        self.id = id
        self.label = label
        self.kind = kind
        self.numberValue = numberValue
        self.weightValue = weightValue
        self.textValue = textValue
        self.contributesToTotalLoad = contributesToTotalLoad
    }

    public static func weight(id: String, label: String, value: Double, unit: WeightUnit, contributesToTotalLoad: Bool = true) -> LoggedSetField {
        LoggedSetField(
            id: id,
            label: label,
            kind: .weight,
            numberValue: nil,
            weightValue: LoggedWeight(value: value, unit: unit),
            textValue: nil,
            contributesToTotalLoad: contributesToTotalLoad
        )
    }

    public static func number(id: String, label: String, value: Double) -> LoggedSetField {
        LoggedSetField(
            id: id,
            label: label,
            kind: .number,
            numberValue: value,
            weightValue: nil,
            textValue: nil,
            contributesToTotalLoad: false
        )
    }

    public static func text(id: String, label: String, value: String) -> LoggedSetField {
        LoggedSetField(
            id: id,
            label: label,
            kind: .text,
            numberValue: nil,
            weightValue: nil,
            textValue: value,
            contributesToTotalLoad: false
        )
    }
}
