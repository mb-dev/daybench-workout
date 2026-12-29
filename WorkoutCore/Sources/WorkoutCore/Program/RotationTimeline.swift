import Foundation

/// One rotating slot's previous/current/next variant names plus how many
/// weeks remain before it advances — pure math over a `SlotRotation` and
/// a `ProgramClock.Position`, no I/O. The Program tab's rotation table
/// renders this; it never computes rotation math itself, so the same
/// numbers Home implicitly serves via `DayBlueprint.resolve` are what the
/// table shows (see `RotationTimelineTests` for the cross-check).
///
/// Exercise/drill names come from the caller (`nameForVariant`) instead
/// of being duplicated as string literals here — a rename in
/// `ExerciseLibrary` shows up automatically.
public struct RotationTimeline: Equatable, Sendable {
    public var rotationID: String
    public var role: String
    public var previousName: String
    public var currentName: String
    public var nextName: String
    /// The due variant's own exercise/drill ID — not just its display
    /// name — so callers can look up session history for it (e.g. the
    /// early-rotate stall check) without re-deriving the rotation math.
    public var currentExerciseID: String
    /// Weeks remaining, including the current week, before the rotation
    /// advances past `currentName` to `nextName`. Always >= 1.
    public var weeksUntilRotation: Int

    /// `extraOffset` is the same manual nudge `SlotRotation.variantID`
    /// takes — an accepted early-rotate suggestion for this rotation
    /// (`ProgramStateStore.rotationOffsets[rotationID]`) shifts
    /// previous/current/next together, exactly like it shifts what
    /// `DayBlueprint.resolve` serves.
    public init(rotation: SlotRotation, position: ProgramClock.Position, extraOffset: Int = 0, nameForVariant: (String) -> String) {
        rotationID = rotation.id
        role = rotation.role
        let currentID = rotation.variantID(absoluteWave: position.absoluteWave, extraOffset: extraOffset)
        previousName = nameForVariant(rotation.variantID(absoluteWave: position.absoluteWave, extraOffset: extraOffset - 1))
        currentName = nameForVariant(currentID)
        currentExerciseID = currentID
        nextName = nameForVariant(rotation.variantID(absoluteWave: position.absoluteWave, extraOffset: extraOffset + 1))
        weeksUntilRotation = Self.weeksUntilRotation(rotation: rotation, position: position)
    }

    /// Weeks remaining until this rotation's cadence boundary — derived
    /// from `cadenceWaves` and where `position` falls inside its current
    /// wave (`weekInWave`), never stored state. A cadence-1 rotation
    /// always changes at the next wave boundary (so `weekInWave` 1/2/3
    /// reads 3/2/1 weeks out); a cadence-N rotation holds across N waves,
    /// so mid-hold this counts the remaining waves in the hold too. Not
    /// affected by a manual `extraOffset` — an early-rotate accept moves
    /// which variant is due, not the wave/cadence schedule itself.
    public static func weeksUntilRotation(rotation: SlotRotation, position: ProgramClock.Position) -> Int {
        let waveLength = ProgramLibrary.periodization().weeksPerWave
        let waveInHold = position.absoluteWave % rotation.cadenceWaves
        let wavesRemainingInHold = rotation.cadenceWaves - waveInHold
        let weeksRemainingInCurrentWave = waveLength - position.weekInWave + 1
        return (wavesRemainingInHold - 1) * waveLength + weeksRemainingInCurrentWave
    }
}

public extension RotationTimeline {
    /// Names resolve through the catalog — a rename in content shows up
    /// automatically.
    init(slot: PlanSlot, at position: ProgramClock.Position, extraOffset: Int = 0) {
        self.init(rotation: slot.rotation, position: position, extraOffset: extraOffset) { exerciseID in
            Catalog.exercise(id: exerciseID)?.name ?? exerciseID
        }
    }

    /// The rotating slots worth surfacing on the Program tab: the three
    /// strength anchors, Wednesday's weak-link slot, and the three
    /// mobility M4 emphasis-swap slots (proposal §2/§3) — the rotations a
    /// lifter would actually want a heads-up about, not every slot in the
    /// plan. `rotationOffsets` defaults to whatever's actually stored;
    /// pass an explicit map in tests instead of touching the store.
    static func trackedTimelines(
        at position: ProgramClock.Position,
        rotationOffsets: [String: Int] = ProgramProgressStore.shared.rotationOffsets,
        program: ProgramDefinition? = ProgramLibrary.activeProgram()
    ) -> [(label: String, timeline: RotationTimeline)] {
        func entry(_ label: String, _ day: DayPlan, _ rotationID: String) -> (label: String, timeline: RotationTimeline)? {
            guard let slot = day.slots.first(where: { $0.rotation.id == rotationID }) else { return nil }
            return (label, RotationTimeline(slot: slot, at: position, extraOffset: rotationOffsets[rotationID] ?? 0))
        }

        guard let program else { return [] }
        return program.trackedRotations.compactMap { tracked in
            program.day(id: tracked.dayId).flatMap { entry(tracked.label, $0, tracked.slotId) }
        }
    }
}
