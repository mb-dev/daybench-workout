import Foundation
import WorkoutCore

/// What a keypad key does to the entry sheet's selection and draft. Pure,
/// so the rules (plate math on the shown value, "next" wrapping) are tested
/// without a view.
public struct EntryKeypadInput: Equatable, Sendable {
    public var selectedFieldID: String
    public var draft: String

    public init(selectedFieldID: String, draft: String) {
        self.selectedFieldID = selectedFieldID
        self.draft = draft
    }

    /// Whether the key changed the draft (so the caller should push it to
    /// the model). "next" only moves the selection — pushing its empty
    /// draft would wipe the cell it lands on.
    public enum Outcome: Equatable, Sendable {
        case draftChanged
        case selectionMoved
        case ignored
    }

    @discardableResult
    public mutating func apply(key: String, valueFields: [ExerciseEntryEditorField]) -> Outcome {
        switch key {
        case "next":
            guard !valueFields.isEmpty else { return .ignored }
            if let index = valueFields.firstIndex(where: { $0.id == selectedFieldID }) {
                selectedFieldID = valueFields[(index + 1) % valueFields.count].id
            } else {
                selectedFieldID = valueFields[0].id
            }
            draft = ""
            return .selectionMoved
        case ".":
            // The number being typed is whatever follows the last operator
            // (empty right after one, so "0.5+" can take a new decimal).
            let currentNumber = draft.reversed().prefix { !"+-×÷".contains($0) }
            if !currentNumber.contains(".") {
                draft.append(currentNumber.isEmpty ? "0." : ".")
            }
        case "+", "-", "×", "÷":
            // Plate math works on what the cell shows: with nothing typed,
            // start from its current number (135, then "+10", is 145).
            if draft.isEmpty,
               let shown = valueFields.first(where: { $0.id == selectedFieldID })?.valueText,
               NumericExpression.parse(shown).value != nil {
                draft = shown
            }
            if NumericExpression.parse(draft).value != nil { draft.append(key) }
        case "⌫":
            if !draft.isEmpty { draft.removeLast() }
        default:
            guard key.count == 1, key.first?.isNumber == true else { return .ignored }
            draft.append(key)
        }
        return .draftChanged
    }
}
