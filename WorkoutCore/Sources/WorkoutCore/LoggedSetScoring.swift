import Foundation

public struct LoggedSetDisplayPill: Equatable, Sendable {
    public var id: String
    public var label: String
    public var value: String
    public var isPlaceholder: Bool

    public init(id: String, label: String, value: String, isPlaceholder: Bool) {
        self.id = id
        self.label = label
        self.value = value
        self.isPlaceholder = isPlaceholder
    }
}

/// The pure math behind a logged set's scoring — which progress track it
/// counts toward (straight strength, relative/bodyweight-adjusted
/// strength, loaded duration, or just hard-set volume) and the load/e1RM
/// arithmetic behind each. Lives here, not on the SwiftData `LoggedSet`
/// class, so it can be tested without a `ModelContainer` and reused
/// verbatim by both apps. `LoggedSet` (app-side, `@Model`) is a thin
/// wrapper that builds one of these from its stored properties and
/// forwards to it.
public struct LoggedSetScoring: Equatable, Sendable {
    public var exerciseID: String
    public var fields: [LoggedSetField]

    public init(exerciseID: String, fields: [LoggedSetField]) {
        self.exerciseID = exerciseID
        self.fields = fields
    }

    private var exercise: Exercise? { Catalog.exercise(id: exerciseID) }

    public var reps: Int {
        Int(fields.first { $0.id == LoggedSetField.repsID }?.numberValue ?? 0)
    }

    public var effortLabel: String {
        fields.first { $0.id == LoggedSetField.repsID }?.label ?? "reps"
    }

    public var effortDisplay: String {
        "\(reps) \(effortLabel)"
    }

    public var isRepetitionBased: Bool {
        effortLabel == "reps"
    }

    public var isDurationBased: Bool {
        effortLabel == "sec"
    }

    public var contributesToStrengthProgress: Bool {
        isRepetitionBased
            && reps > 0
            && !requiresBodyWeightForStrengthProgress
            && totalLoad(in: .kg) > 0
    }

    public var contributesToRelativeStrengthProgress: Bool {
        isRepetitionBased
            && reps > 0
            && requiresBodyWeightForStrengthProgress
    }

    public var contributesToLoadedDurationProgress: Bool {
        isDurationBased
            && reps > 0
            && totalLoad(in: .kg) > 0
    }

    public var contributesToHardSetVolume: Bool {
        (isRepetitionBased || isDurationBased)
            && reps > 0
    }

    public func totalLoad(in unit: WeightUnit) -> Double {
        if let total = fields.first(where: { $0.id == LoggedSetField.totalLoadID })?.weightValue {
            return total.value(in: unit)
        }

        return fields
            .filter(\.contributesToTotalLoad)
            .filter { $0.id != LoggedSetField.assistanceLoadID }
            .compactMap(\.weightValue)
            .reduce(0) { $0 + $1.value(in: unit) }
    }

    public func assistanceLoad(in unit: WeightUnit) -> Double {
        if let assistance = fields.first(where: { $0.id == LoggedSetField.assistanceLoadID })?.weightValue {
            return assistance.value(in: unit)
        }

        return 0
    }

    public var estimated1RM: Double {
        totalLoad(in: .kg) * (1.0 + Double(reps) / 30.0)
    }

    public func estimatedProgress1RM(bodyWeight: LoggedWeight?) -> Double? {
        if contributesToStrengthProgress {
            return estimated1RM
        }

        guard contributesToRelativeStrengthProgress,
              let relativeLoadKg = relativeStrengthLoad(in: .kg, bodyWeight: bodyWeight),
              relativeLoadKg > 0 else {
            return nil
        }
        return relativeLoadKg * (1.0 + Double(reps) / 30.0)
    }

    /// The bodyweight-relative continuum's one shared axis
    /// (calculating-1rep-max.md): `bodyweight − assistance + added`, in a
    /// single formula that never branches on which of the two fields is
    /// present. A fully-assisted day (added absent → 0) and a graduated,
    /// weighted day (assistance absent → 0) both fall out of the same
    /// arithmetic, so the e1RM line never resets when crossing from the
    /// assistance machine to the weight belt.
    public func relativeStrengthLoad(in unit: WeightUnit, bodyWeight: LoggedWeight?) -> Double? {
        guard requiresBodyWeightForStrengthProgress,
              let bodyWeight else { return nil }

        let bodyLoad = bodyWeight.value(in: unit)
        let netLoad = bodyLoad - assistanceLoad(in: unit) + totalLoad(in: unit)
        return max(0, netLoad)
    }

    public var loadDurationScoreKgSeconds: Double {
        totalLoad(in: .kg) * Double(reps)
    }

    public var tonnageKg: Double {
        guard isRepetitionBased else { return 0 }
        return totalLoad(in: .kg) * Double(reps)
    }

    public var requiresBodyWeightForStrengthProgress: Bool {
        isAssistedBodyweightMovement || isBodyweightPlusLoadMovement
    }

    /// Real assistance-machine usage — gated on the actual quantified
    /// field, never on the exercise's *name*. An exerciseID merely
    /// containing "assisted" (e.g. the home-day "Ring Pull-Up,
    /// Feet-Assisted" substitute, whose assistance level isn't a real
    /// number — it lives in a free-text setup note) must NOT be read as
    /// "give full bodyweight credit" or it inflates relative e1RM for an
    /// exercise the doc explicitly excludes from the numeric line.
    public var isAssistedBodyweightMovement: Bool {
        fields.contains { $0.id == LoggedSetField.assistanceLoadID }
    }

    /// "% of a bodyweight single" (calculating-1rep-max.md milestone):
    /// once the relative-strength e1RM reaches bodyweight, a strict
    /// bodyweight single is predicted. `nil` for anything that doesn't
    /// need bodyweight at all — only meaningful on the assisted ↔
    /// bodyweight ↔ weighted continuum.
    public func percentOfBodyweightSingle(bodyWeight: LoggedWeight?) -> Double? {
        guard requiresBodyWeightForStrengthProgress,
              let bodyWeight,
              bodyWeight.value(in: .kg) > 0,
              let e1rm = estimatedProgress1RM(bodyWeight: bodyWeight) else { return nil }
        return e1rm / bodyWeight.value(in: .kg)
    }

    /// Catalog-declared (`ExerciseOption.movesBodyweight`), same
    /// data-not-inference rule as `isAssistedBodyweightMovement` above —
    /// name-substring matching here once silently excluded the
    /// single-leg calf raise (full bodyweight onto one foot) and
    /// included anything unlucky enough to rhyme.
    public var isBodyweightPlusLoadMovement: Bool {
        Catalog.bodyweightPlusLoadExerciseIDs.contains(exerciseID)
    }

    public func loadDisplay(unit: WeightUnit, decimals: Int = 0) -> String {
        LoggedWeight(value: totalLoad(in: unit), unit: unit).display(for: exercise, decimals: decimals)
    }

    public func loadComponentDisplay(unit: WeightUnit, decimals: Int = 0) -> String? {
        let assistance = assistanceLoad(in: unit)
        if assistance > 0 {
            return "assist \(LoggedWeight(value: assistance, unit: unit).display(decimals: decimals))"
        }

        let load = totalLoad(in: unit)
        if load > 0 {
            return LoggedWeight(value: load, unit: unit).display(for: exercise, decimals: decimals)
        }
        return nil
    }

    public func resultDisplay(unit: WeightUnit, decimals: Int = 0) -> String {
        if let load = loadComponentDisplay(unit: unit, decimals: decimals) {
            return "\(load) x \(effortDisplay)"
        }
        return effortDisplay
    }

    public func displayPills(
        unit: WeightUnit,
        decimals: Int = 0,
        placeholder: String = "—",
        placeholderLoadID: String? = nil,
        placeholderLoadLabel: String? = nil
    ) -> [LoggedSetDisplayPill] {
        var pills: [LoggedSetDisplayPill] = []
        if let loadPill = displayLoadPill(
            unit: unit,
            decimals: decimals,
            placeholder: placeholder,
            placeholderLoadID: placeholderLoadID,
            placeholderLoadLabel: placeholderLoadLabel
        ) {
            pills.append(loadPill)
        }
        if let split = splitLoadDisplay() {
            pills.append(LoggedSetDisplayPill(
                id: "split-load",
                label: "split",
                value: split,
                isPlaceholder: false
            ))
        }
        let effort = Double(reps)
        pills.append(LoggedSetDisplayPill(
            id: LoggedSetField.repsID,
            label: effortLabel,
            value: effort > 0 ? Format.compact(effort, decimals: decimals) : placeholder,
            isPlaceholder: effort <= 0
        ))
        return pills
    }

    public func splitLoadDisplay() -> String? {
        let loadFields = fields.filter { $0.contributesToTotalLoad && $0.id != LoggedSetField.totalLoadID }
        guard loadFields.count > 1 else { return nil }
        return loadFields.compactMap { field in
            guard let weight = field.weightValue else { return nil }
            return "\(field.label) \(weight.display(decimals: 0))"
        }
        .joined(separator: " + ")
    }

    private func displayLoadPill(
        unit: WeightUnit,
        decimals: Int,
        placeholder: String,
        placeholderLoadID: String?,
        placeholderLoadLabel: String?
    ) -> LoggedSetDisplayPill? {
        let assistanceField = fields.first(where: { $0.id == LoggedSetField.assistanceLoadID })
        if let assistanceField {
            let assistance = assistanceField.weightValue?.value(in: unit) ?? 0
            if assistance > 0 {
                return LoggedSetDisplayPill(
                    id: LoggedSetField.assistanceLoadID,
                    label: "assist",
                    value: LoggedWeight(value: assistance, unit: unit).display(decimals: decimals),
                    isPlaceholder: false
                )
            }
        }

        let load = totalLoad(in: unit)
        if load > 0 {
            return LoggedSetDisplayPill(
                id: LoggedSetField.totalLoadID,
                label: loadPillLabel,
                value: LoggedWeight(value: load, unit: unit).display(for: exercise, decimals: decimals),
                isPlaceholder: false
            )
        }

        if let placeholderLoadID, let placeholderLoadLabel {
            return LoggedSetDisplayPill(
                id: placeholderLoadID,
                label: placeholderLoadLabel,
                value: placeholder,
                isPlaceholder: true
            )
        }

        if let emptyLoad = assistanceField ?? fields.first(where: { $0.kind == .weight && ($0.contributesToTotalLoad || $0.id == LoggedSetField.assistanceLoadID) }) {
            return LoggedSetDisplayPill(
                id: emptyLoad.id,
                label: emptyLoad.id == LoggedSetField.assistanceLoadID ? "assist" : emptyLoad.label,
                value: placeholder,
                isPlaceholder: true
            )
        }

        return nil
    }

    private var loadPillLabel: String {
        let contributing = fields.filter { $0.kind == .weight && $0.contributesToTotalLoad && $0.id != LoggedSetField.assistanceLoadID }
        if let total = contributing.first(where: { $0.id == LoggedSetField.totalLoadID }) {
            return total.label
        }
        if contributing.count == 1, let label = contributing.first?.label {
            return label
        }
        return "load"
    }
}
