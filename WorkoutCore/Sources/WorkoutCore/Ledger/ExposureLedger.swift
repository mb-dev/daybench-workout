import Foundation

/// Training counters derived from the log alone (planner principle P1:
/// derive, don't remember). A pure value: built from `[LedgerSession]`
/// and a calendar, every query is a function of those plus explicit
/// `asOf` dates. Input order never matters.
///
/// What counts as an exposure (rule 1): for each `slotID` in a closed
/// session's plan, the slot's PRESCRIBED sets are its `.work` items
/// excluding `optional` ones (declining an optional set is neutral; if
/// every item of a slot is optional they all count as prescribed). The
/// slot earns one exposure when the logged sets joined to any of the
/// slot's work items (`plannedItemID`, optional items included) number at
/// least `ceil(prescribed / 2)` — 1→1, 2→1, 3→2, 4→2.
///
/// Two notions are deliberately separate:
/// - slot exposure: needs a plan, a joined set, a closed session; drives
///   rotation and phase counting.
/// - "performed": any logged set of the exercise, legacy rows and open
///   sessions included; only feeds the gap rules' "last done" date.
public struct ExposureLedger: Sendable {
    /// Always Monday-first, whatever the caller passed.
    public let calendar: Calendar
    /// Every slot exposure, ordered by date, session ID, slot ID.
    public let exposures: [LedgerExposure]
    /// Sessions with at least one exposure, ordered by date then ID.
    public let performed: [PerformedSession]

    /// Input sessions, ordered by date then ID.
    let loggedSessions: [LedgerSession]
    private let exposuresBySlot: [SlotKey: [LedgerExposure]]
    private let exposuresBySlotExercise: [SlotExerciseKey: [LedgerExposure]]

    private struct SlotExerciseKey: Hashable {
        let slotID: String
        let exerciseID: String
    }

    public init(sessions: [LedgerSession], calendar: Calendar = .mondayFirst) {
        var calendar = calendar
        calendar.firstWeekday = 2
        self.calendar = calendar
        let ordered = sessions.sorted { ($0.date, $0.id) < ($1.date, $1.id) }
        self.loggedSessions = ordered

        var exposures: [LedgerExposure] = []
        var performed: [PerformedSession] = []
        for session in ordered where session.isClosed {
            guard let plan = session.plan else { continue }
            let earned = Self.exposures(of: session, plan: plan)
            guard !earned.isEmpty else { continue }
            exposures += earned
            performed.append(PerformedSession(
                id: session.id,
                date: session.date,
                programID: session.programID,
                dayID: session.dayID,
                plan: plan,
                exposedSlotIDs: earned.map(\.slotID)
            ))
        }
        self.exposures = exposures
        self.performed = performed
        self.exposuresBySlot = Dictionary(grouping: exposures) {
            SlotKey(programID: $0.programID, dayID: $0.dayID, slotID: $0.slotID)
        }
        self.exposuresBySlotExercise = Dictionary(grouping: exposures) {
            SlotExerciseKey(slotID: $0.slotID, exerciseID: $0.exerciseID)
        }
    }

    /// Sets needed for an exposure: half the prescribed count, rounded up.
    public static func requiredSetCount(prescribed: Int) -> Int {
        max((prescribed + 1) / 2, 1)
    }

    private static func exposures(of session: LedgerSession, plan: SessionPlan) -> [LedgerExposure] {
        let workItems = plan.items.filter { $0.role == .work && $0.slotID != nil }
        let itemsBySlot = Dictionary(grouping: workItems) { $0.slotID ?? "" }
        var result: [LedgerExposure] = []
        for slotID in itemsBySlot.keys.sorted() {
            let items = itemsBySlot[slotID] ?? []
            let required = items.filter { !$0.optional }
            let prescribed = required.isEmpty ? items.count : required.count
            let itemIDs = Set(items.map(\.id))
            let logged = session.sets.filter { $0.plannedItemID.map(itemIDs.contains) ?? false }
            guard !logged.isEmpty, logged.count >= requiredSetCount(prescribed: prescribed) else { continue }

            let planned = items.compactMap(\.exerciseID).first
            let beat: Bool? = logged.contains { $0.beatLogbook == true }
                ? true
                : (logged.contains { $0.beatLogbook == false } ? false : nil)
            result.append(LedgerExposure(
                date: session.date,
                sessionID: session.id,
                programID: session.programID,
                dayID: session.dayID,
                slotID: slotID,
                exerciseID: loggedExercise(logged, planned: planned),
                beatLogbook: beat
            ))
        }
        return result
    }

    private static func loggedExercise(_ sets: [LedgerSet], planned: String?) -> String {
        let counts = Dictionary(sets.map { ($0.exerciseID, 1) }, uniquingKeysWith: +)
        let top = counts.values.max() ?? 0
        let leaders = counts.filter { $0.value == top }.map(\.key).sorted()
        if leaders.count == 1 { return leaders[0] }
        if let planned, leaders.contains(planned) { return planned }
        return leaders[0]
    }

    // MARK: Slot queries

    /// Ordered exposures (oldest first) of one slot of one day.
    public func exposures(programID: String?, dayID: String, slotID: String) -> [LedgerExposure] {
        exposuresBySlot[SlotKey(programID: programID, dayID: dayID, slotID: slotID)] ?? []
    }

    public func exposureCount(programID: String?, dayID: String, slotID: String) -> Int {
        exposures(programID: programID, dayID: dayID, slotID: slotID).count
    }

    /// Ordered exposures of one exercise while it occupied one slot, across
    /// every program and day that used the slot ID.
    public func exposures(slotID: String, exerciseID: String) -> [LedgerExposure] {
        exposuresBySlotExercise[SlotExerciseKey(slotID: slotID, exerciseID: exerciseID)] ?? []
    }

    public func exposureCount(slotID: String, exerciseID: String) -> Int {
        exposures(slotID: slotID, exerciseID: exerciseID).count
    }

    /// The exercise that last occupied the slot and its consecutive
    /// exposures, counted back until a different exercise appears (rule 2:
    /// counting restarts when a lift comes back). `nil` if the slot has
    /// never earned an exposure.
    public func currentRun(programID: String?, dayID: String, slotID: String) -> ExposureRun? {
        let history = exposures(programID: programID, dayID: dayID, slotID: slotID)
        guard let current = history.last?.exerciseID else { return nil }
        let length = history.reversed().prefix { $0.exerciseID == current }.count
        return ExposureRun(exerciseID: current, length: length)
    }

    /// Rules 12 and 13: the slot's last two exposures of this exercise
    /// both failed to beat the logbook. An exposure whose sets are all
    /// unknown is not evidence, so it never counts as stalled.
    public func isStalled(slotID: String, exerciseID: String) -> Bool {
        let lastTwo = exposures(slotID: slotID, exerciseID: exerciseID).suffix(2)
        return lastTwo.count == 2 && lastTwo.allSatisfy { $0.beatLogbook == false }
    }

    // MARK: Per-exercise recency

    /// Date of the exercise's last SLOT exposure on or before `asOf`.
    /// Legacy rows never contribute; see `lastPerformed`.
    public func lastExposureDate(exerciseID: String, asOf: Date) -> Date? {
        exposures.last { $0.exerciseID == exerciseID && $0.date <= asOf }?.date
    }

    /// Whole calendar days from the last slot exposure to `asOf`.
    public func daysSinceLastExposure(exerciseID: String, asOf: Date) -> Int? {
        lastExposureDate(exerciseID: exerciseID, asOf: asOf).map { wholeDays(from: $0, to: asOf) }
    }

    /// Date of the last logged set of the exercise on or before `asOf`,
    /// from ANY row: legacy rows without a plan or item join, and sessions
    /// still open, all count.
    public func lastPerformed(exerciseID: String, asOf: Date) -> Date? {
        loggedSessions.lazy.flatMap(\.sets)
            .filter { $0.exerciseID == exerciseID && $0.date <= asOf }
            .map(\.date).max()
    }

    public func daysSinceLastPerformed(exerciseID: String, asOf: Date) -> Int? {
        lastPerformed(exerciseID: exerciseID, asOf: asOf).map { wholeDays(from: $0, to: asOf) }
    }

    func wholeDays(from: Date, to: Date) -> Int {
        calendar.dateComponents(
            [.day],
            from: calendar.startOfDay(for: from),
            to: calendar.startOfDay(for: to)
        ).day ?? 0
    }
}
