import Foundation

/// A logged set reduced to the fields needed to select a session's top
/// set without relying on round number or completion order.
public struct ProgressionSetCandidate: Equatable, Sendable {
    public var load: Double
    public var assistance: Double
    public var effort: Double

    public init(load: Double = 0, assistance: Double = 0, effort: Double) {
        self.load = load
        self.assistance = assistance
        self.effort = effort
    }
}

public enum ExerciseProgression {
    /// Selects the hardest completed set. This deliberately does not assume
    /// that a planned final round happened: if only two rounds were logged,
    /// the harder of those two becomes the top set for next time.
    public static func topSetIndex(
        in candidates: [ProgressionSetCandidate],
        type: ExerciseProgressionType
    ) -> Int? {
        guard !candidates.isEmpty else { return nil }
        if type == .none { return 0 }
        return candidates.indices.max { lhs, rhs in
            rank(candidates[lhs], type: type) < rank(candidates[rhs], type: type)
        }
    }

    /// Shapes a computed top-set target into an ascending three-round
    /// exposure. Round 4+ is a backoff profile rather than a delayed top set.
    /// Load-progressed lifts ramp in load, with the ramp rounds at the bottom of
    /// the rep range; assistance and effort lifts ramp in their own axis only.
    public static func target(
        _ topSetTarget: SlotTarget,
        forRound round: Int,
        type: ExerciseProgressionType,
        input: SlotProgressionInput
    ) -> SlotTarget {
        var target = topSetTarget
        switch type {
        case .load:
            guard let load = target.loadValue else { return target }
            if let step = input.minimumRampStep, round < 4 {
                target.loadValue = spacedRampLoad(top: load, round: round, step: step, input: input)
            } else {
                let factor: Double
                switch round {
                case ...1: factor = 0.85
                case 2: factor = 0.93
                case 3: factor = 1.0
                default: factor = 0.88
                }
                target.loadValue = snapped(load * factor, input: input)
            }
            // Ramp rounds are full work sets at the bottom of the range;
            // only the top set (round 3) chases reps. Backoffs keep the
            // computed reps.
            if case .rangedEffort(let range) = input.kind, round < 3 {
                target.effortValue = range.lowerBound
            }

        case .assistance:
            guard let assistance = target.loadValue else { return target }
            let easierSteps: Double
            switch round {
            case ...1: easierSteps = 2
            case 2: easierSteps = 1
            case 3: easierSteps = 0
            default: easierSteps = 1
            }
            target.loadValue = max(input.minimumLoad, assistance + easierSteps * input.loadStep)

        case .effort:
            guard let effort = target.effortValue else { return target }
            let easierSteps: Double
            switch round {
            case ...1: easierSteps = 2
            case 2: easierSteps = 1
            case 3: easierSteps = 0
            default: easierSteps = 1
            }
            let floor: Double
            if case .rangedEffort(let range) = input.kind {
                floor = range.lowerBound
            } else {
                floor = 0
            }
            target.effortValue = max(floor, effort - easierSteps * input.effortStep)

        case .none:
            break
        }
        return target
    }

    /// Ramp loads built top-down so each round is at least `step` below the
    /// next: round 2 is 93% of the top (or one step under it, if lower),
    /// round 1 is 85% (or one step under round 2). Snapped to real options
    /// and floored at `minimumLoad`; a floor collision repeats the load,
    /// which needs no plate change.
    private static func spacedRampLoad(top: Double, round: Int, step: Double, input: SlotProgressionInput) -> Double {
        guard round < 3 else { return top }
        func spaced(_ percentage: Double, above: Double) -> Double {
            let raw = min(snapped(top * percentage, input: input), above - step)
            return snapped(max(input.minimumLoad, raw), input: input)
        }
        let second = spaced(0.93, above: top)
        return round == 2 ? second : spaced(0.85, above: second)
    }

    private static func snapped(_ raw: Double, input: SlotProgressionInput) -> Double {
        input.loadOptions == nil
            ? rounded(raw, step: input.roundLoadStep, minimum: input.minimumLoad)
            : LoadOptionSelector.nearest(to: max(input.minimumLoad, raw), options: input.loadOptions)
    }

    private static func rank(_ candidate: ProgressionSetCandidate, type: ExerciseProgressionType) -> (Double, Double) {
        switch type {
        case .load:
            return (candidate.load, candidate.effort)
        case .assistance:
            return (candidate.load - candidate.assistance, candidate.effort)
        case .effort:
            return (candidate.effort, candidate.load - candidate.assistance)
        case .none:
            return (0, 0)
        }
    }

    private static func rounded(_ value: Double, step: Double, minimum: Double) -> Double {
        guard step > 0 else { return max(minimum, value) }
        return max(minimum, (value / step).rounded() * step)
    }
}
