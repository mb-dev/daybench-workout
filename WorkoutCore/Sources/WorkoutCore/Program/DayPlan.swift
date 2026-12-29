import Foundation

/// One rotating exercise in a day: its rotation plus the full swap pool
/// (a superset of the rotation's variants: home substitutes are
/// pool-only) and, for mobility drills, the deload variant each normal
/// variant swaps to on a deload week.
public struct PlanSlot: Sendable, Equatable {
    public var rotation: SlotRotation
    /// Exercise IDs, in display order. Defaults to the rotation's own
    /// variants.
    public var pool: [String]
    public var deloadVariantByExerciseID: [String: String]

    public init(
        rotation: SlotRotation,
        pool: [String]? = nil,
        deloadVariantByExerciseID: [String: String] = [:]
    ) {
        self.rotation = rotation
        self.pool = pool ?? rotation.variants
        self.deloadVariantByExerciseID = deloadVariantByExerciseID
    }
}

/// One fixed exercise authored directly into a day. Timed vs tempo is a
/// property of the exercise definition, not the surrounding structure.
public struct PlanExercise: Sendable, Equatable {
    public var id: String
    public var exerciseID: String
    public var note: String?

    public init(id: String? = nil, exerciseID: String, note: String? = nil) {
        self.id = id ?? exerciseID
        self.exerciseID = exerciseID
        self.note = note
    }
}

public struct PlanRest: Sendable, Equatable {
    public var seconds: Int

    public init(seconds: Int) {
        self.seconds = seconds
    }
}

/// How authored between-round items are applied. `all` preserves the
/// original behavior (run every item after every completed round), while
/// `cycle` selects one item per break in authored order and wraps as needed.
public enum BetweenRoundsCadence: String, Codable, Sendable, Equatable, CaseIterable {
    case all
    case cycle
}

/// A repeated ordered group, such as a giant set or mobility circuit.
/// Children are exercises; logged sets are created later from actual
/// athlete entries.
public struct PlanRoundGroup: Sendable, Equatable {
    public var id: String
    public var count: Int
    public var items: [DayPlanItem]
    public var betweenRounds: [DayPlanItem]
    public var betweenRoundsCadence: BetweenRoundsCadence

    public init(
        id: String = "rounds",
        count: Int,
        items: [DayPlanItem],
        betweenRounds: [DayPlanItem] = [],
        betweenRoundsCadence: BetweenRoundsCadence = .all
    ) {
        self.id = id
        self.count = max(count, 1)
        self.items = items
        self.betweenRounds = betweenRounds
        self.betweenRoundsCadence = betweenRoundsCadence
    }
}

/// One authored day item. Rotating items carry progression and swap
/// metadata; fixed items take their behavior from the exercise itself.
public enum DayPlanItem: Sendable, Equatable {
    case slot(PlanSlot)
    case exercise(PlanExercise)
    case rest(PlanRest)
    case rounds(PlanRoundGroup)
}

/// ONE day shape for the whole week — a strength giant set, a mobility
/// circuit, and the ride are the same structure with different content:
/// ordered exercise items and optional repeated round groups.
/// `plan(at:)` is the only place rotation math becomes a dated
/// `SessionPlan`.
public struct DayPlan: Identifiable, Sendable, Equatable {
    public static let primaryPurpose = "primary"

    public var id: String
    public var name: String
    public var category: WorkoutCategory
    /// Program grouping for this day. Scheduled weekday workouts use
    /// "primary"; unscheduled support templates can use arbitrary values
    /// such as "movement_break" and Home will group them generically.
    public var purpose: String
    /// Calendar weekdays where an unscheduled support template should be
    /// offered. Nil means always available.
    public var availableWeekdays: [Int]?
    /// The gym this day is written for; `nil` means the usual one.
    public var gymID: String?
    public var roundStyle: RoundStyle
    /// Item order for top-level rotating exercises: `.roundMajor`
    /// groups them by round; `.slotMajor` runs all of exercise 1's sets,
    /// then exercise 2, with rests between sets.
    public var ordering: PlanOrdering
    public var items: [DayPlanItem]

    /// Rotating exercises, recursively, for configuration and timeline
    /// surfaces that reason about rotation identity.
    public var slots: [PlanSlot] {
        get { Self.slots(in: items) }
        set {
            if ordering == .slotMajor {
                items = newValue.map(DayPlanItem.slot)
            } else {
                items = [.rounds(PlanRoundGroup(
                    count: Self.defaultRoundCount(for: newValue),
                    items: newValue.map(DayPlanItem.slot),
                    betweenRounds: defaultBetweenRoundItems()
                ))]
            }
        }
    }

    /// Every exercise definition this authored day can resolve to,
    /// including rotations, manual swap choices, deload variants, fixed
    /// exercises, and between-round work.
    public var referencedExerciseIDs: Set<String> {
        Self.exerciseIDs(in: items)
    }

    /// Whether what this day holds depends on where the cycle is: its
    /// exercises rotate by wave, a wave has its own rep range, or an easier
    /// week or a test week swaps something.
    var changesWithTheCycle: Bool {
        slots.contains { slot in
            let rotation = slot.rotation
            return (rotation.variants.count > 1 && !rotation.heldUntilPlanned && !rotation.rotatesPerScheduledOccurrence)
                || !rotation.schemeByWave.isEmpty
                || !slot.deloadVariantByExerciseID.isEmpty
                || (roundStyle == .stations && rotation.role.hasPrefix("A1"))
        } || (purpose == Self.primaryPurpose && category == .mobility && !items.isEmpty)
    }

    /// Compatibility metadata for program/configuration surfaces. New
    /// content expresses this inside a `rounds.betweenRounds` list.
    public var restBetweenRoundsSeconds: Int?
    public var restStretchID: String?
    public var restStretchNote: String?

    public init(
        id: String,
        name: String,
        category: WorkoutCategory,
        purpose: String = DayPlan.primaryPurpose,
        availableWeekdays: [Int]? = nil,
        roundStyle: RoundStyle,
        ordering: PlanOrdering = .roundMajor,
        items: [DayPlanItem]? = nil,
        slots: [PlanSlot] = [],
        exercises: [PlanExercise] = [],
        restBetweenRoundsSeconds: Int? = nil,
        restStretchID: String? = nil,
        restStretchNote: String? = nil,
        gymID: String? = nil
    ) {
        self.gymID = gymID
        self.id = id
        self.name = name
        self.category = category
        self.purpose = purpose
        self.availableWeekdays = availableWeekdays
        self.roundStyle = roundStyle
        self.ordering = ordering
        self.restBetweenRoundsSeconds = restBetweenRoundsSeconds
        self.restStretchID = restStretchID
        self.restStretchNote = restStretchNote

        if let items {
            self.items = items
        } else if ordering == .slotMajor {
            self.items = slots.map(DayPlanItem.slot) + exercises.map(DayPlanItem.exercise)
        } else if !slots.isEmpty {
            self.items = [.rounds(PlanRoundGroup(
                count: Self.defaultRoundCount(for: slots),
                items: slots.map(DayPlanItem.slot) + exercises.map(DayPlanItem.exercise),
                betweenRounds: Self.defaultBetweenRoundItems(
                    restBetweenRoundsSeconds: restBetweenRoundsSeconds,
                    restStretchID: restStretchID,
                    restStretchNote: restStretchNote
                )
            ))]
        } else {
            self.items = exercises.map(DayPlanItem.exercise)
        }
    }

    // MARK: - Plan generation

    /// Resolves this day at a periodization position into the flat,
    /// ordered item list every session surface consumes. `lookup` is the
    /// content seam — `Catalog.exercise(id:)` in the app, an injected
    /// dictionary in tests.
    public func plan(
        at position: ProgramClock.Position,
        rotationOffsets: [String: Int] = [:],
        scheduledOccurrenceIndex: Int = 0,
        lookup: (String) -> Exercise? = { Catalog.exercise(id: $0) }
    ) -> SessionPlan {
        var output: [PlannedItem] = []
        var nextRound = 1

        func appendTopLevelItem(_ item: DayPlanItem) {
            switch item {
            case .rounds(let group):
                appendRoundGroup(group)
            case .slot:
                if ordering == .slotMajor {
                    appendSlotMajor(items: [item])
                } else {
                    let group = PlanRoundGroup(
                        count: resolvedItem(item, at: position, rotationOffsets: rotationOffsets, scheduledOccurrenceIndex: scheduledOccurrenceIndex, lookup: lookup)?.setCount ?? 1,
                        items: [item],
                        betweenRounds: defaultBetweenRoundItems()
                    )
                    appendRoundGroup(group)
                }
            case .exercise, .rest:
                if let planned = plannedUnnumberedItem(
                    for: item,
                    role: item.isRestItem ? .rest : .work,
                    position: position,
                    rotationOffsets: rotationOffsets,
                    scheduledOccurrenceIndex: scheduledOccurrenceIndex,
                    lookup: lookup
                ) {
                    output.append(planned)
                }
            }
        }

        func appendRoundGroup(_ group: PlanRoundGroup) {
            let resolved = group.items.compactMap {
                resolvedItem($0, at: position, rotationOffsets: rotationOffsets, scheduledOccurrenceIndex: scheduledOccurrenceIndex, lookup: lookup)
            }
            guard !resolved.isEmpty else { return }
            let startRound = nextRound
            for localRound in 1...group.count {
                let round = startRound + localRound - 1
                for item in resolved where localRound <= item.setCount(inGroupCount: group.count) {
                    output.append(plannedItem(
                        for: item,
                        round: round,
                        setIndex: localRound,
                        role: .work
                    ))
                }
                if localRound < group.count {
                    let betweenItems: [DayPlanItem]
                    switch group.betweenRoundsCadence {
                    case .all:
                        betweenItems = group.betweenRounds
                    case .cycle:
                        if group.betweenRounds.isEmpty {
                            betweenItems = []
                        } else {
                            betweenItems = [group.betweenRounds[(localRound - 1) % group.betweenRounds.count]]
                        }
                    }
                    appendBetweenRoundItems(betweenItems, after: round)
                }
            }
            nextRound += group.count
        }

        func appendBetweenRoundItems(_ items: [DayPlanItem], after round: Int) {
            for item in items {
                switch item {
                case .exercise:
                    if let planned = plannedUnnumberedItem(
                        for: item,
                        round: round,
                        role: .restStretch,
                        position: position,
                        rotationOffsets: rotationOffsets,
                        scheduledOccurrenceIndex: scheduledOccurrenceIndex,
                        lookup: lookup
                    ) {
                        output.append(planned)
                    }
                case .rest:
                    if let planned = plannedUnnumberedItem(
                        for: item,
                        round: round,
                        role: .rest,
                        position: position,
                        rotationOffsets: rotationOffsets,
                        scheduledOccurrenceIndex: scheduledOccurrenceIndex,
                        lookup: lookup
                    ) {
                        output.append(planned)
                    }
                case .slot, .rounds:
                    continue
                }
            }
        }

        func appendSlotMajor(items topLevelItems: [DayPlanItem]) {
            let resolved = topLevelItems.compactMap {
                resolvedItem($0, at: position, rotationOffsets: rotationOffsets, scheduledOccurrenceIndex: scheduledOccurrenceIndex, lookup: lookup)
            }
            for (itemIndex, item) in resolved.enumerated() {
                let setCount = max(item.setCount, 1)
                for setIndex in 1...setCount {
                    output.append(plannedItem(for: item, round: setIndex, setIndex: setIndex, role: .work))
                    let isLastSetOfDay = itemIndex == resolved.count - 1 && setIndex == setCount
                    if !isLastSetOfDay, let restBetweenRoundsSeconds {
                        output.append(PlannedItem(
                            id: "\(id)-r\(setIndex)-\(item.itemID)-rest",
                            round: setIndex,
                            role: .rest,
                            prescription: .rest(seconds: restBetweenRoundsSeconds)
                        ))
                    }
                }
            }
        }

        if ordering == .slotMajor {
            var slotMajorBuffer: [DayPlanItem] = []
            func flushSlotMajorBuffer() {
                guard !slotMajorBuffer.isEmpty else { return }
                appendSlotMajor(items: slotMajorBuffer)
                slotMajorBuffer.removeAll()
            }
            for item in items {
                if case .slot = item {
                    slotMajorBuffer.append(item)
                } else {
                    flushSlotMajorBuffer()
                    appendTopLevelItem(item)
                }
            }
            flushSlotMajorBuffer()
        } else {
            for item in items {
                appendTopLevelItem(item)
            }
        }

        var result = SessionPlan(
            dayID: id,
            dayName: name,
            category: category,
            purpose: purpose,
            wave: position.wave,
            isTestWeek: position.isTestWeek,
            roundStyle: roundStyle,
            ordering: ordering,
            wavesPerCycle: position.wavesPerCycle,
            items: output,
            notes: restStretchNote ?? firstBetweenRoundExerciseNote()
        )
        result.gymID = gymID
        return result
    }

    private enum ResolvedItem {
        case slot(ResolvedSlot)
        case exercise(ResolvedExercise)
        case rest(PlanRest)

        var itemID: String {
            switch self {
            case .slot(let slot): return slot.rotationID
            case .exercise(let exercise): return exercise.item.id
            case .rest: return "rest"
            }
        }

        var setCount: Int {
            switch self {
            case .slot(let slot): return slot.setCount
            case .exercise, .rest: return 1
            }
        }

        func setCount(inGroupCount count: Int) -> Int {
            switch self {
            case .slot(let slot):
                return slot.setCount
            case .exercise, .rest:
                return count
            }
        }
    }

    private struct ResolvedExercise {
        let item: PlanExercise
        let exercise: Exercise
    }

    private struct ResolvedSlot {
        let rotationID: String
        let pool: [String]
        let exerciseID: String
        let exercise: Exercise?
        let grip: ExerciseGrip?
        let scheme: RepScheme
        let loadOverride: [ExerciseLoadInput]?
        let guidanceOverride: String?

        var hasExplicitSetShapes: Bool {
            scheme.restPauseFirstSet != nil || scheme.setShapes != nil
        }

        var setCount: Int {
            if scheme.restPauseFirstSet != nil { return 1 }
            return scheme.setShapes?.count ?? scheme.rounds
        }

        func shape(at oneBasedIndex: Int) -> SetShape {
            if let shapes = scheme.setShapes, shapes.indices.contains(oneBasedIndex - 1) {
                return shapes[oneBasedIndex - 1]
            }
            return SetShape(reps: scheme.reps, loadFactor: nil, note: scheme.note)
        }
    }

    private func plannedItem(for item: ResolvedItem, round: Int, setIndex: Int, role: PlanRole) -> PlannedItem {
        switch item {
        case .slot(let slot):
            let shape = slot.shape(at: setIndex)
            let prescription: Prescription
            let loadFactor: Double?
            if slot.exercise?.durationSeconds != nil {
                prescription = .timed
                loadFactor = nil
            } else if roundStyle == .circuit {
                prescription = .tempo
                loadFactor = shape.loadFactor
            } else if let firstSet = slot.scheme.restPauseFirstSet {
                prescription = .restPause(firstSet: firstSet, total: slot.scheme.reps, note: slot.scheme.note)
                loadFactor = nil
            } else {
                prescription = .effort(reps: shape.reps, note: shape.note ?? slot.scheme.note)
                loadFactor = shape.loadFactor
            }
            return PlannedItem(
                id: "\(id)-r\(round)-\(slot.rotationID)",
                round: round,
                role: role,
                slotID: slot.rotationID,
                exerciseID: slot.exerciseID,
                exerciseName: slot.exercise?.name,
                grip: slot.grip,
                prescription: prescription,
                swapPool: slot.pool,
                optional: role == .work && roundStyle == .circuit && ((slot.exercise?.setRange).map { setIndex > $0.lowerBound } ?? false),
                loadOverride: slot.loadOverride,
                guidanceOverride: slot.guidanceOverride,
                loadFactor: loadFactor,
                progressionGate: slot.scheme.progressionGate,
                progressionSetCount: slot.setCount
            )
        case .exercise(let direct):
            let prescription: Prescription = direct.exercise.durationSeconds != nil ? .timed : .tempo
            return PlannedItem(
                id: "\(id)-r\(round)-\(direct.item.id)",
                round: round,
                role: role,
                exerciseID: direct.item.exerciseID,
                exerciseName: direct.exercise.name,
                prescription: prescription
            )
        case .rest(let rest):
            return PlannedItem(
                id: "\(id)-r\(round)-rest-\(rest.seconds)",
                round: round,
                role: .rest,
                prescription: .rest(seconds: rest.seconds)
            )
        }
    }

    private func plannedUnnumberedItem(
        for item: DayPlanItem,
        round: Int = 0,
        role: PlanRole,
        position: ProgramClock.Position,
        rotationOffsets: [String: Int],
        scheduledOccurrenceIndex: Int,
        lookup: (String) -> Exercise?
    ) -> PlannedItem? {
        guard let resolved = resolvedItem(item, at: position, rotationOffsets: rotationOffsets, scheduledOccurrenceIndex: scheduledOccurrenceIndex, lookup: lookup) else {
            return nil
        }
        let planned = plannedItem(for: resolved, round: round, setIndex: 1, role: role)
        if round == 0 {
            switch resolved {
            case .slot(let slot):
                return PlannedItem(
                    id: "\(id)-\(slot.rotationID)",
                    round: 0,
                    role: role,
                    slotID: slot.rotationID,
                    exerciseID: slot.exerciseID,
                    exerciseName: slot.exercise?.name,
                    grip: slot.grip,
                    prescription: planned.prescription,
                    swapPool: slot.pool,
                    loadOverride: slot.loadOverride,
                    guidanceOverride: slot.guidanceOverride,
                    loadFactor: planned.loadFactor,
                    progressionGate: planned.progressionGate,
                    progressionSetCount: planned.progressionSetCount
                )
            case .exercise(let direct):
                return PlannedItem(
                    id: "\(id)-\(direct.item.id)",
                    round: 0,
                    role: role,
                    exerciseID: direct.item.exerciseID,
                    exerciseName: direct.exercise.name,
                    prescription: planned.prescription
                )
            case .rest(let rest):
                return PlannedItem(
                    id: "\(id)-rest-\(rest.seconds)",
                    round: 0,
                    role: .rest,
                    prescription: .rest(seconds: rest.seconds)
                )
            }
        }
        return planned
    }

    private func resolvedItem(
        _ item: DayPlanItem,
        at position: ProgramClock.Position,
        rotationOffsets: [String: Int],
        scheduledOccurrenceIndex: Int,
        lookup: (String) -> Exercise?
    ) -> ResolvedItem? {
        switch item {
        case .slot(let slot):
            return resolveSlot(slot, at: position, rotationOffsets: rotationOffsets, scheduledOccurrenceIndex: scheduledOccurrenceIndex, lookup: lookup).map(ResolvedItem.slot)
        case .exercise(let exercise):
            guard let resolved = lookup(exercise.exerciseID) else { return nil }
            return .exercise(ResolvedExercise(item: exercise, exercise: resolved))
        case .rest(let rest):
            return .rest(rest)
        case .rounds:
            return nil
        }
    }

    private func resolveSlot(
        _ slot: PlanSlot,
        at position: ProgramClock.Position,
        rotationOffsets: [String: Int],
        scheduledOccurrenceIndex: Int = 0,
        lookup: (String) -> Exercise?
    ) -> ResolvedSlot? {
        let rotation = slot.rotation
        let due = rotation.variantID(
            absoluteWave: position.absoluteWave,
            scheduledOccurrenceIndex: scheduledOccurrenceIndex,
            extraOffset: rotationOffsets[rotation.id] ?? 0
        )
        let dueGrip = rotation.grip(
            absoluteWave: position.absoluteWave,
            scheduledOccurrenceIndex: scheduledOccurrenceIndex,
            extraOffset: rotationOffsets[rotation.id] ?? 0
        )

        var chosenID = due
        var chosenGrip = dueGrip
        if lookup(chosenID) == nil {
            // The due variant isn't resolvable content (a renamed/removed
            // ID) — fall back to the first resolvable pool entry rather
            // than dropping the item or crashing; a circuit item with
            // nothing resolvable at all is dropped.
            if let fallback = slot.pool.first(where: { lookup($0) != nil }) {
                chosenID = fallback
                chosenGrip = nil
            } else if roundStyle == .circuit {
                return nil
            }
        }
        if position.isMobilityDeloadWeek,
           let deloadID = slot.deloadVariantByExerciseID[chosenID],
           lookup(deloadID) != nil {
            chosenID = deloadID
            chosenGrip = nil
        }

        let exercise = lookup(chosenID)
        var loadOverride: [ExerciseLoadInput]?
        var guidanceOverride: String?
        if position.isTestWeek, roundStyle == .stations {
            // Quarterly test week, per rotating item: an assisted station
            // becomes a single bodyweight-plus-added-load max attempt.
            // The day's A1 anchor gets a rep-max prompt. Everything else
            // keeps its prescription.
            if exercise?.load.contains(where: { $0.id == LoggedSetField.assistanceLoadID }) == true {
                loadOverride = [.added()]
                guidanceOverride = "Test week: 1 rep max - bodyweight + added load, or bodyweight alone"
            } else if rotation.role.hasPrefix("A1") {
                guidanceOverride = "Test week: rep-max attempt"
            }
        }

        return ResolvedSlot(
            rotationID: rotation.id,
            pool: slot.pool,
            exerciseID: chosenID,
            exercise: exercise,
            grip: chosenGrip,
            scheme: rotation.scheme(forWave: position.wave, variantID: chosenID),
            loadOverride: loadOverride,
            guidanceOverride: guidanceOverride
        )
    }

    private static func slots(in items: [DayPlanItem]) -> [PlanSlot] {
        items.flatMap { item -> [PlanSlot] in
            switch item {
            case .slot(let slot): return [slot]
            case .rounds(let group): return slots(in: group.items) + slots(in: group.betweenRounds)
            case .exercise, .rest: return []
            }
        }
    }

    private static func exerciseIDs(in items: [DayPlanItem]) -> Set<String> {
        items.reduce(into: Set<String>()) { result, item in
            switch item {
            case .slot(let slot):
                result.formUnion(slot.pool)
                result.formUnion(slot.rotation.variants)
                result.formUnion(slot.deloadVariantByExerciseID.keys)
                result.formUnion(slot.deloadVariantByExerciseID.values)
            case .exercise(let exercise):
                result.insert(exercise.exerciseID)
            case .rounds(let group):
                result.formUnion(exerciseIDs(in: group.items))
                result.formUnion(exerciseIDs(in: group.betweenRounds))
            case .rest:
                break
            }
        }
    }

    /// The authored scheme for a pool exercise, including mixed-unit
    /// variant overrides. Session-time swaps and configured-ahead choices
    /// use this same lookup as initial plan resolution.
    public func scheme(forSlotID slotID: String, wave: Int, variantID: String) -> RepScheme? {
        slots.first { $0.rotation.id == slotID }?
            .rotation.scheme(forWave: wave, variantID: variantID)
    }

    private static func defaultRoundCount(for slots: [PlanSlot]) -> Int {
        max(slots.map(\.rotation.scheme.rounds).max() ?? 1, 1)
    }

    private static func defaultBetweenRoundItems(
        restBetweenRoundsSeconds: Int?,
        restStretchID: String?,
        restStretchNote: String?
    ) -> [DayPlanItem] {
        if let restStretchID {
            return [.exercise(PlanExercise(exerciseID: restStretchID, note: restStretchNote))]
        }
        if let restBetweenRoundsSeconds {
            return [.rest(PlanRest(seconds: restBetweenRoundsSeconds))]
        }
        return []
    }

    private func defaultBetweenRoundItems() -> [DayPlanItem] {
        Self.defaultBetweenRoundItems(
            restBetweenRoundsSeconds: restBetweenRoundsSeconds,
            restStretchID: restStretchID,
            restStretchNote: restStretchNote
        )
    }

    private func firstBetweenRoundExerciseNote() -> String? {
        for item in items {
            if case .rounds(let group) = item {
                for breakItem in group.betweenRounds {
                    if case .exercise(let exercise) = breakItem, let note = exercise.note {
                        return note
                    }
                }
            }
        }
        return nil
    }
}

private extension DayPlanItem {
    var isRestItem: Bool {
        if case .rest = self { return true }
        return false
    }
}
