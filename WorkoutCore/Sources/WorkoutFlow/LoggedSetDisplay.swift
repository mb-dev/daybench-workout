import Foundation
import WorkoutCore

public extension LoggedSet {
    var progressionOptionID: String? {
        fields.first { $0.id == LoggedSetField.progressionOptionID }?.textValue
    }

    var progressionOptionLabel: String? {
        guard let progressionOptionID else { return nil }
        return Catalog.exercise(id: exerciseID)?
            .progressionOption(id: progressionOptionID)?.label
            ?? progressionOptionID
    }

    var grip: ExerciseGrip? {
        fields.first { $0.id == LoggedSetField.gripID }
            .flatMap(\.textValue)
            .flatMap(ExerciseGrip.init(rawValue:))
    }

    /// "3/4" — completed over target.
    var techniqueRepsText: String {
        "\(Int(reps))/\(targetReps ?? Int(reps))"
    }

    /// Chip-able side label, only when the pass was one-sided.
    var techniqueSideChip: String? {
        side != nil ? sideLabel : nil
    }

    /// "avg 5.3s" — mean adjustable-phase hold, when recorded.
    var techniqueDurationText: String? {
        averageRecordedDuration.map { "avg \($0.formatted(.number.precision(.fractionLength(0...1))))s" }
    }

    /// Measurement + duration, the caption line's facts in order.
    var techniqueDetailTexts: [String] {
        [measurementDisplay, techniqueDurationText].compactMap { $0 }
    }

    /// One merged-ledger result grammar for every logged row. Regular
    /// strength rows delegate to `LoggedSetScoring.resultDisplay`; tempo
    /// rows keep their target denominator while reusing the same canonical
    /// load component.
    func displayResultText(unit: WeightUnit, decimals: Int = 0) -> String {
        let scoring = LoggedSetScoring(exerciseID: exerciseID, fields: fields)
        guard isTempoEntry else {
            return scoring.resultDisplay(unit: unit, decimals: decimals)
        }

        var parts: [String] = []
        if let load = scoring.loadComponentDisplay(unit: unit, decimals: decimals) {
            parts.append(load)
        }
        parts.append("\(techniqueRepsText) reps")
        return parts.joined(separator: " · ")
    }

    /// Shared row-pill decomposition for finished logged sets. This maps
    /// the core scoring display model into the session rail's pill model;
    /// placeholder load support stays here because catalog editability is
    /// a `LoggedSet` concern, not pure scoring.
    func displayPills(
        unit: WeightUnit,
        decimals: Int = 0,
        placeholder: String = "—"
    ) -> [ExerciseRowModel.PillModel] {
        let placeholderLoad = placeholderLoadField(displayUnit: unit)
        return LoggedSetScoring(exerciseID: exerciseID, fields: fields)
            .displayPills(
                unit: unit,
                decimals: decimals,
                placeholder: placeholder,
                placeholderLoadID: placeholderLoad?.id,
                placeholderLoadLabel: placeholderLoad?.label
            )
            .map { pill in
                ExerciseRowModel.PillModel(
                    id: pill.id,
                    label: pill.label,
                    value: pill.value,
                    isPlaceholder: pill.isPlaceholder
                )
            }
    }
}

private extension LoggedSet {
    func placeholderLoadField(displayUnit: WeightUnit) -> LoggedSetField? {
        editableCorrectionFields(displayUnit: displayUnit).first { field in
            guard field.kind == .weight else { return false }
            return (field.weightValue?.value(in: displayUnit) ?? 0) <= 0
        }
    }
}
