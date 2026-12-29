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

    /// The drafts that belong to one set: the shared ones, plus the ones
    /// typed for its own side.
    func fieldDrafts(for side: ExerciseSide?) -> [String: String] {
        var drafts = fieldDrafts.filter { LoggedSetEditFieldID.side(from: $0.key) == nil }
        guard let side else { return drafts }
        for (key, value) in fieldDrafts where LoggedSetEditFieldID.side(from: key) == side {
            drafts[LoggedSetEditFieldID.withoutSide(key)] = value
        }
        return drafts
    }
}

/// One finished occurrence as the edit sheet shows it. The left and right
/// rows of a one-side-at-a-time exercise are corrected together: what they
/// share is one field, what was counted for each side is a field per side,
/// so a correction never copies one side's result onto the other.
@MainActor
public struct LoggedSetEditGroup {
    private let left: LoggedSet
    private let right: LoggedSet?
    private let sidedIDs: Set<String>

    /// `nil` for an empty list.
    public init?(sets: [LoggedSet], displayUnit: WeightUnit) {
        guard let first = sets.first else { return nil }
        guard first.side == .left, let other = sets.first(where: { $0.side == .right }) else {
            left = first
            right = nil
            sidedIDs = []
            return
        }
        left = first
        right = other
        let leftDrafts = first.editorDrafts(displayUnit: displayUnit)
        let rightDrafts = other.editorDrafts(displayUnit: displayUnit)
        // A stopwatch hold and a measurement are always read per side.
        // Reps and loads are asked once unless the two sides differ.
        let effortID = LoggedSetEditFieldID.field(LoggedSetField.repsID)
        sidedIDs = Set(leftDrafts.keys.filter { id in
            id == LoggedSetEditFieldID.measurement
                || (id == effortID && !first.isTempoEntry)
                || leftDrafts[id] != rightDrafts[id]
        })
    }

    public func editorDrafts(displayUnit: WeightUnit) -> [String: String] {
        let leftDrafts = left.editorDrafts(displayUnit: displayUnit)
        guard let right else { return leftDrafts }
        let rightDrafts = right.editorDrafts(displayUnit: displayUnit)
        var drafts: [String: String] = [:]
        for (id, value) in leftDrafts {
            if sidedIDs.contains(id) {
                drafts[LoggedSetEditFieldID.sided(id, .left)] = value
                drafts[LoggedSetEditFieldID.sided(id, .right)] = rightDrafts[id]
            } else {
                drafts[id] = value
            }
        }
        return drafts
    }

    public func editorFields(drafts: [String: String], displayUnit: WeightUnit) -> [ExerciseEntryEditorField] {
        left.editorFields(drafts: drafts, displayUnit: displayUnit).flatMap { field -> [ExerciseEntryEditorField] in
            guard sidedIDs.contains(field.id) else { return [field] }
            return [ExerciseSide.left, .right].map { side in
                let id = LoggedSetEditFieldID.sided(field.id, side)
                let draft = drafts[id] ?? ""
                return ExerciseEntryEditorField(
                    id: id,
                    label: "\(side.displayName) \(field.label)",
                    valueText: draft.isEmpty ? "-" : draft,
                    isRequired: field.isRequired
                )
            }
        }
    }
}

public extension LoggedSetEditGroup {
    /// Why the drafts can't be saved, or `nil`. An emptied value is never
    /// replaced by the old one: only a weight the exercise can do without,
    /// or a measurement, may be left out.
    func problem(drafts: [String: String], displayUnit: WeightUnit) -> String? {
        let saved = editorDrafts(displayUnit: displayUnit)
        for field in editorFields(drafts: drafts, displayUnit: displayUnit) {
            let draft = drafts[field.id] ?? ""
            let name = field.label.lowercased()
            let id = LoggedSetEditFieldID.withoutSide(field.id)
            let isEffort = id == LoggedSetEditFieldID.field(LoggedSetField.repsID)
                || id == LoggedSetEditFieldID.field(LoggedSetField.firstSetRepsID)
            if draft.isEmpty {
                let canBeEmpty = id == LoggedSetEditFieldID.measurement || (!isEffort && !field.isRequired)
                if canBeEmpty || saved[field.id, default: ""].isEmpty { continue }
                return "Type the \(name) to save this set."
            }
            guard let value = NumericExpression.parse(draft).value, value >= 0 else {
                return "Finish the \(name) to save this set."
            }
            if isEffort, value == 0 { return "Type the \(name) to save this set." }
            if isEffort, EntryValidation.wholeNumber(value) == nil { return "The \(name) must be a whole number." }
        }
        return nil
    }
}

/// Sets taken out of a workout, with everything needed to put them back.
public struct RemovedLoggedSets: Sendable {
    fileprivate struct Copy: Sendable {
        var id: String
        var date: Date
        var exerciseID: String
        var exerciseName: String
        var plannedItemID: String?
        var patternID: String
        var pattern: String
        var fields: [LoggedSetField]
        var recordedDurations: [Int]
        var note: String?
        var rampPassRawValue: String?
        var sideRawValue: String?
        var targetReps: Int?
        var measurementLabel: String?
        var measurementValue: Double?
        var measurementUnit: String?
        var heldSeconds: Int?
        var regionID: String?
        var roundID: String
    }

    fileprivate struct Round: Sendable {
        var id: String
        var number: Int
        var startedAt: Date
        var completedAt: Date?
        var durationSeconds: Int
    }

    fileprivate var sessionID: String
    fileprivate var rounds: [Round]
    fileprivate var copies: [Copy]
}

@MainActor
public final class LoggedSetCorrectionService {
    private let modelContext: ModelContext

    public init(modelContext: ModelContext) {
        self.modelContext = modelContext
    }

    /// Takes the sets out of their workout. A round left empty goes too; the
    /// workout itself stays.
    public func remove(_ sets: [LoggedSet]) throws -> RemovedLoggedSets {
        var removed = RemovedLoggedSets(sessionID: "", rounds: [], copies: [])
        for set in sets {
            guard let round = set.round, let session = round.session else { continue }
            removed.sessionID = session.id
            if !removed.rounds.contains(where: { $0.id == round.id }) {
                removed.rounds.append(.init(
                    id: round.id, number: round.roundNumber, startedAt: round.startedAt,
                    completedAt: round.completedAt, durationSeconds: round.durationSeconds
                ))
            }
            removed.copies.append(.init(
                id: set.id, date: set.date, exerciseID: set.exerciseID, exerciseName: set.exerciseName,
                plannedItemID: set.plannedItemID, patternID: set.patternID, pattern: set.pattern,
                fields: set.fields, recordedDurations: set.recordedDurations, note: set.note,
                rampPassRawValue: set.rampPassRawValue, sideRawValue: set.sideRawValue,
                targetReps: set.targetReps, measurementLabel: set.measurementLabel,
                measurementValue: set.measurementValue, measurementUnit: set.measurementUnit,
                heldSeconds: set.heldSeconds, regionID: set.regionID, roundID: round.id
            ))
            round.sets.removeAll { $0.id == set.id }
            modelContext.delete(set)
            if round.sets.isEmpty {
                session.rounds.removeAll { $0.id == round.id }
                modelContext.delete(round)
            }
        }
        try saveOrRollBack()
        return removed
    }

    /// Puts removed sets back as they were, in the same rounds.
    public func restore(_ removed: RemovedLoggedSets) throws {
        let sessionID = removed.sessionID
        guard let session = try modelContext.fetch(
            FetchDescriptor<WorkoutSession>(predicate: #Predicate { $0.id == sessionID })
        ).first else { return }
        for copy in removed.copies {
            let round: WorkoutRound
            if let existing = session.rounds.first(where: { $0.id == copy.roundID }) {
                round = existing
            } else if let saved = removed.rounds.first(where: { $0.id == copy.roundID }) {
                round = WorkoutRound(roundNumber: saved.number, startedAt: saved.startedAt)
                round.id = saved.id
                round.completedAt = saved.completedAt
                round.durationSeconds = saved.durationSeconds
                modelContext.insert(round)
                round.session = session
                session.rounds.append(round)
            } else {
                continue
            }
            let set = LoggedSet(
                date: copy.date, exerciseID: copy.exerciseID, exerciseName: copy.exerciseName,
                plannedItemID: copy.plannedItemID, patternID: copy.patternID, pattern: copy.pattern,
                fields: copy.fields, recordedDurations: copy.recordedDurations, note: copy.note,
                targetReps: copy.targetReps, measurementLabel: copy.measurementLabel,
                measurementValue: copy.measurementValue, measurementUnit: copy.measurementUnit,
                heldSeconds: copy.heldSeconds, regionID: copy.regionID
            )
            set.id = copy.id
            set.sideRawValue = copy.sideRawValue
            set.rampPassRawValue = copy.rampPassRawValue
            modelContext.insert(set)
            set.round = round
            round.sets.append(set)
        }
        try saveOrRollBack()
    }

    private func saveOrRollBack() throws {
        do {
            try modelContext.save()
        } catch {
            modelContext.rollback()
            throw error
        }
    }

    public func apply(_ correction: LoggedSetCorrection, to sets: [LoggedSet]) throws {
        guard let exercise = Catalog.exercise(id: correction.exerciseID) else { return }
        for set in sets {
            set.applyEdit(
                fieldDrafts: correction.fieldDrafts(for: set.side),
                displayUnit: correction.displayUnit,
                note: correction.note
            )
            set.applyExerciseCorrection(exercise)
        }
        try saveOrRollBack()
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

    static func sided(_ editorID: String, _ side: ExerciseSide) -> String {
        "\(side.rawValue)/\(editorID)"
    }

    static func side(from editorID: String) -> ExerciseSide? {
        ExerciseSide.allCases.first { editorID.hasPrefix("\($0.rawValue)/") }
    }

    static func withoutSide(_ editorID: String) -> String {
        guard let side = side(from: editorID) else { return editorID }
        return String(editorID.dropFirst(side.rawValue.count + 1))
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
            guard let draft = fieldDrafts[editorID] else { continue }
            // Emptied: no weight was used, where the exercise allows that.
            if draft.isEmpty, editedFields[index].kind == .weight, isOptionalLoad(editedFields[index].id) {
                editedFields[index].weightValue = LoggedWeight(value: 0, unit: displayUnit)
                continue
            }
            guard let value = NumericExpression.parse(draft).value else { continue }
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
        } else if fieldDrafts[LoggedSetEditFieldID.measurement]?.isEmpty == true {
            measurementValue = nil
            measurementLabel = nil
            measurementUnit = nil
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
                label = "\(field.label) (\(displayUnit.label(for: Catalog.exercise(id: exerciseID))))"
            case .number:
                label = field.label
            case .text:
                return nil
            }
            let draft = drafts[editorID] ?? ""
            return ExerciseEntryEditorField(
                id: editorID,
                label: label,
                valueText: draft.isEmpty ? "-" : draft,
                isRequired: field.kind != .weight || !isOptionalLoad(field.id)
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

    func isOptionalLoad(_ fieldID: String) -> Bool {
        catalogLoadFields.first { $0.id == fieldID }?.isOptional
            ?? (fieldID == LoggedSetField.assistanceLoadID)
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
