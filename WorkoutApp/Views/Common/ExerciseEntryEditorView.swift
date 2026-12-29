import SwiftUI
import WorkoutCore
import WorkoutFlow

struct ExerciseEntryEditorView: View {
    let title: String
    var subtitles: [String] = []
    var fields: [ExerciseEntryEditorField]
    var notePrompt: String = "Note (optional)"
    var showsNoteField = true
    var presets: [TargetEntryReference] = []
    /// Lines under the fields: what a first weight could be, or how to log
    /// without one.
    var hints: [String] = []
    var validationMessage: String?
    @Binding var selectedFieldID: String
    @Binding var draft: String
    @Binding var noteText: String
    var isConfirmEnabled = true
    var onFieldChanged: (String, String) -> Void
    var onOptionSelected: (String, String) -> Void = { _, _ in }
    var onPreset: (TargetEntryReference) -> Void = { _ in }
    var onConfirm: () -> Void
    var onDismiss: () -> Void

    private var valueFields: [ExerciseEntryEditorField] {
        fields.filter { $0.options.isEmpty }
    }

    var body: some View {
        VStack(spacing: 14) {
            header
            ScrollView {
                VStack(spacing: 10) {
                    if !presets.isEmpty {
                        presetRows
                    }
                    if fields.contains(where: { !$0.options.isEmpty }) {
                        selectionRows
                    }
                    if !valueFields.isEmpty {
                        valueRows
                    }
                    ForEach(hints, id: \.self) { hint in
                        Text(hint)
                            .sessionFont(14)
                            .foregroundStyle(Theme.dim)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    if let validationMessage {
                        Text(validationMessage)
                            .sessionFont(13)
                            .foregroundStyle(Theme.matched)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    if showsNoteField {
                        noteRow
                    }
                }
                .padding(.horizontal)
            }
            if valueFields.isEmpty {
                // Nothing to type (e.g. a tempo drill with no measurement):
                // a keypad would have no target.
                doneButton
                    .padding(.horizontal)
            } else {
                NumericKeypad(
                    operatorKeys: ["+", "-", "×", "÷"],
                    showsNext: valueFields.count >= 2,
                    isConfirmEnabled: isConfirmEnabled,
                    onConfirm: onConfirm,
                    onKey: applyKey
                )
                .padding(.horizontal)
            }
        }
        .padding(.vertical)
        .background(Theme.bg)
        .preferredColorScheme(.dark)
    }

    private var doneButton: some View {
        CTAButton(title: "Save", action: onConfirm)
        .disabled(!isConfirmEnabled)
        .accessibilityIdentifier("keypad-log")
    }

    private var presetRows: some View {
        VStack(spacing: 6) {
            ForEach(presets) { preset in
                Button {
                    draft = ""
                    onPreset(preset)
                } label: {
                    HStack(spacing: 10) {
                        Text(preset.label.uppercased())
                            .sessionFont(11, weight: .bold)
                            .tracking(0.8)
                            .foregroundStyle(Theme.dim)
                            .frame(width: 110, alignment: .leading)
                        Text(preset.detail)
                            .sessionMono(12, weight: .semibold)
                            .foregroundStyle(Theme.ink)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Image(systemName: "arrow.down.to.line.compact")
                            .font(.caption)
                            .foregroundStyle(Theme.faint)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 9)
                    .frame(minHeight: 44)
                    .background(Theme.card, in: RoundedRectangle(cornerRadius: 10))
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 0) {
            Color.clear.frame(width: 44, height: 1)
            titles.frame(maxWidth: .infinity)
            Button(action: onDismiss) {
                Image(systemName: "xmark")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Theme.ink)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Close")
        }
        .padding(.horizontal, 8)
    }

    private var titles: some View {
        VStack(spacing: 2) {
            Text(title)
                .sessionFont(16, weight: .heavy)
                .foregroundStyle(Theme.ink)
                .multilineTextAlignment(.center)
            ForEach(subtitles.filter { !$0.isEmpty }, id: \.self) { subtitle in
                Text(subtitle)
                    .sessionFont(13)
                    .foregroundStyle(Theme.dim)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.top, 8)
    }

    private var valueRows: some View {
        HStack(spacing: 8) {
            ForEach(valueFields) { field in
                valueCell(field)
            }
        }
    }

    private var selectionRows: some View {
        VStack(spacing: 8) {
            ForEach(fields.filter { !$0.options.isEmpty }) { field in
                Menu {
                    ForEach(field.options) { option in
                        Button {
                            draft = ""
                            onOptionSelected(field.id, option.id)
                        } label: {
                            if option.label == field.valueText {
                                Label(option.label, systemImage: "checkmark")
                            } else {
                                Text(option.label)
                            }
                        }
                    }
                } label: {
                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(field.label.uppercased())
                                .sessionFont(11, weight: .semibold)
                                .tracking(0.8)
                                .foregroundStyle(Theme.faint)
                            Text(field.valueText)
                                .sessionFont(14, weight: .bold)
                                .foregroundStyle(Theme.ink)
                                .multilineTextAlignment(.leading)
                        }
                        Spacer()
                        Image(systemName: "chevron.up.chevron.down")
                            .font(.caption)
                            .foregroundStyle(Theme.ink)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                    .background(Theme.card, in: RoundedRectangle(cornerRadius: 10))
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func valueCell(_ field: ExerciseEntryEditorField) -> some View {
        let isSelected = selectedFieldID == field.id
        return Button {
            selectedFieldID = field.id
            draft = ""
        } label: {
            VStack(spacing: 3) {
                Text(field.label.uppercased())
                    .sessionFont(11, weight: .semibold)
                    .tracking(0.8)
                    .foregroundStyle(Theme.faint)
                Text(isSelected && !draft.isEmpty ? draft : field.valueText)
                    .sessionMono(20, weight: .bold)
                    .foregroundStyle(Theme.ink)
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 10)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: 10))
            .overlay(
                RoundedRectangle(cornerRadius: 10)
                    .stroke(isSelected ? Theme.ink : .clear, lineWidth: 1.5)
            )
        }
        .buttonStyle(.plain)
    }

    private var noteRow: some View {
        Card(.row) {
            TextField(notePrompt, text: $noteText, axis: .vertical)
                .sessionFont(13)
                .foregroundStyle(Theme.ink)
                .tint(Theme.ink)
        }
    }

    private func applyKey(_ key: String) {
        var input = EntryKeypadInput(selectedFieldID: selectedFieldID, draft: draft)
        let outcome = input.apply(key: key, valueFields: valueFields)
        selectedFieldID = input.selectedFieldID
        draft = input.draft
        if outcome == .draftChanged {
            onFieldChanged(selectedFieldID, draft)
        }
    }
}
