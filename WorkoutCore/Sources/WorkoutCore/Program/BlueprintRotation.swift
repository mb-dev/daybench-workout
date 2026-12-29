import Foundation

/// A rep/round prescription for one wave of a rotating slot — "4x4-6" as
/// data instead of a formatted string, plus an optional free-text note
/// (e.g. a bodyweight-test reminder) shown alongside it.
/// One explicitly-shaped set inside a slot — top set vs backoff.
public struct SetShape: Sendable, Equatable {
    public var reps: ClosedRange<Int>
    /// Load as a fraction of the slot's computed working target.
    public var loadFactor: Double?
    public var note: String?

    public init(reps: ClosedRange<Int>, loadFactor: Double? = nil, note: String? = nil) {
        self.reps = reps
        self.loadFactor = loadFactor
        self.note = note
    }
}

/// What must happen in one actual workout before a ranged prescription
/// advances its controlling load. This is authored on the program scheme,
/// not the exercise: the same deadlift can use a ramped top set in a
/// strength block and straight sets in a hypertrophy block.
public enum ProgressionGate: String, Codable, Sendable, Equatable, CaseIterable {
    /// The hardest completed set controls double progression. Existing
    /// programs default here so saved plans and ramped strength work retain
    /// their current behavior.
    case topSet
    /// Every prescribed work set must use the same controlling load and hit
    /// the top of the rep range before load increases or assistance drops.
    case allSets
}

public struct RepScheme: Sendable, Equatable {
    public var rounds: Int
    public var reps: ClosedRange<Int>
    public var note: String?
    /// Rest-pause: the first mini-set's range; `reps` is then the TOTAL
    /// range and the slot emits ONE rest-pause event.
    public var restPauseFirstSet: ClosedRange<Int>?
    /// Explicit per-set shapes (top set + backoff); overrides `rounds`.
    public var setShapes: [SetShape]?
    public var progressionGate: ProgressionGate

    public init(
        rounds: Int,
        reps: ClosedRange<Int>,
        note: String? = nil,
        restPauseFirstSet: ClosedRange<Int>? = nil,
        setShapes: [SetShape]? = nil,
        progressionGate: ProgressionGate = .topSet
    ) {
        self.rounds = rounds
        self.reps = reps
        self.note = note
        self.restPauseFirstSet = restPauseFirstSet
        self.setShapes = setShapes
        self.progressionGate = progressionGate
    }

    /// "4×4–6 · wave 2/4" (plus " · <note>" when set) — the working-round
    /// count and rep range, stamped with which wave of the macrocycle
    /// this is so a lifter can see progression at a glance without
    /// checking the calendar.
    public func repGuidanceText(wave: Int, wavesPerCycle: Int = PeriodizationStructure.classic.wavesPerCycle) -> String {
        let repsText = reps.lowerBound == reps.upperBound
            ? "\(reps.lowerBound)"
            : "\(reps.lowerBound)–\(reps.upperBound)"
        var text = "\(rounds)×\(repsText) · wave \(wave)/\(wavesPerCycle)"
        if let note, !note.isEmpty {
            text += " · \(note)"
        }
        return text
    }
}

/// One rotating slot in a day's blueprint — a fixed ordered pool of
/// exercise variants ("Back Squat → Front Squat → Heavy Split Squat")
/// that advances by absolute wave count and wraps forever. `id` matches
/// the day+slot naming used elsewhere (e.g. "mon-a1") so the resolver
/// and any manual rotation-offset store (the early-rotate trigger in
/// the plan doc) can key off it directly.
public struct SlotRotation: Identifiable, Sendable, Equatable {
    public var id: String
    public var role: String
    public var variants: [String]
    /// Grip metadata aligned by index with `variants`. A repeated exercise
    /// ID can therefore rotate technique without fragmenting history.
    public var variantGrips: [ExerciseGrip?]
    public var cadenceWaves: Int = 1
    /// When true, variants advance on every scheduled occurrence of the
    /// day (a program's "each exercise returns every two weeks") instead of
    /// per wave.
    public var rotatesPerScheduledOccurrence: Bool = false
    /// When true the slot never rotates on its own: it stays on its first
    /// variant until a weekly plan names another exercise from the pool.
    /// The planner counts logged exposures; the calendar does not.
    public var heldUntilPlanned: Bool = false
    public var scheme: RepScheme
    /// Per-wave overrides (keyed 1...4) — most rotations use one `scheme`
    /// for every wave, but e.g. "wave 3 runs the heaviest rep ranges"
    /// needs a different prescription for that wave only.
    public var schemeByWave: [Int: RepScheme] = [:]
    /// Exercise-specific overrides for rotations that mix effort units.
    public var schemeByVariant: [String: RepScheme] = [:]

    /// `variants` must be non-empty — a rotation with nothing to rotate
    /// through is a construction bug, not a runtime condition, so this
    /// fails fast at init rather than silently degrading. `variantID`
    /// below still guards against an empty array defensively, in case a
    /// `var variants` gets mutated to empty after construction.
    public init(
        id: String,
        role: String,
        variants: [String],
        variantGrips: [ExerciseGrip?] = [],
        cadenceWaves: Int = 1,
        rotatesPerScheduledOccurrence: Bool = false,
        heldUntilPlanned: Bool = false,
        scheme: RepScheme,
        schemeByWave: [Int: RepScheme] = [:],
        schemeByVariant: [String: RepScheme] = [:]
    ) {
        precondition(!variants.isEmpty, "SlotRotation '\(id)' needs at least one variant")
        self.id = id
        self.role = role
        self.variants = variants
        self.variantGrips = variants.indices.map { index in
            variantGrips.indices.contains(index) ? variantGrips[index] : nil
        }
        self.cadenceWaves = max(cadenceWaves, 1)
        self.rotatesPerScheduledOccurrence = rotatesPerScheduledOccurrence
        self.heldUntilPlanned = heldUntilPlanned
        self.scheme = scheme
        self.schemeByWave = schemeByWave
        self.schemeByVariant = schemeByVariant
    }

    /// The exercise ID due for a given absolute wave — advances every
    /// `cadenceWaves` waves and wraps around `variants` forever, so the
    /// rotation returns to its first variant every
    /// `variants.count * cadenceWaves` waves. `extraOffset` lets a
    /// caller nudge the rotation manually (the plan doc's early-rotate
    /// trigger: "two consecutive sessions without a logbook beat →
    /// rotate now") without touching the underlying wave math.
    public func variantID(absoluteWave: Int, scheduledOccurrenceIndex: Int = 0, extraOffset: Int = 0) -> String {
        variants[variantIndex(absoluteWave: absoluteWave, scheduledOccurrenceIndex: scheduledOccurrenceIndex, extraOffset: extraOffset)]
    }

    public func grip(absoluteWave: Int, scheduledOccurrenceIndex: Int = 0, extraOffset: Int = 0) -> ExerciseGrip? {
        let index = variantIndex(absoluteWave: absoluteWave, scheduledOccurrenceIndex: scheduledOccurrenceIndex, extraOffset: extraOffset)
        return variantGrips.indices.contains(index) ? variantGrips[index] : nil
    }

    private func variantIndex(absoluteWave: Int, scheduledOccurrenceIndex: Int, extraOffset: Int) -> Int {
        guard !variants.isEmpty else { return 0 }
        if heldUntilPlanned { return 0 }
        let steps = rotatesPerScheduledOccurrence ? scheduledOccurrenceIndex : (absoluteWave / cadenceWaves)
        let rawIndex = steps + extraOffset
        // Swift's `%` can return a negative result for a negative
        // dividend (a negative `extraOffset` in particular); fold it
        // back into 0..<count so this never crashes or returns nil.
        let wrapped = ((rawIndex % variants.count) + variants.count) % variants.count
        return wrapped
    }

    /// The rep/round prescription for a given wave (1...4 within a
    /// macrocycle) — falls back to the rotation's base `scheme` when the
    /// wave has no override.
    public func scheme(forWave wave: Int) -> RepScheme {
        schemeByWave[wave] ?? scheme
    }

    public func scheme(forWave wave: Int, variantID: String) -> RepScheme {
        schemeByVariant[variantID] ?? scheme(forWave: wave)
    }
}
