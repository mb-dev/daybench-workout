import Foundation

/// One place to train (`gyms/<id>.json`): its sections, machines, weight
/// racks and other equipment. Home is a gym too, and so is a hotel.
///
/// The gym in use answers two questions: can a move be done here, and which
/// weights can be loaded for it.
public struct Gym: Codable, Equatable, Sendable, Identifiable {
    public static let kind = "gym"
    public static let currentSchemaVersion = 1
    /// The home gym's id, where the old home-equipment settings land.
    public static let homeID = "home"
    /// The made-up gym the app ships.
    public static let sampleID = "sample-gym"

    public var schemaVersion: Int
    public var kind: String
    public var id: String
    public var name: String
    /// The unit its weights are written in.
    public var units: WeightUnit
    /// ISO-8601. The latest edit wins between the phone and the computer;
    /// `nil` counts as oldest.
    public var updatedAt: String?
    /// A removed gym stays as a marker so the removal reaches the computer.
    public var deleted: Bool?
    public var sections: [GymSection]
    public var machines: [GymMachine]
    public var racks: [WeightRack]
    /// What else is here: bench, rings, bike, cable and so on.
    public var equipment: [Equipment]

    public init(
        id: String,
        name: String,
        units: WeightUnit = .lbs,
        updatedAt: String? = nil,
        deleted: Bool? = nil,
        sections: [GymSection] = [],
        machines: [GymMachine] = [],
        racks: [WeightRack] = [],
        equipment: [Equipment] = []
    ) {
        self.schemaVersion = Self.currentSchemaVersion
        self.kind = Self.kind
        self.id = id
        self.name = name
        self.units = units
        self.updatedAt = updatedAt
        self.deleted = deleted
        self.sections = sections
        self.machines = machines
        self.racks = racks
        self.equipment = equipment
    }

    enum CodingKeys: String, CodingKey {
        case schemaVersion = "schema_version"
        case kind, id, name, units, updatedAt, deleted, sections, machines, racks, equipment
    }

    /// Hand-written files leave out what they do not have.
    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try values.decode(Int.self, forKey: .schemaVersion)
        kind = try values.decode(String.self, forKey: .kind)
        id = try values.decode(String.self, forKey: .id)
        name = try values.decode(String.self, forKey: .name)
        units = try values.decodeIfPresent(WeightUnit.self, forKey: .units) ?? .lbs
        updatedAt = try values.decodeIfPresent(String.self, forKey: .updatedAt)
        deleted = try values.decodeIfPresent(Bool.self, forKey: .deleted)
        sections = try values.decodeIfPresent([GymSection].self, forKey: .sections) ?? []
        machines = try values.decodeIfPresent([GymMachine].self, forKey: .machines) ?? []
        racks = try values.decodeIfPresent([WeightRack].self, forKey: .racks) ?? []
        // A kind of equipment a newer app knows is left out, not refused.
        equipment = (try values.decodeIfPresent([String].self, forKey: .equipment) ?? [])
            .compactMap(Equipment.init(rawValue:))
    }

    /// What the app assumes when no gym is set up: everything, with a
    /// standard dumbbell rack and barbell rack.
    public static let standard = Gym(id: "", name: "Any gym", equipment: Equipment.allCases)

    public var isStandard: Bool { id.isEmpty }

    public var orderedSections: [GymSection] {
        sections.sorted { ($0.order, $0.name) < ($1.order, $1.name) }
    }

    // MARK: - Which moves

    /// The listed equipment, plus what the racks imply.
    public var available: Set<Equipment> {
        var result = Set(equipment).union([.bodyweight])
        for rack in racks {
            switch rack.kind {
            case .dumbbell: result.insert(.dumbbell)
            case .kettlebell: result.insert(.kettlebell)
            case .plates: result.formUnion([.barbell, .plate])
            case .fixedBarbell: result.insert(.barbell)
            }
        }
        return result
    }

    public func machines(forExerciseID exerciseID: String) -> [GymMachine] {
        machines.filter { $0.exerciseIds.contains(exerciseID) }
    }

    /// A move that lists both a dumbbell and a kettlebell takes either.
    private static let handWeights: Set<Equipment> = [.dumbbell, .kettlebell]

    /// A machine that serves the move is enough; otherwise everything the
    /// move needs has to be here.
    public func canDo(_ exercise: Exercise) -> Bool {
        if !machines(forExerciseID: exercise.id).isEmpty { return true }
        let needs = Set(exercise.equipment)
        guard Self.handWeights.isSubset(of: needs) else { return needs.isSubset(of: available) }
        return needs.subtracting(Self.handWeights).isSubset(of: available)
            && !available.isDisjoint(with: Self.handWeights)
    }

    // MARK: - Which weights

    /// The rack a lift is loaded at: one that names it, else one that names
    /// nothing.
    private func rack(_ kind: WeightRack.Kind, for exerciseID: String) -> WeightRack? {
        let racks = racks.filter { $0.kind == kind && !$0.sizes.isEmpty }
        return racks.first { $0.exerciseIds?.contains(exerciseID) == true }
            ?? racks.first { $0.exerciseIds?.isEmpty != false }
    }

    /// The bar and plates for a barbell lift, or `nil` where the gym's
    /// plates are in another unit than the one asked for.
    public func barInventory(for exerciseID: String, unit: WeightUnit) -> BarbellPlateLayout.Inventory? {
        guard let rack = rack(.plates, for: exerciseID) else {
            return unit == .lbs ? .rack : nil
        }
        guard units == unit else { return nil }
        return BarbellPlateLayout.Inventory(
            plates: rack.sizes,
            barWeight: rack.bar ?? (unit == .lbs ? BarbellPlateLayout.standardBarWeight : 20),
            counts: rack.counts
        )
    }

    /// The physical choices for one load field of a move here, or `nil`
    /// where nothing limits them and the move's own step applies.
    public func loadOptions(for exercise: Exercise, fieldID: String, unit: WeightUnit) -> [Double]? {
        for machine in machines(forExerciseID: exercise.id) {
            if let options = machine.loadOptions(fieldID: fieldID, in: unit) { return options }
        }
        guard fieldID == LoggedSetField.totalLoadID else { return nil }
        if exercise.equipment.contains(.barbell) {
            if rack(.plates, for: exercise.id) == nil, let fixed = rack(.fixedBarbell, for: exercise.id) {
                return converted(fixed.sizes, to: unit)
            }
            return barInventory(for: exercise.id, unit: unit)?.loadOptions
        }
        if Self.handWeights.isSubset(of: Set(exercise.equipment)),
           !exercise.equipment.contains(where: [.cable, .keiser, .machine].contains) {
            let sizes = [rack(.dumbbell, for: exercise.id), rack(.kettlebell, for: exercise.id)]
                .flatMap { $0?.sizes ?? [] }
            return sizes.isEmpty ? nil : converted(sizes, to: unit)
        }
        let others: Set<Equipment> = [.kettlebell, .cable, .keiser, .machine]
        if exercise.equipment.contains(.dumbbell), !exercise.equipment.contains(where: others.contains) {
            if let rack = rack(.dumbbell, for: exercise.id) { return converted(rack.sizes, to: unit) }
            return unit == .lbs ? WeightRack.standardDumbbellSizes : nil
        }
        if exercise.equipment.contains(.kettlebell),
           !exercise.equipment.contains(where: [.cable, .keiser, .machine].contains),
           let rack = rack(.kettlebell, for: exercise.id) {
            return converted(rack.sizes, to: unit)
        }
        return nil
    }

    private func converted(_ sizes: [Double], to unit: WeightUnit) -> [Double] {
        let sorted = Set(sizes).sorted()
        return units == unit ? sorted : sorted.map { unit.fromKg(units.toKg($0)) }
    }
}

/// A part of a gym. Moving between sections is what a plan keeps low.
public struct GymSection: Codable, Equatable, Sendable, Identifiable, Hashable {
    public var id: String
    public var name: String
    public var order: Int

    public init(id: String, name: String, order: Int) {
        self.id = id
        self.name = name
        self.order = order
    }
}

/// A rack of weights and the sizes it has.
public struct WeightRack: Codable, Equatable, Sendable, Identifiable {
    public enum Kind: String, Codable, Sendable, CaseIterable {
        case dumbbell
        case kettlebell
        /// Loose plates and the bar they go on.
        case plates
        case fixedBarbell = "fixed-barbell"

        public var displayName: String {
            switch self {
            case .dumbbell: "Dumbbells"
            case .kettlebell: "Kettlebells"
            case .plates: "Plates and bar"
            case .fixedBarbell: "Fixed barbells"
            }
        }
    }

    public var id: String
    public var name: String
    public var section: String?
    public var kind: Kind
    /// The weights it holds; dumbbell sizes are for one dumbbell.
    public var sizes: [Double]
    /// How many of a size, keyed by the size as written ("45"), where that
    /// limits what can be loaded. A size left out is unlimited.
    public var counts: [String: Int]?
    /// The bar's own weight, for plates.
    public var bar: Double?
    /// The lifts done at this rack when it is not the general one.
    public var exerciseIds: [String]?

    public init(
        id: String,
        name: String,
        section: String? = nil,
        kind: Kind,
        sizes: [Double],
        counts: [String: Int]? = nil,
        bar: Double? = nil,
        exerciseIds: [String]? = nil
    ) {
        self.id = id
        self.name = name
        self.section = section
        self.kind = kind
        self.sizes = sizes
        self.counts = counts
        self.bar = bar
        self.exerciseIds = exerciseIds
    }

    /// The rack assumed where a gym lists no sizes: 2.5 lb steps to 10,
    /// then 5 lb steps, high enough never to cap progression.
    public static let standardDumbbellSizes: [Double] = [2.5, 5, 7.5, 10]
        + Array(stride(from: 15.0, through: 500.0, by: 5.0))

    // MARK: - Sizes as text

    /// "2.5, 5, 10, 15-50 by 5, 45x4": sizes, ranges and counts, the way
    /// the editor shows them.
    public static func parse(_ text: String) -> (sizes: [Double], counts: [String: Int])? {
        var sizes = Set<Double>()
        var counts: [String: Int] = [:]
        for part in text.split(separator: ",") {
            let token = part.trimmingCharacters(in: .whitespaces).lowercased()
            if token.isEmpty { continue }
            let range = token.components(separatedBy: " by ")
            if range.count == 2 {
                let bounds = range[0].split(separator: "-").map { Double($0.trimmingCharacters(in: .whitespaces)) }
                guard bounds.count == 2, let low = bounds[0], let high = bounds[1],
                      let step = Double(range[1].trimmingCharacters(in: .whitespaces)),
                      low > 0, step > 0, high >= low, (high - low) / step < 1000 else { return nil }
                sizes.formUnion(stride(from: low, through: high, by: step))
                continue
            }
            let counted = token.split(whereSeparator: { $0 == "x" || $0 == "×" })
                .map { $0.trimmingCharacters(in: .whitespaces) }
            guard (1...2).contains(counted.count), let size = Double(counted[0]), size > 0, size < 10_000 else { return nil }
            sizes.insert(size)
            if counted.count == 2 {
                guard let count = Int(counted[1]), count > 0 else { return nil }
                counts[Format.weight(size)] = count
            }
        }
        return (sizes.sorted(), counts)
    }

    /// How many of a size there are, where that is written down. Files
    /// saved earlier have a 1.25 plate under "1.2".
    static func plateCount(_ size: Double, in counts: [String: Int]?) -> Int? {
        counts?[Format.weight(size)] ?? counts?[Format.compact(size)]
    }

    public static func text(sizes: [Double], counts: [String: Int]?) -> String {
        let sorted = Set(sizes).sorted()
        var parts: [String] = []
        var index = 0
        while index < sorted.count {
            var end = index
            if index + 1 < sorted.count, plateCount(sorted[index], in: counts) == nil {
                let step = sorted[index + 1] - sorted[index]
                while end + 1 < sorted.count, abs(sorted[end + 1] - sorted[end] - step) < 0.001,
                      plateCount(sorted[end + 1], in: counts) == nil {
                    end += 1
                }
                // Five or more in a row read better as a range.
                if end - index >= 4 {
                    parts.append("\(Format.weight(sorted[index]))-\(Format.weight(sorted[end])) by \(Format.weight(step))")
                    index = end + 1
                    continue
                }
            }
            let size = Format.weight(sorted[index])
            parts.append(plateCount(sorted[index], in: counts).map { "\(size)x\($0)" } ?? size)
            index += 1
        }
        return parts.joined(separator: ", ")
    }
}
