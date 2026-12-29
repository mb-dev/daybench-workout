import Foundation

/// One machine in a gym and the loads it can really be set to.
public struct GymMachine: Codable, Equatable, Sendable, Identifiable {
    public var id: String
    public var name: String
    /// The id of the gym section it stands in.
    public var section: String?
    public var exerciseIds: [String]
    public var loads: [MachineLoadOptions]
    public var notes: String?

    public init(
        id: String,
        name: String,
        section: String? = nil,
        exerciseIds: [String],
        loads: [MachineLoadOptions],
        notes: String? = nil
    ) {
        self.id = id
        self.name = name
        self.section = section
        self.exerciseIds = exerciseIds
        self.loads = loads
        self.notes = notes
    }

    public func loadOptions(fieldID: String, in unit: WeightUnit) -> [Double]? {
        loads.first { $0.loadFieldID == fieldID }?.selectableValues(in: unit)
    }
}

/// A selector stack plus any optional add-on plates. `stackValues` are the
/// printed pin positions; `addOnValues` are combined with each position to
/// produce the effective values the progression engine can prescribe.
public struct MachineLoadOptions: Codable, Equatable, Sendable {
    public var field: String
    public var unit: WeightUnit
    public var stackValues: [Double]
    public var addOnValues: [Double]?

    public init(
        field: String,
        unit: WeightUnit,
        stackValues: [Double],
        addOnValues: [Double]? = nil
    ) {
        self.field = field
        self.unit = unit
        self.stackValues = stackValues
        self.addOnValues = addOnValues
    }

    public var loadFieldID: String? {
        switch field {
        case "total", "added": LoggedSetField.totalLoadID
        case "iron": LoggedSetField.ironLoadID
        case "air": LoggedSetField.airLoadID
        case "band": LoggedSetField.bandLoadID
        case "assistance": LoggedSetField.assistanceLoadID
        default: nil
        }
    }

    public var selectableValues: [Double] {
        let addOns = [0] + (addOnValues ?? [])
        return Set(stackValues.flatMap { base in addOns.map { base + $0 } }).sorted()
    }

    public func selectableValues(in displayUnit: WeightUnit) -> [Double] {
        guard displayUnit != unit else { return selectableValues }
        return selectableValues.map { displayUnit.fromKg(unit.toKg($0)) }
    }
}
