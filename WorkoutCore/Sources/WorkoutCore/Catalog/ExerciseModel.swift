import Foundation

/// How a per-side exercise sequences its passes — one field where two
/// (`alternatesSides` + `SideOrdering`) used to travel together.
/// `.alternating` when switching sides is free (a standing arm drill);
/// `.blocked` when re-setting up per side costs real time (a kneeling
/// stretch); `.bilateral` for everything done with both sides at
/// once.
public enum SideMode: String, Sendable, Equatable, Codable {
    case bilateral
    case alternating
    case blocked

    public var isPerSide: Bool { self != .bilateral }
}

/// How an exercise builds toward and identifies its session top set.
/// The profile owns round-to-round shaping; programs only decide how
/// many exposures fit in the session.
public enum ExerciseProgressionType: String, Sendable, Equatable, Codable {
    /// Increase external load across rounds; the heaviest completed set
    /// is the session top set.
    case load
    /// Reduce quantified assistance (or add external load) across rounds;
    /// the hardest relative-load set is the session top set.
    case assistance
    /// Increase reps, seconds, or distance across rounds at the same load.
    case effort
    /// No computed strength progression (mobility, cardio, technique).
    case none

}

/// A range the program re-measures in test weeks, and how its chip reads.
public struct ExerciseBenchmark: Codable, Sendable, Equatable {
    public var label: String
    public var order: Int

    public init(label: String, order: Int) {
        self.label = label
        self.order = order
    }
}

/// The body region a flexibility drill doses. v3 prescribes mobility in
/// minutes per region per week, so every drill that counts toward a
/// region's target carries one; exercises that dose no region leave it
/// `nil`. Raw values are the file spelling.
public enum BodyRegion: String, Sendable, Equatable, Codable, CaseIterable {
    case hamstrings
    case latsShoulders = "lats-shoulders"
    case calves
    case hipFlexors = "hip-flexors"
    case hipRotators = "hip-rotators"
    case adductors
}

/// THE exercise model — strength, mobility, and cardio content are all
/// this one shape, differing only in which fields they carry: a barbell
/// squat is `effortUnit: .reps` + a total-load field; a kneeling stretch is
/// a tempo + a measurement + `.blocked` sides; a ride is a timed exercise
/// prescription placed by the plan. Replaces the former
/// `ExerciseOption`/`ExerciseSpec`/`CatalogExercise`/
/// `ExerciseCatalogContext` quartet.
public struct Exercise: Identifiable, Sendable, Equatable {
    /// Stable forever — logged history joins on it.
    public let id: String
    public var name: String
    public var patternID: String
    /// Movement pattern ("Squat", "Hinge") or body area ("Pike", "Hip").
    public var pattern: String
    /// Display grouping only — the engine never branches on it.
    public var category: WorkoutCategory
    public var equipment: [Equipment]
    /// True when performing the movement lifts the athlete's own body
    /// (chin-ups, dips, single-leg calf raise) — feeds the
    /// relative-strength continuum's membership.
    public var movesBodyweight: Bool
    public var demoURL: String?
    /// Long "how do I actually do this" execution text.
    public var howTo: String?
    /// Wave/preference authoring note ("Wave 2 - unilateral, standing").
    public var authorNote: String?
    /// Short working cue spoken/shown during the exercise.
    public var cue: String?
    public var notePrompt: String?
    public var effortUnit: ExerciseEffortUnit
    public var progressionType: ExerciseProgressionType
    /// The load fields this exercise logs — empty for pure bodyweight.
    public var load: [ExerciseLoadInput]
    /// Ordered technique/leverage choices logged under one exercise
    /// identity. An option can reveal a conditional load field.
    public var progressionOptions: [ExerciseProgressionOption]
    /// Phase-driven execution; `nil` means free execution (an ordinary
    /// strength set).
    public var tempo: ExerciseTempo?
    /// Fixed-duration execution. A bike interval, carries-for-time, or
    /// future timed machine effort all use the same property; target
    /// ranges and recorded metrics decide the UI.
    public var durationSeconds: Int?
    public var target: ExerciseTarget?
    public var metrics: [ExerciseMetric]
    public var sides: SideMode
    public var measurement: MeasurementSpec?
    public var setRange: ClosedRange<Int>?
    public var evidence: ExerciseEvidence
    /// Round-cycled position variations ("Neutral", "Turned In", ...).
    public var roundVariations: [String]?
    /// The region this drill's logged time counts toward in the weekly
    /// mobility dose; `nil` for work that doses none.
    public var region: BodyRegion?
    public var benchmark: ExerciseBenchmark?

    public init(
        id: String,
        name: String,
        patternID: String? = nil,
        pattern: String,
        category: WorkoutCategory,
        equipment: [Equipment] = [],
        movesBodyweight: Bool = false,
        demoURL: String? = nil,
        howTo: String? = nil,
        authorNote: String? = nil,
        cue: String? = nil,
        notePrompt: String? = nil,
        effortUnit: ExerciseEffortUnit = .reps,
        progressionType: ExerciseProgressionType = .none,
        load: [ExerciseLoadInput] = [],
        progressionOptions: [ExerciseProgressionOption] = [],
        tempo: ExerciseTempo? = nil,
        durationSeconds: Int? = nil,
        target: ExerciseTarget? = nil,
        metrics: [ExerciseMetric] = [],
        sides: SideMode = .bilateral,
        measurement: MeasurementSpec? = nil,
        setRange: ClosedRange<Int>? = nil,
        evidence: ExerciseEvidence? = nil,
        roundVariations: [String]? = nil,
        region: BodyRegion? = nil,
        benchmark: ExerciseBenchmark? = nil,
    ) {
        self.id = id
        self.name = name
        self.patternID = patternID ?? pattern.slug
        self.pattern = pattern
        self.category = category
        self.equipment = equipment
        self.movesBodyweight = movesBodyweight
        self.demoURL = demoURL
        self.howTo = howTo
        self.authorNote = authorNote
        self.cue = cue
        self.notePrompt = notePrompt
        self.effortUnit = effortUnit
        self.progressionType = progressionType
        self.load = load
        self.progressionOptions = progressionOptions
        self.tempo = tempo
        self.durationSeconds = durationSeconds
        self.target = target
        self.metrics = metrics
        self.sides = sides
        self.measurement = measurement
        self.setRange = setRange
        self.evidence = evidence ?? .placeholder(pattern: pattern)
        self.roundVariations = roundVariations
        self.region = region
        self.benchmark = benchmark
    }

    /// Whether a logged occurrence carries load fields at all.
    public var tracksWeight: Bool { !load.isEmpty }

    public func progressionOption(id: String?) -> ExerciseProgressionOption? {
        guard let id else { return nil }
        return progressionOptions.first { $0.id == id }
    }

    /// Base load fields plus the field revealed by the selected ordered
    /// progression option, without duplicating a field already present.
    public func loadFields(forProgressionOptionID optionID: String?, base: [ExerciseLoadInput]? = nil) -> [ExerciseLoadInput] {
        var fields = base ?? load
        if let conditional = progressionOption(id: optionID)?.load,
           !fields.contains(where: { $0.id == conditional.id }) {
            fields.append(conditional)
        }
        return fields
    }

    /// Whether an occurrence logs a real set with fields
    /// rather than a plain completion entry — any loaded exercise, and
    /// any free-execution one.
    public var logsAsSet: Bool { durationSeconds == nil && (!load.isEmpty || tempo == nil) }

    /// Whether everything the movement needs is in `inventory`; `Gym.canDo`
    /// is what the app asks.
    public func isHomeCompatible(inventory: Set<Equipment>) -> Bool {
        equipment.isSubset(ofInventory: inventory)
    }

    /// The resolved position for a given 1-based circuit round — round 1
    /// is index 0, wrapping via modulo. `nil` when this exercise has no
    /// round-varying position.
    public func roundVariation(forRound round: Int) -> String? {
        guard let roundVariations, !roundVariations.isEmpty else { return nil }
        let index = max(0, round - 1) % roundVariations.count
        return roundVariations[index]
    }

    /// Human-readable prescription derived from the tempo shape — see
    /// `ExerciseTempo.prescriptionText(perSide:)`. `nil` for a
    /// free-execution exercise (its prescription is the plan's scheme).
    public var humanizedPrescriptionText: String? {
        tempo?.prescriptionText(perSide: sides.isPerSide)
    }

    public func localizedAuthorNote(displayUnit: WeightUnit = .current) -> String? {
        authorNote.map { WeightUnit.localizedAuthoredText($0, displayUnit: displayUnit) }
    }

    public func localizedCue(displayUnit: WeightUnit = .current) -> String? {
        cue.map { WeightUnit.localizedAuthoredText($0, displayUnit: displayUnit) }
    }

    public func localizedHowTo(displayUnit: WeightUnit = .current) -> String? {
        howTo.map { WeightUnit.localizedAuthoredText($0, displayUnit: displayUnit) }
    }
}

public extension Exercise {
    /// Whether the logged weight is one of the two dumbbells held, so the
    /// number says "each". The catalog lists dumbbells without a count; a
    /// move done with one says so in its name, or can also take a kettlebell.
    var logsOneOfTwoDumbbells: Bool {
        guard equipment.contains(.dumbbell), !equipment.contains(.kettlebell) else { return false }
        let oneWeight = ["single", "one-arm", "one arm", "1-arm", "goblet", "pullover", "overhead dumbbell triceps",
                         "elbow-on-knee", "supported dumbbell split"]
        let name = name.lowercased()
        return !oneWeight.contains { name.contains($0) } || name.contains("single-leg")
    }
}
