import SwiftUI
import WorkoutCore
import WorkoutFlow

struct EntrySheetView: View {
    @Bindable var engine: SessionEngine
    let item: PlannedItem
    /// The number that was tapped; without one the pad starts where the
    /// next number is expected.
    var openingFieldID: String?
    @Environment(\.dismiss) private var dismiss

    @State private var selectedFieldID: String = "effort"
    @State private var draft: String = ""
    @State private var noteText: String = ""
    @State private var appliedPreset = false

    private var editorModel: LiveExerciseEntryEditorModel {
        engine.entryEditorModel(for: item)
    }

    var body: some View {
        // Read once: building the model walks targets and history.
        let model = editorModel
        return ExerciseEntryEditorView(
            title: model.title,
            subtitles: model.subtitles,
            fields: model.fields,
            notePrompt: model.notePrompt,
            presets: model.presets,
            hints: [model.firstWeightHint, model.unloadedHint].compactMap(\.self),
            validationMessage: model.validationMessage,
            selectedFieldID: $selectedFieldID,
            draft: $draft,
            noteText: $noteText,
            isConfirmEnabled: model.canConfirm,
            onFieldChanged: applyDraft(fieldID:draft:),
            onOptionSelected: selectOption(fieldID:optionID:),
            onPreset: applyPreset,
            onConfirm: confirm,
            onDismiss: { dismiss() }
        )
        .onAppear {
            noteText = editorModel.noteText
            let opening = openingFieldID.flatMap { id in
                editorModel.valueFields.first { $0.id == id }?.id
                    // "Bodyweight" stands for either weight field.
                    ?? (id.hasPrefix("load:") ? editorModel.valueFields.first { $0.id.hasPrefix("load:") }?.id : nil)
            }
            selectedFieldID = opening ?? editorModel.selectedFieldID
            if let optionID = editorModel.progressionOptionID {
                engine.setProgressionOption(optionID, for: item)
            }
        }
        // What was typed so far is converted with the rest.
        .onChange(of: WeightUnit.current) { draft = "" }
        .onDisappear {
            engine.setNote(noteText, for: item.id)
        }
    }

    private func applyDraft(fieldID: String, draft: String) {
        engine.applyEntryEditorDraft(fieldID: fieldID, draft: draft, for: item)
    }

    private func selectOption(fieldID: String, optionID: String) {
        guard fieldID == ExerciseEntryEditorFieldID.progressionOption else { return }
        engine.setProgressionOption(optionID, for: item)
    }

    private func confirm() {
        guard editorModel.canConfirm else { return }
        engine.setNote(noteText, for: item.id)
        if item.role == .work, engine.state?.plan.roundStyle == .stations {
            if engine.hasComputedTarget(for: item), !appliedPreset {
                // The editor displays untouched target values as its defaults.
                // Fill only those still-untouched fields while preserving any
                // values the athlete changed before confirming.
                engine.confirmTarget(for: item)
            } else {
                engine.confirmEntry(for: item)
            }
        } else if engine.itemAwaitingResultID == item.id {
            // The drill's timer already finished; this was its last step.
            engine.completeTempoItem(item)
        }
        dismiss()
    }

    private func applyPreset(_ preset: TargetEntryReference) {
        draft = ""
        appliedPreset = true
        engine.applyEntryReference(preset, for: item)
    }
}
