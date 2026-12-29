import Foundation

/// One historical exposure to a slot — enough to run double progression
/// against. `loadValue` is the slot's controlling load in the field's own
/// unit (total/added/iron/air load, or raw assistance amount — sign
/// convention doesn't matter here, `SlotLoadDirection` says whether more or
/// less of it is progress). `effortValue` is reps/seconds/meters, whatever
/// the slot's effort unit is. `nil` loadValue means the slot has no load
/// input at all (a bodyweight rep-range slot like the back extension).
public struct SlotExposureRecord: Equatable, Sendable {
    public var date: Date
    public var loadValue: Double?
    public var effortValue: Double

    public init(date: Date, loadValue: Double?, effortValue: Double) {
        self.date = date
        self.loadValue = loadValue
        self.effortValue = effortValue
    }
}

/// Fallback reference used only when there is no exposure history at all
/// for this slot — a fresh rotation into it, or the exercise's first-ever
/// appearance. `isSameExercise` distinguishes "last time you did exactly
/// this exercise" (rare on day one, common after a rotation returns) from
/// "the best result any variant of this movement pattern has produced"
/// (`bestPattern`), so the engine can report which kind of guess it made.
public struct SlotFallbackReference: Equatable, Sendable {
    public var loadValue: Double?
    public var effortValue: Double?
    public var isSameExercise: Bool

    public init(loadValue: Double? = nil, effortValue: Double? = nil, isSameExercise: Bool = true) {
        self.loadValue = loadValue
        self.effortValue = effortValue
        self.isSameExercise = isSameExercise
    }
}

/// How a slot's target progresses session to session.
public enum SlotProgressionKind: Equatable, Sendable {
    /// Effort (reps/seconds) is prescribed within a range. The target
    /// beats the last exposure's effort by one effort-step; reaching the
    /// top of the range adds one load-step and resets effort to the
    /// bottom (classic double progression). Used by every rep-ranged
    /// strength/assistance/bodyweight slot.
    case rangedEffort(ClosedRange<Double>)
    /// No rep-range/load interplay: the target is "beat the last
    /// exposure's number by one effort-step," load held constant. Used by
    /// carries (distance) and fixed-duration holds.
    case directEffort
}

/// Whether more of the controlling load value is progress. `.assistance()`
/// load inputs are `.lessIsProgress` — bodyweight minus assistance is the
/// real score, so a *smaller* assistance number means a stronger lifter.
/// Every other load input is `.moreIsProgress`.
public enum SlotLoadDirection: Equatable, Sendable {
    case moreIsProgress
    case lessIsProgress
}

/// Selection helpers for a machine's discrete pin/dial values. Keeping this
/// math in WorkoutCore lets both session-to-session progression and the
/// round-profile shaper land on the same physical settings.
public enum LoadOptionSelector {
    public static func values(_ options: [Double]?) -> [Double] {
        Array(Set(options ?? [])).sorted()
    }

    public static func nearest(to desired: Double, options: [Double]?) -> Double {
        let values = values(options)
        return values.min { lhs, rhs in
            let lhsDistance = abs(lhs - desired)
            let rhsDistance = abs(rhs - desired)
            if lhsDistance == rhsDistance { return lhs < rhs }
            return lhsDistance < rhsDistance
        } ?? desired
    }

    public static func next(
        after current: Double,
        direction: SlotLoadDirection,
        options: [Double]?,
        minimum: Double
    ) -> Double? {
        let values = values(options)
        guard !values.isEmpty else { return nil }
        switch direction {
        case .moreIsProgress:
            return values.first(where: { $0 > current + 0.001 })
        case .lessIsProgress:
            return values.last(where: { $0 < current - 0.001 })
                ?? (minimum < current - 0.001 ? minimum : nil)
        }
    }
}

/// Everything the engine needs to compute one slot's target for today.
/// Pure data — the caller (SessionViewModel/UI) is responsible for reading
/// the catalog descriptors and logged history into this shape.
public struct SlotProgressionInput: Sendable {
    public var kind: SlotProgressionKind
    public var loadDirection: SlotLoadDirection
    /// True when this slot has a load input at all (false for a pure
    /// bodyweight rep-range slot like the back extension).
    public var hasLoad: Bool
    /// The field's step quantum for load, e.g. 10 lb for a barbell total,
    /// 5 lb for assistance, 1 for an air-pressure dial.
    public var loadStep: Double
    /// Round-profile targets can use a finer loading quantum than the
    /// session-to-session progression step. Discrete barbell and machine
    /// inventories use `loadOptions` below for exact physical settings.
    public var roundLoadStep: Double
    /// Physically selectable values for a machine-specific load field.
    /// Nil keeps ordinary step-based progression; when present, progression
    /// advances to the next real setting and round targets snap to this list.
    public var loadOptions: [Double]?
    /// The effort field's step quantum: 1 rep, 5 m, 5 sec.
    public var effortStep: Double
    /// Floor the load can never progress or regress below (e.g. 0 for
    /// assistance, an empty bar's weight for a barbell total).
    public var minimumLoad: Double
    /// For `.lessIsProgress` slots only — available to consumers that
    /// want the relative-strength score (bodyweight minus assistance).
    /// The workout target itself always leads with the actionable machine
    /// setting, so the athlete never has to derive assistance from a score.
    public var bodyWeight: Double?
    public var loadUnitLabel: String
    public var effortUnitLabel: String
    /// This slot's full exposure history — any order, the engine sorts.
    public var history: [SlotExposureRecord]
    public var fallback: SlotFallbackReference
    /// "Today", for the layoff rule (`LayoffRule`). Nil switches the rule
    /// off, so pure progression math can be exercised without a date.
    public var asOf: Date?
    /// Calendar the layoff day count is made in — device-local in the app,
    /// pinned in tests.
    public var calendar: Calendar
    /// Smallest gap between consecutive ramp-round loads, for equipment
    /// where a small step can't be built by adding to what is loaded (a
    /// barbell: plates only go on, they are not swapped between sets).
    /// Nil spaces ramp rounds by percentage only.
    public var minimumRampStep: Double?

    public init(
        kind: SlotProgressionKind,
        loadDirection: SlotLoadDirection = .moreIsProgress,
        hasLoad: Bool,
        loadStep: Double = 5,
        roundLoadStep: Double? = nil,
        loadOptions: [Double]? = nil,
        effortStep: Double = 1,
        minimumLoad: Double = 0,
        bodyWeight: Double? = nil,
        loadUnitLabel: String = "lb",
        effortUnitLabel: String = "reps",
        history: [SlotExposureRecord] = [],
        fallback: SlotFallbackReference = SlotFallbackReference(),
        asOf: Date? = nil,
        calendar: Calendar = .current,
        minimumRampStep: Double? = nil
    ) {
        self.kind = kind
        self.loadDirection = loadDirection
        self.hasLoad = hasLoad
        self.loadStep = loadStep
        self.roundLoadStep = roundLoadStep ?? loadStep
        let normalizedOptions = LoadOptionSelector.values(loadOptions)
        self.loadOptions = normalizedOptions.isEmpty ? nil : normalizedOptions
        self.effortStep = effortStep
        self.minimumLoad = minimumLoad
        self.bodyWeight = bodyWeight
        self.loadUnitLabel = loadUnitLabel
        self.effortUnitLabel = effortUnitLabel
        self.history = history
        self.fallback = fallback
        self.asOf = asOf
        self.calendar = calendar
        self.minimumRampStep = minimumRampStep
    }
}

/// Where a computed target came from — distinguishes a real "beat the
/// logbook" prescription from a first-exposure guess.
public enum SlotTargetSource: Equatable, Sendable {
    case doubleProgression
    case lastSame
    case bestPattern
    /// The coach's suggested starting load from the week plan, used only
    /// when nothing could be computed from the logbook.
    case coach
    /// A fixed weight from a coach workout: the target as sent, whatever
    /// the logbook says.
    case prescribed
    case empty
}

public struct SlotTarget: Equatable, Sendable {
    public var loadValue: Double?
    public var effortValue: Double?
    public var source: SlotTargetSource
    /// The concrete load field this target belongs to when an exercise can
    /// move between modes (assistance → bodyweight → added load).
    public var loadFieldID: String?

    public init(loadValue: Double?, effortValue: Double?, source: SlotTargetSource, loadFieldID: String? = nil) {
        self.loadValue = loadValue
        self.effortValue = effortValue
        self.source = source
        self.loadFieldID = loadFieldID
    }
}

/// Tri-state judgment of a logged result against its target — Liftosaur's
/// green/yellow/red, honoring `higherIsBetter` for measurements that
/// invert (knee height, tension scales).
public enum SlotJudgment: String, Sendable, Equatable {
    case beat
    case matched
    case missed
}

/// Computes today's target for one slot from its logged history — the
/// core of "the app already knows what you should do next; put that
/// knowledge in front of the athlete instead of an empty field." Pure
/// math, no SwiftData/ModelContainer dependency, so it's covered by unit
/// tests and shared verbatim by the phone and watch targets.
public enum SlotTargetEngine {

    // MARK: - Target

    public static func target(for input: SlotProgressionInput) -> SlotTarget {
        let sortedHistory = input.history.sorted { $0.date < $1.date }
        guard let last = sortedHistory.last else {
            return fallbackTarget(input: input)
        }

        switch LayoffRule.stage(lastExposure: last.date, asOf: input.asOf, calendar: input.calendar) {
        case .none:
            break
        case .hold:
            return layoffHoldTarget(last: last, input: input)
        case .reset:
            return SlotTarget(loadValue: nil, effortValue: nil, source: .empty)
        }

        switch input.kind {
        case .rangedEffort(let range):
            if last.effortValue < range.upperBound {
                let nextEffort = min(max(last.effortValue + input.effortStep, range.lowerBound), range.upperBound)
                let heldLoad = last.loadValue.map {
                    LoadOptionSelector.nearest(to: $0, options: input.loadOptions)
                }
                return SlotTarget(loadValue: input.hasLoad ? heldLoad : nil, effortValue: nextEffort, source: .doubleProgression)
            } else {
                guard input.hasLoad, let lastLoad = last.loadValue else {
                    // No load to progress (pure bodyweight rep-range slot)
                    // — hold at the top of the range, still a beat target
                    // relative to anything under it.
                    return SlotTarget(loadValue: nil, effortValue: range.upperBound, source: .doubleProgression)
                }
                if let options = input.loadOptions {
                    guard let nextLoad = LoadOptionSelector.next(
                        after: lastLoad,
                        direction: input.loadDirection,
                        options: options,
                        minimum: input.minimumLoad
                    ) else {
                        let heldLoad = LoadOptionSelector.nearest(to: lastLoad, options: options)
                        return SlotTarget(loadValue: heldLoad, effortValue: range.upperBound, source: .doubleProgression)
                    }
                    return SlotTarget(loadValue: nextLoad, effortValue: range.lowerBound, source: .doubleProgression)
                }
                let nextLoad = step(lastLoad, step: input.loadStep, direction: input.loadDirection, minimum: input.minimumLoad)
                return SlotTarget(loadValue: nextLoad, effortValue: range.lowerBound, source: .doubleProgression)
            }
        case .directEffort:
            let nextEffort = last.effortValue + input.effortStep
            let heldLoad = last.loadValue.map {
                LoadOptionSelector.nearest(to: $0, options: input.loadOptions)
            }
            return SlotTarget(loadValue: input.hasLoad ? heldLoad : nil, effortValue: nextEffort, source: .doubleProgression)
        }
    }

    /// A few weeks away: repeat the last load without progressing it and
    /// rebuild from the bottom of the range (direct-effort slots repeat the
    /// last number instead of beating it).
    private static func layoffHoldTarget(last: SlotExposureRecord, input: SlotProgressionInput) -> SlotTarget {
        let heldLoad = last.loadValue.map {
            LoadOptionSelector.nearest(to: $0, options: input.loadOptions)
        }
        let effort: Double
        switch input.kind {
        case .rangedEffort(let range): effort = range.lowerBound
        case .directEffort: effort = last.effortValue
        }
        return SlotTarget(loadValue: input.hasLoad ? heldLoad : nil, effortValue: effort, source: .doubleProgression)
    }

    private static func fallbackTarget(input: SlotProgressionInput) -> SlotTarget {
        guard let effort = input.fallback.effortValue else {
            return SlotTarget(loadValue: nil, effortValue: nil, source: .empty)
        }
        let source: SlotTargetSource = input.fallback.isSameExercise ? .lastSame : .bestPattern
        let load = input.fallback.loadValue.map {
            LoadOptionSelector.nearest(to: $0, options: input.loadOptions)
        }
        let targetEffort: Double
        switch input.kind {
        case .rangedEffort(let range):
            // A reference from another exercise or prescription is not
            // necessarily inside today's programmed effort range.
            targetEffort = min(max(effort, range.lowerBound), range.upperBound)
        case .directEffort:
            targetEffort = effort
        }
        return SlotTarget(loadValue: load, effortValue: targetEffort, source: source)
    }

    /// One load-step in the direction of progress: up for `.moreIsProgress`
    /// (heavier is stronger), down for `.lessIsProgress` (less assistance
    /// is stronger), clamped at `minimum`.
    private static func step(_ value: Double, step: Double, direction: SlotLoadDirection, minimum: Double) -> Double {
        switch direction {
        case .moreIsProgress:
            return max(minimum, value + step)
        case .lessIsProgress:
            return max(minimum, value - step)
        }
    }

    // MARK: - Judgment

    /// `higherIsBetter: false` inverts the comparison — for measurements
    /// where a smaller number is the win (knee height,
    /// tension scales) or for a raw assistance value judged directly
    /// rather than through its bodyweight-adjusted score.
    public static func judge(loggedValue: Double, targetValue: Double, higherIsBetter: Bool = true) -> SlotJudgment {
        if loggedValue == targetValue { return .matched }
        let beat = higherIsBetter ? loggedValue > targetValue : loggedValue < targetValue
        return beat ? .beat : .missed
    }

    // MARK: - Display

    /// "beat 115×5" (ranged strength), "beat 12" (bodyweight ranged),
    /// "assist 45 lb × 4 reps" (assistance), "70 lb × 35 m" (direct-effort carry),
    /// "40 sec" (direct-effort duration, no load) — see
    /// `05-field-specimens.html`. Empty string when there's no target at
    /// all (`.empty` source, brand-new exercise with no fallback).
    public static func displayText(
        for target: SlotTarget,
        input: SlotProgressionInput,
        marksLogbookAttempt: Bool = true
    ) -> String {
        guard let effort = target.effortValue else { return "" }
        let effortText = "\(Format.compact(effort)) \(input.effortUnitLabel)"

        if input.loadDirection == .lessIsProgress {
            guard let assist = target.loadValue else { return "beat \(effortText)" }
            return "assist \(Format.compact(assist)) \(input.loadUnitLabel) × \(effortText)"
        }

        switch input.kind {
        case .rangedEffort:
            if let load = target.loadValue {
                let targetText = "\(Format.compact(load))×\(Format.compact(effort))"
                return marksLogbookAttempt ? "beat \(targetText)" : targetText
            }
            return effortText
        case .directEffort:
            if let load = target.loadValue {
                return "\(Format.compact(load)) \(input.loadUnitLabel) × \(effortText)"
            }
            return effortText
        }
    }

}
