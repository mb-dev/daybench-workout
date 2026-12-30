import Foundation

/// One ordered technique/leverage step in an exercise's progression.
/// Most options are label-only; an advanced option may reveal a load
/// input (for example a weighted bodyweight variation).
public struct ExerciseProgressionOption: Identifiable, Hashable, Sendable {
    public var id: String
    public var label: String
    public var load: ExerciseLoadInput?

    public init(id: String, label: String, load: ExerciseLoadInput? = nil) {
        self.id = id
        self.label = label
        self.load = load
    }
}

public struct ExerciseLoadInput: Identifiable, Hashable, Sendable, Codable {
    public var id: String
    public var label: String
    public var value: Double
    /// The unit this field names for itself. Without one it follows the
    /// unit in use, also when that changes while the app runs.
    public var namedUnit: WeightUnit?
    public var unit: WeightUnit { namedUnit ?? .current }
    public var contributesToTotalLoad: Bool
    /// Optional load fields represent a real unloaded state. Bodyweight
    /// movements can therefore be logged with neither assistance nor added
    /// weight, and exercises such as back extensions can start unloaded.
    public var isOptional: Bool
    /// The quick-step quantum for this field — what the ±steppers and the
    /// `SlotTargetEngine` double-progression load bump move by. Defaults
    /// mirror `05-field-specimens.html`'s quick-step spec: ±2.5/±5 lb for
    /// a total load (plate & DB-rack quanta), ±5 for assistance, ±1 for
    /// an air-pressure dial (continuous, fine step). The UI reads this
    /// rather than hardcoding a step size — the catalog stays the single
    /// source of truth.
    public var step: Double

    private enum CodingKeys: String, CodingKey {
        case id, label, value, namedUnit = "unit", contributesToTotalLoad, isOptional, step
    }

    public init(
        id: String,
        label: String,
        value: Double = 0,
        unit: WeightUnit? = nil,
        contributesToTotalLoad: Bool = true,
        isOptional: Bool = false,
        step: Double = 2.5
    ) {
        self.id = id
        self.label = label
        self.value = value
        namedUnit = unit
        self.contributesToTotalLoad = contributesToTotalLoad
        self.isOptional = isOptional
        self.step = step
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        label = try container.decode(String.self, forKey: .label)
        value = try container.decodeIfPresent(Double.self, forKey: .value) ?? 0
        namedUnit = try container.decodeIfPresent(WeightUnit.self, forKey: .namedUnit)
        contributesToTotalLoad = try container.decodeIfPresent(Bool.self, forKey: .contributesToTotalLoad) ?? true
        isOptional = try container.decodeIfPresent(Bool.self, forKey: .isOptional) ?? false
        step = try container.decodeIfPresent(Double.self, forKey: .step) ?? 2.5
    }

    public static func total(unit: WeightUnit? = nil) -> ExerciseLoadInput {
        ExerciseLoadInput(id: LoggedSetField.totalLoadID, label: "load", unit: unit, step: 2.5)
    }

    public static func added(unit: WeightUnit? = nil) -> ExerciseLoadInput {
        ExerciseLoadInput(id: LoggedSetField.totalLoadID, label: "added", unit: unit, isOptional: true, step: 2.5)
    }

    public static func iron(unit: WeightUnit? = nil) -> ExerciseLoadInput {
        ExerciseLoadInput(id: LoggedSetField.ironLoadID, label: "iron", unit: unit, step: 5)
    }

    public static func air(unit: WeightUnit? = nil) -> ExerciseLoadInput {
        ExerciseLoadInput(id: LoggedSetField.airLoadID, label: "air", unit: unit, step: 1)
    }

    public static func band(unit: WeightUnit? = nil) -> ExerciseLoadInput {
        ExerciseLoadInput(id: LoggedSetField.bandLoadID, label: "band", unit: unit, step: 1)
    }

    public static func assistance(unit: WeightUnit? = nil) -> ExerciseLoadInput {
        ExerciseLoadInput(
            id: LoggedSetField.assistanceLoadID,
            label: "assist",
            unit: unit,
            contributesToTotalLoad: false,
            isOptional: true,
            step: 5
        )
    }

    public func loggedField() -> LoggedSetField? {
        guard value > 0 else { return nil }
        return .weight(
            id: id,
            label: label,
            value: value,
            unit: unit,
            contributesToTotalLoad: contributesToTotalLoad
        )
    }
}

public enum ExerciseEffortUnit: String, Hashable, Sendable {
    case reps
    case seconds
    case meters

    public var inputLabel: String {
        switch self {
        case .reps: "reps"
        case .seconds: "sec"
        case .meters: "m"
        }
    }

    public var displaySuffix: String {
        switch self {
        case .reps: "reps"
        case .seconds: "sec"
        case .meters: "m"
        }
    }

    /// The quick-step quantum for this effort field — reps ±1, meters ±5
    /// (a half-length-of-the-gym-floor quantum for carries), seconds ±5.
    /// `SlotTargetEngine` and the ±quick-step UI both read this rather
    /// than hardcoding it.
    public var step: Double {
        switch self {
        case .reps: 1
        case .seconds: 5
        case .meters: 5
        }
    }
}
