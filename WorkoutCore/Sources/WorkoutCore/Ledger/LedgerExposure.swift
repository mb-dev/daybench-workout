import Foundation

/// One earned slot exposure (planner rule 1).
public struct LedgerExposure: Sendable, Equatable {
    public let date: Date
    public let sessionID: String
    public let programID: String?
    public let dayID: String
    public let slotID: String
    /// The exercise actually logged: the majority of the slot's logged
    /// sets (so a swap wins over the plan); a tie falls back to the
    /// planned exercise, or, when the planned one is not among the tied,
    /// the lexicographically smallest tied ID so the result stays
    /// deterministic.
    public let exerciseID: String
    /// Whether this exposure beat the logbook: `true` if any of its sets
    /// did, `false` if some set said no and none said yes, `nil` when
    /// every set is unknown.
    public let beatLogbook: Bool?
}

/// Identifies a slot within a program's day. Slot IDs are only meaningful
/// inside their day, so counting is keyed on all three parts.
public struct SlotKey: Sendable, Hashable {
    public let programID: String?
    public let dayID: String
    public let slotID: String

    public init(programID: String?, dayID: String, slotID: String) {
        self.programID = programID
        self.dayID = dayID
        self.slotID = slotID
    }
}

/// The exercise currently occupying a slot and how many consecutive
/// exposures it has had (rule 2: counting restarts when a lift comes
/// back after a different one occupied the slot).
public struct ExposureRun: Sendable, Equatable {
    public let exerciseID: String
    public let length: Int
}

/// A session in which at least one slot earned an exposure.
public struct PerformedSession: Sendable, Equatable {
    public let id: String
    public let date: Date
    public let programID: String?
    public let dayID: String
    public let plan: SessionPlan
    /// Slots that earned an exposure, sorted.
    public let exposedSlotIDs: [String]

    /// The day this session counts as for the visit order and the week: the
    /// scheduled day a planned substitute stood in for, else the day it
    /// ran. Slot exposures never use this — a substitute's slots are its
    /// own, so they keep their own logbooks.
    public var countsAsDayID: String { plan.standsInForDayID ?? dayID }
}
