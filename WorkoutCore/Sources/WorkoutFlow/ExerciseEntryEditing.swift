import Foundation
import WorkoutCore

public struct ExerciseEntryEditorField: Identifiable, Hashable, Sendable {
    public var id: String
    public var label: String
    public var valueText: String
    public var isRequired: Bool
    public var options: [ExerciseEntryEditorOption]

    public init(
        id: String,
        label: String,
        valueText: String,
        isRequired: Bool = true,
        options: [ExerciseEntryEditorOption] = []
    ) {
        self.id = id
        self.label = label
        self.valueText = valueText
        self.isRequired = isRequired
        self.options = options
    }
}

public struct ExerciseEntryEditorOption: Identifiable, Hashable, Sendable {
    public var id: String
    public var label: String

    public init(id: String, label: String) {
        self.id = id
        self.label = label
    }
}

public struct LiveExerciseEntryEditorModel: Sendable {
    public var title: String
    public var subtitles: [String]
    public var fields: [ExerciseEntryEditorField]
    public var notePrompt: String
    public var selectedFieldID: String
    public var noteText: String
    public var presets: [TargetEntryReference]
    public var unloadedHint: String?
    /// How to choose a weight, the first time an exercise needs one.
    public var firstWeightHint: String?
    /// Why the current values can't be logged (out-of-range measurement,
    /// RP total below its first set). Same rules the engine enforces in
    /// `hasRequiredEntryValues`, so the sheet and the engine can't disagree.
    public var validationMessage: String?
    public var progressionOptionID: String?

    /// The numeric cells — everything that isn't a level menu.
    public var valueFields: [ExerciseEntryEditorField] {
        fields.filter { $0.options.isEmpty }
    }

    public var canConfirm: Bool {
        validationMessage == nil && fields.allSatisfy { !$0.isRequired || $0.valueText != "-" }
    }

    /// Where the keypad should start: the first required cell still empty
    /// (what's missing), else reps/effort (what changes set to set), else
    /// the first cell. Never a level menu — the keypad can't type into it.
    static func startingFieldID(for fields: [ExerciseEntryEditorField]) -> String {
        let values = fields.filter { $0.options.isEmpty }
        if let missing = values.first(where: { $0.isRequired && $0.valueText == "-" }) {
            return missing.id
        }
        if let effort = values.first(where: { $0.id == ExerciseEntryEditorFieldID.effort }) {
            return effort.id
        }
        return values.first?.id ?? ExerciseEntryEditorFieldID.effort
    }
}

/// The rules a loggable entry must satisfy beyond "required cells filled".
/// One place, used by both the sheet's model and the engine.
enum EntryValidation {
    static func rangeMessage(for measurement: MeasurementSpec) -> String {
        "\(measurement.label) is scored \(Format.compact(measurement.range.lowerBound))–\(Format.compact(measurement.range.upperBound))."
    }

    static let restPauseMessage = "RP total includes the first set, so it can't be lower."

    /// `measurementTexts` are the stored texts of the cells being taken
    /// (empty text = not entered, which is fine). `total` is the effort the
    /// set will log, `firstSet` its first-set effort.
    static func message(
        measurement: MeasurementSpec?,
        measurementTexts: [String],
        isRestPause: Bool,
        firstSet: Double?,
        total: Double?
    ) -> String? {
        if isRestPause, let firstSet, let total, firstSet > 0, total > 0, total < firstSet {
            return restPauseMessage
        }
        if let measurement {
            for text in measurementTexts {
                let trimmed = text.trimmingCharacters(in: .whitespaces)
                guard !trimmed.isEmpty else { continue }
                guard let value = Double(trimmed), measurement.range.contains(value) else {
                    return rangeMessage(for: measurement)
                }
            }
        }
        return nil
    }

    /// A numeric result that is a whole number (within float noise), else nil.
    static func wholeNumber(_ value: Double) -> Double? {
        let rounded = value.rounded()
        return abs(value - rounded) < 1e-9 ? rounded : nil
    }
}

public enum ExerciseEntryEditorFieldID {
    public static let effort = "effort"
    public static let firstSet = "firstSet"
    public static let measurementBase = "measurement"
    public static let progressionOption = "progressionOption"

    public static func load(_ fieldID: String) -> String {
        "load:\(fieldID)"
    }

    public static func measurement(_ side: ExerciseSide?) -> String {
        switch side {
        case .left: "measurement:left"
        case .right: "measurement:right"
        case nil: measurementBase
        }
    }
}

public extension SessionEngine {
    func entryEditorModel(for item: PlannedItem) -> LiveExerciseEntryEditorModel {
        let exercise = exercise(for: item)
        let entry = entry(for: item.id)
        let progressionOptionID = entry.progressionOptionID
            ?? lastProgressionOptionID(for: item, exercise: exercise)
            ?? exercise?.progressionOptions.first?.id
        let loadFields = targets.loadFields(
            for: item,
            exercise: exercise,
            progressionOptionID: progressionOptionID
        )
        let suggestedTarget = item.role == .work && hasComputedTarget(for: item)
            ? target(for: item)
            : nil
        let targetLoadFieldID = suggestedTarget?.loadFieldID
            ?? targets.primaryLoadField(for: item, exercise: exercise)?.id
        let isTempoItem = item.prescription == .tempo
        let fields = entryEditorFields(
            item: item,
            exercise: exercise,
            entry: entry,
            loadFields: loadFields,
            suggestedTarget: suggestedTarget,
            targetLoadFieldID: targetLoadFieldID,
            isTempoItem: isTempoItem,
            progressionOptionID: progressionOptionID
        )
        let measurement = takenMeasurement(for: exercise)
        let subtitles = [
            state?.plan.guidanceText(for: item),
            item.role == .work && hasComputedTarget(for: item) ? targetText(for: item) : nil,
            measurement.map { spec in
                // Say what the number is: a bare "L"/"R" cell doesn't.
                let head = "\(spec.label) (\(spec.unit))"
                return spec.prompt.isEmpty ? head : "\(head) · \(spec.prompt)"
            },
        ].compactMap { $0 }
        // What the set will log: the entry, or the suggested target the
        // sheet shows for untouched cells (confirmTarget fills the same).
        let effectiveTotal = entry.effort > 0 ? entry.effort : suggestedTarget?.effortValue
        let validationMessage = EntryValidation.message(
            measurement: measurement,
            measurementTexts: measurementTexts(of: entry, exercise: exercise),
            isRestPause: item.prescription.isRestPause,
            firstSet: entry.firstSetEffort,
            total: effectiveTotal
        )
        let presets = [
            lastSetReference(for: item, exercise: exercise),
            targets.lastReference(for: item, exercise: exercise),
            item.role == .work ? targets.proposedReference(for: item, exercise: exercise) : nil,
        ].compactMap { $0 }
        let unloadedHint = loadFields.contains(where: \.isOptional)
            ? (targets.isRelativeStrengthExercise(item: item, exercise: exercise)
                ? "Bodyweight. Type a number only for help from the machine or for added weight."
                : "Leave the weight empty if you use none.")
            : nil

        return LiveExerciseEntryEditorModel(
            title: exercise?.name ?? item.exerciseName ?? "Exercise",
            subtitles: subtitles,
            fields: fields,
            notePrompt: exercise?.notePrompt ?? "Note (optional)",
            selectedFieldID: LiveExerciseEntryEditorModel.startingFieldID(for: fields),
            noteText: entry.note,
            presets: presets,
            unloadedHint: unloadedHint,
            firstWeightHint: firstWeightHint(for: item, exercise: exercise, loadFields: loadFields, entry: entry),
            validationMessage: validationMessage,
            progressionOptionID: progressionOptionID
        )
    }

    /// Only where a weight has to be chosen and nothing says which: never
    /// done before, nothing suggested, nothing typed yet.
    private func firstWeightHint(
        for item: PlannedItem, exercise: Exercise?, loadFields: [ExerciseLoadInput], entry: EntryState
    ) -> String? {
        guard item.role == .work, let exerciseID = item.exerciseID,
              case .effort(let reps, _) = item.prescription, exercise?.effortUnit == .reps,
              loadFields.contains(where: { !$0.isOptional }),
              entry.loads.values.allSatisfy({ $0 <= 0 }),
              !hasComputedTarget(for: item),
              history.lastExposure(exerciseID: exerciseID) == nil,
              lastSetReference(for: item, exercise: exercise) == nil else { return nil }
        return "Pick a weight you could lift about \(reps.lowerBound + 2) times, and stop at \(reps.lowerBound)."
    }

    private func lastProgressionOptionID(for item: PlannedItem, exercise: Exercise?) -> String? {
        guard let exercise, !exercise.progressionOptions.isEmpty else { return nil }
        if let state,
           let itemIndex = state.plan.items.firstIndex(where: { $0.id == item.id }),
           itemIndex > 0 {
            for priorItem in state.plan.items[..<itemIndex].reversed() where
                priorItem.role == .work
                    && priorItem.exerciseID == item.exerciseID
                    && state[entry: priorItem.id].status == .confirmed {
                if let optionID = state[entry: priorItem.id].progressionOptionID {
                    return optionID
                }
                if let optionID = loggedSet(for: priorItem)?.progressionOptionID {
                    return optionID
                }
            }
        }
        return targets.lastProgressionOptionID(for: item, exercise: exercise)
    }

    /// The most recent completed set of this exercise earlier in the active
    /// workout. Unlike prior-workout history, this intentionally reads only
    /// the in-flight session's persisted facts.
    private func lastSetReference(
        for item: PlannedItem,
        exercise: Exercise?
    ) -> TargetEntryReference? {
        guard let state,
              let itemIndex = state.plan.items.firstIndex(where: { $0.id == item.id }),
              itemIndex > 0 else { return nil }

        for priorItem in state.plan.items[..<itemIndex].reversed() where
            priorItem.role == .work
                && priorItem.exerciseID == item.exerciseID
                && state[entry: priorItem.id].status == .confirmed {
            guard let set = loggedSet(for: priorItem) else { continue }
            return targets.entryReference(
                for: set,
                item: item,
                exercise: exercise,
                id: "last-set",
                label: "Last set"
            )
        }
        return nil
    }

    func applyEntryReference(_ reference: TargetEntryReference, for item: PlannedItem) {
        mutateState { state in
            var entry = state[entry: item.id]
            entry.loads = reference.loads
            entry.effort = reference.effort
            entry.firstSetEffort = reference.firstSetEffort
            entry.progressionOptionID = reference.progressionOptionID
            state[entry: item.id] = entry
        }
    }

    func setProgressionOption(_ optionID: String, for item: PlannedItem) {
        guard let exercise = exercise(for: item),
              exercise.progressionOptions.contains(where: { $0.id == optionID }) else { return }
        mutateState { state in
            var entry = state[entry: item.id]
            let baseFieldIDs = Set(targets.loadFields(for: item, exercise: exercise).map(\.id))
            let activeConditionalID = exercise.progressionOption(id: optionID)?.load?.id
            for option in exercise.progressionOptions {
                guard let fieldID = option.load?.id,
                      fieldID != activeConditionalID,
                      !baseFieldIDs.contains(fieldID) else { continue }
                entry.loads.removeValue(forKey: fieldID)
            }
            entry.progressionOptionID = optionID
            state[entry: item.id] = entry
            if let slotID = item.slotID {
                for futureItem in state.plan.items where
                    futureItem.role == .work
                        && futureItem.slotID == slotID
                        && futureItem.round > item.round
                        && state.entries[futureItem.id]?.status != .confirmed {
                    var future = state[entry: futureItem.id]
                    for option in exercise.progressionOptions {
                        guard let fieldID = option.load?.id,
                              fieldID != activeConditionalID,
                              !baseFieldIDs.contains(fieldID) else { continue }
                        future.loads.removeValue(forKey: fieldID)
                    }
                    future.progressionOptionID = optionID
                    state[entry: futureItem.id] = future
                }
            }
        }
    }

    /// Applies one keypad draft. Loads and effort need a finished, non-negative
    /// expression (effort also a whole number); anything else leaves the
    /// previous value in place rather than storing something the athlete
    /// didn't mean. Measurements evaluate inside `setMeasurement`.
    func applyEntryEditorDraft(fieldID: String, draft: String, for item: PlannedItem) {
        if fieldID == ExerciseEntryEditorFieldID.measurement(.left) {
            setMeasurement(draft, side: .left, for: item.id)
            return
        } else if fieldID == ExerciseEntryEditorFieldID.measurement(.right) {
            setMeasurement(draft, side: .right, for: item.id)
            return
        } else if fieldID == ExerciseEntryEditorFieldID.measurement(nil) {
            setMeasurement(draft, side: nil, for: item.id)
            return
        }
        let value: Double
        if draft.isEmpty {
            value = 0
        } else if let evaluated = NumericExpression.parse(draft).value {
            value = evaluated
        } else {
            return
        }
        guard value >= 0 else { return }
        if fieldID.hasPrefix("load:") {
            setLoad(value, field: String(fieldID.dropFirst(5)), for: item.id)
        } else if fieldID == ExerciseEntryEditorFieldID.firstSet {
            guard let whole = EntryValidation.wholeNumber(value) else { return }
            setFirstSetEffort(whole, for: item.id)
        } else if fieldID == ExerciseEntryEditorFieldID.effort {
            guard let whole = EntryValidation.wholeNumber(value) else { return }
            setEffort(whole, for: item.id)
        }
    }

    /// The exercise's measurement when this session actually takes it.
    internal func takenMeasurement(for exercise: Exercise?) -> MeasurementSpec? {
        guard let plan = state?.plan, let measurement = exercise?.measurement,
              measurement.isTaken(in: plan) else { return nil }
        return measurement
    }

    /// Stored measurement texts of the cells this exercise shows.
    internal func measurementTexts(of entry: EntryState, exercise: Exercise?) -> [String] {
        exercise?.sides.isPerSide == true
            ? [entry.leftMeasurementText, entry.rightMeasurementText]
            : [entry.measurementText]
    }

    private func entryEditorFields(
        item: PlannedItem,
        exercise: Exercise?,
        entry: EntryState,
        loadFields: [ExerciseLoadInput],
        suggestedTarget: SlotTarget?,
        targetLoadFieldID: String?,
        isTempoItem: Bool,
        progressionOptionID: String?
    ) -> [ExerciseEntryEditorField] {
        var fields: [ExerciseEntryEditorField] = []
        if let exercise, !exercise.progressionOptions.isEmpty {
            let selected = exercise.progressionOption(id: progressionOptionID)
            fields.append(ExerciseEntryEditorField(
                id: ExerciseEntryEditorFieldID.progressionOption,
                label: "progression",
                valueText: selected?.label ?? "-",
                options: exercise.progressionOptions.map {
                    ExerciseEntryEditorOption(id: $0.id, label: $0.label)
                }
            ))
        }
        fields.append(contentsOf: loadFields.map { field in
            let enteredValue = entry.loads[field.id] ?? 0
            let suggestedValue = field.id == targetLoadFieldID ? suggestedTarget?.loadValue ?? 0 : 0
            let hasEnteredValue = entry.loads[field.id] != nil
            return ExerciseEntryEditorField(
                id: ExerciseEntryEditorFieldID.load(field.id),
                label: "\(field.label) (\(field.unit.label(for: exercise)))",
                valueText: display(hasEnteredValue ? enteredValue : suggestedValue),
                isRequired: !field.isOptional
            )
        })
        if !isTempoItem {
            if item.prescription.isRestPause {
                fields.append(ExerciseEntryEditorField(
                    id: ExerciseEntryEditorFieldID.firstSet,
                    label: "first set",
                    valueText: display(entry.firstSetEffort ?? 0)
                ))
            }
            fields.append(ExerciseEntryEditorField(
                id: ExerciseEntryEditorFieldID.effort,
                label: item.prescription.isRestPause ? "RP total" : (exercise?.effortUnit.inputLabel ?? "reps"),
                valueText: display(entry.effort > 0 ? entry.effort : suggestedTarget?.effortValue ?? 0)
            ))
        }
        if let measurement = takenMeasurement(for: exercise) {
            if exercise?.sides.isPerSide == true {
                fields.append(ExerciseEntryEditorField(
                    id: ExerciseEntryEditorFieldID.measurement(.left),
                    label: "Left \(measurement.unit)",
                    valueText: text(entry.leftMeasurementText)
                ))
                fields.append(ExerciseEntryEditorField(
                    id: ExerciseEntryEditorFieldID.measurement(.right),
                    label: "Right \(measurement.unit)",
                    valueText: text(entry.rightMeasurementText)
                ))
            } else {
                fields.append(ExerciseEntryEditorField(
                    id: ExerciseEntryEditorFieldID.measurement(nil),
                    label: "\(measurement.label) (\(measurement.unit))",
                    valueText: text(entry.measurementText)
                ))
            }
        }
        return fields
    }

    private func display(_ value: Double) -> String {
        value > 0 ? Format.compact(value) : "-"
    }

    private func text(_ value: String) -> String {
        value.isEmpty ? "-" : value
    }
}
