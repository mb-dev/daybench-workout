import SwiftUI
import SwiftData
import Charts
import WorkoutCore
import WorkoutFlow

/// The ONE metadata edit sheet for both editable record types — the
/// conditioning and distance fields only render for a cardio log's draft.
struct RecordMetadataEditor: View {
    private enum Target {
        case session(WorkoutSession)
        case cardioLog(CardioSessionLog)
    }

    private let target: Target
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @State private var draft: RecordMetadataDraft
    @State private var saveError: String?

    init(session: WorkoutSession) {
        self.target = .session(session)
        self._draft = State(initialValue: RecordMetadataDraft(session: session))
    }

    init(log: CardioSessionLog) {
        self.target = .cardioLog(log)
        self._draft = State(initialValue: RecordMetadataDraft(log: log))
    }

    private var title: String {
        switch target {
        case .session: "Edit Session"
        case .cardioLog: "Edit Cardio"
        }
    }

    private var syncsLinkedWorkoutSummary: Bool {
        guard case .cardioLog(let log) = target else { return false }
        return log.session?.isCardioOnlySummary == true
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Workout") {
                    TextField("Workout name", text: $draft.workoutName)
                    DatePicker("Date", selection: $draft.date)
                }

                Section("Timing") {
                    Stepper(value: $draft.durationMinutes, in: 0...240) {
                        metadataRow("Minutes", value: "\(draft.durationMinutes)")
                    }
                    Stepper(value: $draft.durationRemainderSeconds, in: 0...59, step: 5) {
                        metadataRow("Seconds", value: "\(draft.durationRemainderSeconds)")
                    }
                    if draft.hasConditioningSplit {
                        Stepper(value: optionalBinding(\.conditioningMinutes), in: 0...240) {
                            metadataRow("Conditioning minutes", value: "\(draft.conditioningMinutes ?? 0)")
                        }
                        Stepper(value: optionalBinding(\.conditioningRemainderSeconds), in: 0...59, step: 5) {
                            metadataRow("Conditioning seconds", value: "\(draft.conditioningRemainderSeconds ?? 0)")
                        }
                        if !draft.conditioningDurationIsValid {
                            Text("Conditioning time must be at or below total time.")
                                .font(.caption)
                                .foregroundStyle(Theme.missed)
                        }
                    }
                }

                Section("Metrics") {
                    if draft.distanceMilesText != nil {
                        TextField("Distance (mi)", text: optionalTextBinding(\.distanceMilesText))
                            .keyboardType(.decimalPad)
                        if !draft.distanceMilesIsValid {
                            Text("Use a positive distance below 1,000 miles, or leave it blank.")
                                .font(.caption)
                                .foregroundStyle(Theme.missed)
                        }
                    }
                    TextField("Average HR", text: $draft.averageHeartRateText)
                        .keyboardType(.decimalPad)
                    if !draft.averageHeartRateIsValid {
                        Text("Use a number from 30 to 240, or leave it blank.")
                            .font(.caption)
                            .foregroundStyle(Theme.missed)
                    }
                }

                Section("Notes") {
                    TextEditor(text: $draft.note)
                        .frame(minHeight: 110)
                }

                if syncsLinkedWorkoutSummary {
                    Section {
                        Text("Saving also updates the linked workout session summary.")
                            .font(.caption)
                            .foregroundStyle(Theme.dim)
                    }
                }

                if let saveError {
                    Section {
                        Text(saveError)
                            .font(.caption)
                            .foregroundStyle(Theme.missed)
                    }
                }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", action: save)
                        .disabled(!draft.canSave)
                }
            }
        }
    }

    private func optionalBinding(_ keyPath: WritableKeyPath<RecordMetadataDraft, Int?>) -> Binding<Int> {
        Binding(
            get: { draft[keyPath: keyPath] ?? 0 },
            set: { draft[keyPath: keyPath] = $0 }
        )
    }

    private func optionalTextBinding(_ keyPath: WritableKeyPath<RecordMetadataDraft, String?>) -> Binding<String> {
        Binding(
            get: { draft[keyPath: keyPath] ?? "" },
            set: { draft[keyPath: keyPath] = $0 }
        )
    }

    private func metadataRow(_ label: String, value: String) -> some View {
        HStack {
            Text(label)
            Spacer()
            Text(value)
                .foregroundStyle(Theme.dim)
                .monospacedDigit()
        }
    }

    private func save() {
        switch target {
        case .session(let session):
            draft.apply(to: session)
        case .cardioLog(let log):
            draft.apply(to: log)
        }
        do {
            try modelContext.save()
            dismiss()
        } catch {
            modelContext.rollback()
            switch target {
            case .session(let session):
                draft = RecordMetadataDraft(session: session)
            case .cardioLog(let log):
                draft = RecordMetadataDraft(log: log)
            }
            saveError = error.localizedDescription
        }
    }
}
