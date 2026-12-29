import Foundation

public enum WorkoutCategory: String, Codable, Sendable, CaseIterable {
    case strength = "Strength", mobility = "Mobility", cardio = "Cardio"
}

/// How long a tempo phase lasts.
public enum TempoTiming: Equatable, Sendable {
    /// A fixed number of seconds, counted down on screen.
    case fixed(seconds: Int)
    /// A range the user dials in before the phase starts — like logging
    /// weight before a set. Starts at `min`; the value actually chosen
    /// gets recorded, same as a rep count.
    case adjustable(min: Int, max: Int)
    /// No visual countdown — the phase lasts exactly as long as it takes
    /// to speak the step's label aloud, then moves on automatically.
    case spoken

    /// Seconds the phase counts down on autopilot (an adjustable phase
    /// runs its maximum); `nil` for a spoken phase, which has no countdown.
    public var countdownSeconds: Int? {
        switch self {
        case .fixed(let seconds): return seconds
        case .adjustable(_, let max): return max
        case .spoken: return nil
        }
    }
}

/// One named step in a tempo-driven rep, e.g. "Press Down" for 3–8s or a
/// fixed "Rest" for 5s. Exercises define their own ordered list of these —
/// nothing assumes a universal Up/Hold/Down/Wait shape, since real rep
/// patterns (a six-phase contract-and-relax, say) don't all fit one.
/// Something said once, part-way through a fixed step: "Ease deeper" two
/// thirds into a passive hold.
public struct TempoCallout: Equatable, Sendable {
    /// Seconds into the step at which it is spoken.
    public var afterSeconds: Int
    public var text: String

    public init(afterSeconds: Int, text: String) {
        self.afterSeconds = afterSeconds
        self.text = text
    }
}

public struct TempoStep: Equatable, Identifiable, Sendable {
    public var id: String
    public var label: String
    public var timing: TempoTiming
    /// Recovery that belongs between repetitions, not after the final one.
    public var betweenRepsOnly: Bool
    /// Spoken once each at their second of a fixed step.
    public var callouts: [TempoCallout] = []

    public static func fixed(
        _ label: String,
        seconds: Int,
        betweenRepsOnly: Bool = false,
        callouts: [TempoCallout] = []
    ) -> TempoStep {
        TempoStep(
            id: label.slug,
            label: label,
            timing: .fixed(seconds: seconds),
            betweenRepsOnly: betweenRepsOnly,
            callouts: callouts
        )
    }
    public static func adjustable(_ label: String, min: Int, max: Int, betweenRepsOnly: Bool = false) -> TempoStep {
        TempoStep(id: label.slug, label: label, timing: .adjustable(min: min, max: max), betweenRepsOnly: betweenRepsOnly)
    }
    public static func spoken(_ label: String, betweenRepsOnly: Bool = false) -> TempoStep {
        TempoStep(id: label.slug, label: label, timing: .spoken, betweenRepsOnly: betweenRepsOnly)
    }
}

/// A rep pattern: an ordered list of named phases, repeated `repetitions`
/// times. Not mobility-specific — any exercise can be driven by a tempo.
public struct ExerciseTempo: Equatable, Sendable {
    public var steps: [TempoStep]
    /// The rep count to run — either a fixed number, or `repRange` is set
    /// and this is just the starting/fallback value (the range's lower
    /// bound) shown before the user dials in their actual choice.
    public var repetitions: Int
    /// When set, the exercise starts by asking the user to pick a rep
    /// count in this range (like a program's "6-10 reps") instead of
    /// running a fixed count — the same "dial it in, then it's logged"
    /// pattern already used for adjustable tempo phase durations.
    public var repRange: ClosedRange<Int>?

    /// Convenience for the common fixed-duration Up→Hold→Down→Wait shape.
    /// Phases with a duration of 0 are omitted — an exercise with no
    /// `wait` simply has no wait phase rather than a zero-length one.
    public init(upSeconds: Int = 0, holdSeconds: Int = 0, downSeconds: Int = 0, waitSeconds: Int = 0, repetitions: Int, repRange: ClosedRange<Int>? = nil) {
        self.steps = [
            upSeconds > 0 ? TempoStep.fixed("Up", seconds: upSeconds) : nil,
            holdSeconds > 0 ? TempoStep.fixed("Hold", seconds: holdSeconds) : nil,
            downSeconds > 0 ? TempoStep.fixed("Down", seconds: downSeconds) : nil,
            waitSeconds > 0 ? TempoStep.fixed("Wait", seconds: waitSeconds) : nil,
        ].compactMap { $0 }
        self.repetitions = repRange?.lowerBound ?? repetitions
        self.repRange = repRange
    }

    /// Custom phase order/timing, e.g. a mix of spoken and adjustable phases.
    public init(steps: [TempoStep], repetitions: Int, repRange: ClosedRange<Int>? = nil) {
        self.steps = steps
        self.repetitions = repRange?.lowerBound ?? repetitions
        self.repRange = repRange
    }

    public var totalTargetSeconds: Int {
        steps.reduce(0) { total, step in
            let occurrences = step.betweenRepsOnly ? max(repetitions - 1, 0) : repetitions
            switch step.timing {
            case .fixed(let seconds):
                return total + (seconds * occurrences)
            case .adjustable(let min, _):
                return total + (min * occurrences)
            case .spoken:
                return total
            }
        }
    }

    /// A human-readable prescription derived from this tempo's actual
    /// shape — never the raw `(reps, totalSeconds)` tuple text a naive
    /// concatenation produces. Three shapes, in order:
    /// - A single untimed/one-phase hold: "hold 45 s" (or "hold 45-60 s").
    /// - A fixed multi-rep contract/relax cycle: "5 × (3 s contract +
    ///   3 s relax)", named from the step labels themselves.
    /// - A rep-range drill: "6-8 reps", plus "· 3-1-1-2 tempo" when
    ///   there's more than one timed phase to name a tempo string from.
    /// `" / side"` is appended when `perSide` is set.
    public func prescriptionText(perSide: Bool) -> String {
        let sideSuffix = perSide ? " / side" : ""

        if repRange == nil, repetitions == 1, steps.count == 1, let step = steps.first {
            switch step.timing {
            case .fixed(let seconds):
                return (seconds >= 60 ? "hold \(seconds.holdText)" : "hold \(seconds) s") + sideSuffix
            case .adjustable(let min, let max):
                return "hold \(min)-\(max) s" + sideSuffix
            case .spoken:
                return step.label
            }
        }

        if let repRange {
            let repsText = repRange.lowerBound == repRange.upperBound
                ? "\(repRange.lowerBound) reps"
                : "\(repRange.lowerBound)-\(repRange.upperBound) reps"
            let tempoDigits = steps.compactMap { step -> String? in
                switch step.timing {
                case .fixed(let seconds): "\(seconds)"
                case .adjustable(let min, _): "\(min)"
                case .spoken: nil
                }
            }
            guard tempoDigits.count > 1 else { return repsText + sideSuffix }
            return "\(repsText) · \(tempoDigits.joined(separator: "-")) tempo" + sideSuffix
        }

        if repetitions > 1, !steps.isEmpty {
            let phaseText = steps.compactMap { step -> String? in
                switch step.timing {
                case .fixed(let seconds): "\(seconds) s \(step.label.lowercased())"
                case .adjustable(let min, _): "\(min) s \(step.label.lowercased())"
                case .spoken: nil
                }
            }.joined(separator: " + ")
            guard !phaseText.isEmpty else { return "\(repetitions) reps" + sideSuffix }
            return "\(repetitions) × (\(phaseText))" + sideSuffix
        }

        return "\(max(repetitions, 1)) rep\(repetitions == 1 ? "" : "s")" + sideSuffix
    }
}

public struct MeasurementSpec: Equatable, Sendable {
    public var id: String
    public var label: String
    public var unit: String
    public var prompt: String
    public var range: ClosedRange<Double>
    public var higherIsBetter: Bool?
    /// The quick-step quantum for this measurement's ±steppers/keypad
    /// hop: defaults to ±0.5 for inches, ±1 for seconds, ±5 for degrees
    /// (`05-field-specimens.html`'s per-unit quanta), inferred from
    /// `unit` when not given explicitly. Subjective 0-10/1-5 scales are
    /// dots in the UI, not steppers — `step` is unused for those.
    public var step: Double
    /// what the two ends of `range` actually MEAN
    /// in plain language — "elbow bends or the stick twists" is a lot
    /// more useful standing in a gym than a bare "0°." `nil` on both means
    /// there is no anchor point and the raw number is all there is.
    public var minLabel: String?
    public var maxLabel: String?
    /// A check that is the point of the drill (a before/after touch
    /// point): its value is asked for and logged every session, not only
    /// in a test week or at a checkpoint.
    public var everySession: Bool

    public init(
        id: String? = nil,
        label: String,
        unit: String,
        prompt: String,
        range: ClosedRange<Double> = 0...999,
        higherIsBetter: Bool? = nil,
        step: Double? = nil,
        minLabel: String? = nil,
        maxLabel: String? = nil,
        everySession: Bool = false
    ) {
        self.id = id ?? label.slug
        self.label = label
        self.unit = unit
        self.prompt = prompt
        self.range = range
        self.higherIsBetter = higherIsBetter
        self.step = step ?? Self.defaultStep(forUnit: unit)
        self.minLabel = minLabel
        self.maxLabel = maxLabel
        self.everySession = everySession
    }

    /// Whether this measurement is taken in a session of `plan`.
    public func isTaken(in plan: SessionPlan) -> Bool {
        everySession || plan.isTestWeek
    }

    private static func defaultStep(forUnit unit: String) -> Double {
        switch unit {
        case "in": 0.5
        case "sec": 1
        case "deg": 5
        default: 1
        }
    }
}

/// How an `alternatesSides` drill sequences its L/R passes — see
/// `ExerciseSpec.sideOrdering`.
///
/// General principle for picking one when adding a drill: alternate when
/// switching sides is free — a standing arm drill where you just swap
/// which hand is working costs nothing to re-set up, so alternating keeps
/// both sides warm and the set moving. Block when switching costs real
/// setup — repositioning a kneeling stretch or a floss wrap takes
/// real time, so paying that cost once per side beats paying it every
/// single rep. An exercise that states its side order keeps it; this
/// setup-cost heuristic is the fallback.
