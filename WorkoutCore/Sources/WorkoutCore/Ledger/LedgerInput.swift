import Foundation

/// One logged session as the exposure ledger sees it. The persistence
/// layer maps its own rows onto this; the ledger never touches storage.
public struct LedgerSession: Sendable, Equatable {
    public var id: String
    public var date: Date
    /// `nil` for sessions logged before program stamping existed.
    public var programID: String?
    public var dayID: String
    /// Finished or reaped. An open, in-flight session is `false`: it earns
    /// no slot exposure and is not a performed day until it closes.
    public var isClosed: Bool
    /// The resolved plan stored with the session; `nil` on some legacy rows.
    public var plan: SessionPlan?
    public var sets: [LedgerSet]

    public init(
        id: String,
        date: Date,
        programID: String? = nil,
        dayID: String,
        isClosed: Bool = true,
        plan: SessionPlan? = nil,
        sets: [LedgerSet] = []
    ) {
        self.id = id
        self.date = date
        self.programID = programID
        self.dayID = dayID
        self.isClosed = isClosed
        self.plan = plan
        self.sets = sets
    }
}

/// One logged set as the exposure ledger sees it.
public struct LedgerSet: Sendable, Equatable {
    /// Joins to `plan.items[].id`; `nil` on legacy rows, which therefore
    /// cannot earn a slot exposure.
    public var plannedItemID: String?
    public var exerciseID: String
    public var date: Date
    /// Measured seconds under hold; `nil` when not measured.
    public var heldSeconds: Int?
    /// Body region the drill doses.
    public var regionID: String?
    /// The side a one-sided hold was done on; `nil` for a hold that works
    /// both sides at once.
    public var side: ExerciseSide?
    /// `nil` when unknown.
    public var beatLogbook: Bool?

    public init(
        plannedItemID: String? = nil,
        exerciseID: String,
        date: Date,
        heldSeconds: Int? = nil,
        regionID: String? = nil,
        side: ExerciseSide? = nil,
        beatLogbook: Bool? = nil
    ) {
        self.plannedItemID = plannedItemID
        self.exerciseID = exerciseID
        self.date = date
        self.heldSeconds = heldSeconds
        self.regionID = regionID
        self.side = side
        self.beatLogbook = beatLogbook
    }
}
