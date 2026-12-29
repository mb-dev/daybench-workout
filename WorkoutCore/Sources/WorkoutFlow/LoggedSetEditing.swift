import Foundation
import SwiftData
import WorkoutCore

public struct LoggedSetCorrection: Sendable {
    public var fieldDrafts: [String: String]
    public var displayUnit: WeightUnit
    public var note: String
    public var exerciseID: String

    public init(
        fieldDrafts: [String: String],
        displayUnit: WeightUnit,
        note: String,
        exerciseID: String
    ) {
        self.fieldDrafts = fieldDrafts
        self.displayUnit = displayUnit
        self.note = note
        self.exerciseID = exerciseID
    }
}

@MainActor
public final class LoggedSetCorrectionService {
    private let modelContext: ModelContext

    public init(modelContext: ModelContext) {
        self.modelContext = modelContext
    }

    public func apply(_ correction: LoggedSetCorrection, to sets: [LoggedSet]) throws {
        guard let exercise = Catalog.exercise(id: correction.exerciseID) else { return }
        for set in sets {
            set.applyEdit(
                fieldDrafts: correction.fieldDrafts,
                displayUnit: correction.displayUnit,
                note: correction.note
            )
            set.applyExerciseCorrection(exercise)
        }
        do {
            try modelContext.save()
        } catch {
            modelContext.rollback()
            throw error
        }
    }
}

public enum LoggedSetEditFieldID {
    public static let measurement = "measurement"

    public static func field(_ id: String) -> String {
        "field:\(id)"
    }

    public static func fieldID(from editorID: String) -> String? {
        guard editorID.hasPrefix("field:") else { return nil }
        return String(editorID.dropFirst("field:".count))
    }
}

/// The one place a persisted set's editable values are rewritten in
/// place — the "completed rows stay editable" contract. Pure model
/// mutation, no `save()`: the caller (`SessionRecorder` on the engine's
/// context, or an edit sheet on the SwiftUI context) owns persistence.
/// A `nil` field is left untouched; `clearNote` wins over `note`.
public extension LoggedSet {
    /// Corrects a mistakenly logged exercise without replacing the set,
    /// preserving its date, round, values, notes, and object identity.
    func applyExerciseCorrection(_ exercise: Exercise) {
        exerciseID = exercise.id
        exerciseName = exercise.name
        patternID = exercise.patternID
        pattern = exercise.pattern
        regionID = exercise.region?.rawValue
    }

    func applyEdit(
        loadValue: Double?,
        reps: Double?,
        note: String? = nil,
        clearNote: Bool = false
    ) {
        var fields = self.fields
        if let loadValue {
            if let index = fields.firstIndex(where: { $0.kind == .weight && $0.contributesToTotalLoad }) {
                let unit = fields[index].weightValue?.unit ?? WeightUnit.current
                fields[index].weightValue = LoggedWeight(value: loadValue, unit: unit)
            } else if let index = fields.firstIndex(where: { $0.id == LoggedSetField.assistanceLoadID }) {
                let unit = fields[index].weightValue?.unit ?? WeightUnit.current
                fields[index].weightValue = LoggedWeight(value: loadValue, unit: unit)
            } else if let loadField = catalogLoadFields.first, loadValue > 0 {
                fields.append(.weight(
                    id: loadField.id,
                    label: loadField.label,
                    value: loadValue,
                    unit: WeightUnit.current,
                    contributesToTotalLoad: loadField.contributesToTotalLoad
                ))
            }
        }
        if let reps {
            if let index = fields.firstIndex(where: { $0.id == LoggedSetField.repsID }) {
                fields[index].numberValue = reps
            } else {
                fields.append(.number(id: LoggedSetField.repsID, label: effortLabel, value: reps))
            }
        }
        self.fields = fields
        if clearNote {
            self.note = nil
        } else if let note {
            let trimmed = note.trimmingCharacters(in: .whitespacesAndNewlines)
            self.note = trimmed.isEmpty ? nil : trimmed
        }
    }

    func applyEdit(
        fieldDrafts: [String: String],
        displayUnit: WeightUnit,
        note: String? = nil,
        clearNote: Bool = false
    ) {
        var editedFields = fields
        for index in editedFields.indices {
            guard editedFields[index].isLoggedSetCorrectionField else { continue }
            let editorID = LoggedSetEditFieldID.field(editedFields[index].id)
            guard let draft = fieldDrafts[editorID],
                  let value = NumericExpression.parse(draft).value else {
                continue
            }
            switch editedFields[index].kind {
            case .weight:
                editedFields[index].weightValue = LoggedWeight(value: value, unit: displayUnit)
            case .number:
                editedFields[index].numberValue = value
            case .text:
                editedFields[index].textValue = draft
            }
        }
        for field in catalogLoadFields where !editedFields.contains(where: { $0.kind == .weight && $0.id == field.id }) {
            let editorID = LoggedSetEditFieldID.field(field.id)
            guard let draft = fieldDrafts[editorID],
                  let value = NumericExpression.parse(draft).value,
                  value > 0 else {
                continue
            }
            editedFields.append(.weight(
                id: field.id,
                label: field.label,
                value: value,
                unit: displayUnit,
                contributesToTotalLoad: field.contributesToTotalLoad
            ))
        }
        fields = editedFields
        if let spec = editableMeasurement,
           let draft = fieldDrafts[LoggedSetEditFieldID.measurement],
           let value = NumericExpression.parse(draft).value {
            measurementValue = spec.range.map { min(max(value, $0.lowerBound), $0.upperBound) } ?? value
            measurementLabel = spec.label
            measurementUnit = spec.unit
        }
        if clearNote {
            self.note = nil
        } else if let note {
            let trimmed = note.trimmingCharacters(in: .whitespacesAndNewlines)
            self.note = trimmed.isEmpty ? nil : trimmed
        }
    }

    /// The load value the edit keypad prefills and writes back, read in
    /// the field's own stored unit so an edit round-trips exactly. An
    /// assisted-machine movement carries its assistance load here.
    var editableLoadValue: Double {
        let load = totalLoad(in: WeightUnit.current)
        if load > 0 { return load }
        return assistanceLoad(in: WeightUnit.current)
    }

    /// Whether this set even has a load field to edit — a pure bodyweight
    /// movement (no weight/assistance field) shows reps only.
    var hasEditableLoadField: Bool {
        fields.contains { ($0.kind == .weight && $0.contributesToTotalLoad) || $0.id == LoggedSetField.assistanceLoadID }
            || !catalogLoadFields.isEmpty
    }

    /// "assist" for an assisted-machine movement, else "load" — the
    /// keypad's load-cell label.
    var editableLoadLabel: String {
        if !fields.contains(where: { $0.kind == .weight }), let first = catalogLoadFields.first {
            return first.label
        }
        return isAssistedBodyweightMovement && totalLoad(in: WeightUnit.current) <= 0 ? "assist" : "load"
    }

    func editorDrafts(displayUnit: WeightUnit) -> [String: String] {
        var drafts: [String: String] = [:]
        for field in editableCorrectionFields(displayUnit: displayUnit) {
            let editorID = LoggedSetEditFieldID.field(field.id)
            switch field.kind {
            case .weight:
                let value = field.weightValue?.value(in: displayUnit) ?? 0
                drafts[editorID] = value > 0 ? Format.compact(value) : ""
            case .number:
                let value = field.numberValue ?? 0
                drafts[editorID] = value > 0 ? Format.compact(value) : ""
            case .text:
                drafts[editorID] = field.textValue ?? ""
            }
        }
        if editableMeasurement != nil {
            drafts[LoggedSetEditFieldID.measurement] = measurementValue.map { Format.compact($0) } ?? ""
        }
        return drafts
    }

    func editorFields(drafts: [String: String], displayUnit: WeightUnit) -> [ExerciseEntryEditorField] {
        var result = correctionEditorFields(drafts: drafts, displayUnit: displayUnit)
        if let spec = editableMeasurement {
            let draft = drafts[LoggedSetEditFieldID.measurement] ?? ""
            result.append(ExerciseEntryEditorField(
                id: LoggedSetEditFieldID.measurement,
                label: "\(spec.label) (\(spec.unit))",
                valueText: draft.isEmpty ? "-" : draft
            ))
        }
        return result
    }

    private func correctionEditorFields(drafts: [String: String], displayUnit: WeightUnit) -> [ExerciseEntryEditorField] {
        editableCorrectionFields(displayUnit: displayUnit).compactMap { field -> ExerciseEntryEditorField? in
            let editorID = LoggedSetEditFieldID.field(field.id)
            let label: String
            switch field.kind {
            case .weight:
                label = "\(field.label) (\(displayUnit.label))"
            case .number:
                label = field.label
            case .text:
                return nil
            }
            let draft = drafts[editorID] ?? ""
            return ExerciseEntryEditorField(
                id: editorID,
                label: label,
                valueText: draft.isEmpty ? "-" : draft
            )
        }
    }

    func editableCorrectionFields(displayUnit: WeightUnit) -> [LoggedSetField] {
        let loggedFields = fields.filter(\.isLoggedSetCorrectionField)
        let catalogLoads = catalogLoadFields
        guard !catalogLoads.isEmpty else { return loggedFields }

        var ordered: [LoggedSetField] = []
        for loadField in catalogLoads {
            if let logged = loggedFields.first(where: { $0.kind == .weight && $0.id == loadField.id }) {
                ordered.append(logged)
            } else {
                ordered.append(.weight(
                    id: loadField.id,
                    label: loadField.label,
                    value: 0,
                    unit: displayUnit,
                    contributesToTotalLoad: loadField.contributesToTotalLoad
                ))
            }
        }

        for field in loggedFields where !ordered.contains(where: { $0.kind == field.kind && $0.id == field.id }) {
            ordered.append(field)
        }
        return ordered
    }
}

private extension LoggedSetField {
    var isLoggedSetCorrectionField: Bool {
        switch kind {
        case .weight:
            true
        case .number:
            id == LoggedSetField.repsID || id == LoggedSetField.firstSetRepsID
        case .text:
            false
        }
    }
}

private extension LoggedSet {
    var catalogLoadFields: [ExerciseLoadInput] {
        Catalog.exercise(id: exerciseID)?.load ?? []
    }

    /// The measurement this set can carry: the one it was logged with, or
    /// the catalog's when the exercise is measured every session (so a
    /// result missed during the workout can still be added).
    var editableMeasurement: (label: String, unit: String, range: ClosedRange<Double>?)? {
        let catalog = Catalog.exercise(id: exerciseID)?.measurement
        if measurementValue != nil, let measurementLabel, let measurementUnit {
            let range = catalog?.label == measurementLabel ? catalog?.range : nil
            return (measurementLabel, measurementUnit, range)
        }
        guard let catalog, catalog.everySession else { return nil }
        return (catalog.label, catalog.unit, catalog.range)
    }
}
