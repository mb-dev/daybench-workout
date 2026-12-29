import SwiftData
import SwiftUI
import WorkoutCore
import WorkoutFlow

struct LoggedSetEditSheet: View {
    let set: LoggedSet
    let linkedSets: [LoggedSet]
    var onSubmit: ((LoggedSetCorrection) -> Bool)? = nil

    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss

    @State private var selectedFieldID: String
    /// The saved value of every field, as text.
    @State private var fieldDrafts: [String: String]
    /// What is being typed into the selected field. Kept apart from
    /// `fieldDrafts` so that selecting a field (which starts a fresh
    /// buffer) never erases the value it already holds.
    @State private var typingDraft = ""
    @State private var noteText: String
    @State private var selectedExerciseID: String
    @State private var showingExercisePicker = false
    @State private var saveError: String?

    private let unit = WeightUnit.current

    init(
        set: LoggedSet,
        linkedSets: [LoggedSet] = [],
        onSubmit: ((LoggedSetCorrection) -> Bool)? = nil
    ) {
        self.set = set
        self.linkedSets = linkedSets
        self.onSubmit = onSubmit
        let unit = WeightUnit.current
        let drafts = set.editorDrafts(displayUnit: unit)
        let fields = set.editorFields(drafts: drafts, displayUnit: unit)
        _selectedFieldID = State(initialValue: fields.first?.id ?? LoggedSetEditFieldID.field(LoggedSetField.repsID))
        _fieldDrafts = State(initialValue: drafts)
        _noteText = State(initialValue: set.note ?? "")
        _selectedExerciseID = State(initialValue: set.exerciseID)
    }

    var body: some View {
        VStack(spacing: 0) {
            Button {
                showingExercisePicker = true
            } label: {
                Label("Change exercise", systemImage: "arrow.triangle.2.circlepath")
                    .sessionFont(12, weight: .semibold)
                    .foregroundStyle(Theme.matched)
            }
            .padding(.top, 8)

            ExerciseEntryEditorView(
                title: selectedExercise?.name ?? set.exerciseName,
                subtitles: ["Edit logged set"] + measurementPrompt,
                fields: editorFields,
                selectedFieldID: $selectedFieldID,
                draft: $typingDraft,
                noteText: $noteText,
                onFieldChanged: applyDraft(fieldID:draft:),
                onConfirm: save,
                onDismiss: { dismiss() }
            )
        }
        .sheet(isPresented: $showingExercisePicker) {
            ExercisePickerView(
                selectedExerciseID: $selectedExerciseID,
                policy: .compatibleCorrections(sourceExerciseID: set.exerciseID)
            )
        }
        .alert("Could Not Save Correction", isPresented: Binding(
            get: { saveError != nil },
            set: { if !$0 { saveError = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(saveError ?? "Try again.")
        }
    }

    private var editorFields: [ExerciseEntryEditorField] {
        return set.editorFields(drafts: fieldDrafts, displayUnit: unit)
    }

    /// What the measurement's number means, shown when the set has one.
    private var measurementPrompt: [String] {
        guard editorFields.contains(where: { $0.id == LoggedSetEditFieldID.measurement }),
              let prompt = Catalog.exercise(id: set.exerciseID)?.measurement?.prompt else { return [] }
        return [prompt]
    }

    private var selectedExercise: Exercise? {
        Catalog.exercise(id: selectedExerciseID)
    }

    private func applyDraft(fieldID: String, draft: String) {
        fieldDrafts[fieldID] = draft
    }

    private func save() {
        let correction = LoggedSetCorrection(
            fieldDrafts: fieldDrafts,
            displayUnit: unit,
            note: noteText,
            exerciseID: selectedExerciseID
        )
        if let onSubmit {
            guard onSubmit(correction) else {
                saveError = "The workout correction could not be saved."
                return
            }
        } else {
            do {
                try LoggedSetCorrectionService(modelContext: modelContext)
                    .apply(correction, to: [set] + linkedSets)
            } catch {
                saveError = error.localizedDescription
                return
            }
        }
        dismiss()
    }
}

struct ExercisePickerView: View {
    @Binding var selectedExerciseID: String
    var policy: ExerciseSelectionPolicy = .allCatalog
    @Environment(\.dismiss) private var dismiss
    @State private var searchText = ""

    private var exercises: [Exercise] {
        Catalog.exerciseSelectionOptions(
            policy: policy,
            preferredID: selectedExerciseID,
            allowedIDs: ProgramLibrary.activeProgram()?.referencedExerciseIDs
        ).filter { exercise in
            searchText.isEmpty
                || exercise.name.localizedCaseInsensitiveContains(searchText)
                || exercise.pattern.localizedCaseInsensitiveContains(searchText)
        }
    }

    var body: some View {
        NavigationStack {
            List(exercises) { exercise in
                Button {
                    selectedExerciseID = exercise.id
                    dismiss()
                } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(exercise.name)
                            Text(exercise.pattern)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        if exercise.id == selectedExerciseID {
                            Image(systemName: "checkmark")
                        }
                    }
                }
                .foregroundStyle(.primary)
            }
            .searchable(text: $searchText, prompt: "Exercise name")
            .navigationTitle("Change Exercise")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
        .preferredColorScheme(.dark)
    }
}
