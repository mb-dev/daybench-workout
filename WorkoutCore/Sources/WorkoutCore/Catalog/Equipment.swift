import Foundation

/// A structured equipment tag for a catalog entry — what the
/// lifter actually needs to have in hand/under them to do this movement.
/// Deliberately coarse: `.machine` covers any branded gym machine (Keiser,
/// Cybex, Synergy 360, leg extension, adduction machine, ...) — the
/// exercise's own name already carries the brand/model specificity, so a
/// case-per-machine-brand would just duplicate that string as an enum case.
/// Same idea for `.rack`: any barbell rack/pull-up-bar/assisted-dip-station
/// structure, not a case per station.
public enum Equipment: String, Hashable, Sendable, CaseIterable, Codable {
    case barbell
    case dumbbell
    case kettlebell
    case cable
    case keiser
    case machine
    case rings
    case bodyweight
    case plate
    case bench
    case rack
    case bike

    public var displayName: String {
        switch self {
        case .barbell: "Barbell"
        case .dumbbell: "Dumbbell"
        case .kettlebell: "Kettlebell"
        case .cable: "Cable"
        case .keiser: "Keiser"
        case .machine: "Machine"
        case .rings: "Rings"
        case .bodyweight: "Bodyweight"
        case .plate: "Plate"
        case .bench: "Bench"
        case .rack: "Rack"
        case .bike: "Bike"
        }
    }
}

public extension Sequence where Element == Equipment {
    /// True when every element of this equipment list is also present in
    /// `inventory` — the subset check `isHomeCompatible` derives from, and
    /// what the home-lint test asserts for every home-variant option.
    func isSubset(ofInventory inventory: Set<Equipment>) -> Bool {
        allSatisfy { inventory.contains($0) }
    }
}
