import Foundation
import SwiftUI
import WorkoutCore

// MARK: - LogField

/// Labeled numeric input column used in exercise logging. It keeps a string
/// draft while editing so an empty field is allowed between two numbers, then
/// writes parsed values back to the model.
struct LogField: View {
    let label: String
    @Binding var value: Double
    var keyboardType: UIKeyboardType = .numberPad
    var range: ClosedRange<Double> = 0...999
    @State private var draftText: String
    @FocusState private var isFocused: Bool

    init(
        label: String,
        value: Binding<Double>,
        keyboardType: UIKeyboardType = .numberPad,
        range: ClosedRange<Double> = 0...999
    ) {
        self.label = label
        self._value = value
        self.keyboardType = keyboardType
        self.range = range
        self._draftText = State(initialValue: LogFieldText.displayText(for: value.wrappedValue))
    }

    var body: some View {
        VStack(spacing: 2) {
            Text(label)
                .font(.caption2)
                .foregroundStyle(.tertiary)
            TextField("0", text: textBinding)
                .keyboardType(keyboardType)
                .multilineTextAlignment(.center)
                .frame(width: 56)
                .padding(.vertical, 6)
                .background(.secondary.opacity(0.1))
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .font(.body.monospacedDigit())
                .focused($isFocused)
                .onChange(of: value) { _, newValue in
                    let clamped = newValue.clamped(to: range)
                    if clamped != newValue {
                        value = clamped
                    } else if !isFocused {
                        draftText = LogFieldText.displayText(for: clamped)
                    }
                }
                .onChange(of: isFocused) { _, focused in
                    if !focused {
                        draftText = LogFieldText.displayText(for: value.clamped(to: range))
                    }
                }
        }
    }

    private var textBinding: Binding<String> {
        Binding(
            get: { draftText },
            set: { newText in
                draftText = newText
                let result = LogFieldText.editResult(for: newText, range: range)
                if let parsedValue = result.value {
                    value = parsedValue
                }
                if let replacementText = result.replacementText {
                    draftText = replacementText
                }
            }
        )
    }
}

enum LogFieldText {
    struct EditResult: Equatable {
        var value: Double?
        var replacementText: String?
    }

    static func editResult(for text: String, range: ClosedRange<Double>) -> EditResult {
        let normalized = text
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: ",", with: "")

        guard !normalized.isEmpty else {
            return EditResult(value: 0, replacementText: nil)
        }

        guard let parsed = Double(normalized) else {
            return EditResult(value: nil, replacementText: nil)
        }

        let clamped = parsed.clamped(to: range)
        return EditResult(
            value: clamped,
            replacementText: clamped == parsed ? nil : displayText(for: clamped)
        )
    }

    static func displayText(for value: Double) -> String {
        guard value > 0 else { return "" }

        var text = String(format: "%.2f", value)
        while text.last == "0" {
            text.removeLast()
        }
        if text.last == "." {
            text.removeLast()
        }
        return text
    }
}
