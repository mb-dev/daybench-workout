import SwiftUI

/// The session's custom numeric keypad — digits, dot, backspace, an
/// optional "next" hop key beside 0, a hide key, and the big confirm
/// spanning two rows. The calculator keys stay behind one key. Pure input surface: what each key does belongs to
/// the caller.
struct NumericKeypad: View {
    /// Key height: 44pt is the minimum comfortable target with sweaty hands.
    private static let keyHeight: CGFloat = 46
    private static let spacing: CGFloat = 6

    var operatorKeys: [String] = []
    /// Shows "next" in the slot beside 0; the slot stays empty otherwise.
    var showsNext = false
    var isConfirmEnabled = true
    let onConfirm: () -> Void
    let onKey: (String) -> Void
    @State private var showsOperators = false

    var body: some View {
        // Four columns, not four rows: the confirm key is two keys tall,
        // and a row-based layout would stretch its whole row to fit it.
        let columns: [[String]] = [
            ["1", "4", "7", "."],
            ["2", "5", "8", "0"],
            ["3", "6", "9", showsNext ? "next" : ""],
            ["⌫", "go", operatorKeys.isEmpty ? "hide" : "calculator"],
        ]
        return VStack(spacing: Self.spacing) {
            HStack(alignment: .top, spacing: Self.spacing) {
                ForEach(Array(columns.enumerated()), id: \.offset) { _, column in
                    VStack(spacing: Self.spacing) {
                        ForEach(Array(column.enumerated()), id: \.offset) { _, key in
                            if key.isEmpty {
                                Color.clear.frame(height: Self.keyHeight)
                            } else if key == "go" {
                                confirmKey
                            } else {
                                keypadKey(key)
                            }
                        }
                    }
                }
            }
            if showsOperators {
                HStack(spacing: Self.spacing) {
                    ForEach(operatorKeys, id: \.self) { key in
                        keypadKey(key)
                    }
                }
            }
        }
    }

    private var confirmKey: some View {
        Button(action: onConfirm) {
            Image(systemName: "checkmark")
                .sessionFont(18, weight: .bold)
                .foregroundStyle(Theme.bg)
                .frame(maxWidth: .infinity)
                .frame(height: Self.keyHeight * 2 + Self.spacing)
                .background(Theme.ink)
                .clipShape(RoundedRectangle(cornerRadius: 10))
        }
        .buttonStyle(AppPressButtonStyle())
        .disabled(!isConfirmEnabled)
        .opacity(isConfirmEnabled ? 1 : 0.35)
        .accessibilityLabel("Log set")
        .accessibilityIdentifier("keypad-log")
    }

    private func keypadKey(_ key: String) -> some View {
        Button {
            if key == "calculator" {
                showsOperators.toggle()
            } else {
                onKey(key)
            }
        } label: {
            Group {
                if key == "calculator" {
                    Image(systemName: "plus.forwardslash.minus").sessionFont(16, weight: .semibold)
                } else if key.count == 1 {
                    Text(key).sessionMono(18, weight: .semibold)
                } else {
                    Text(key).sessionFont(12, weight: .semibold)
                }
            }
            .foregroundStyle(key == "⌫" || operatorKeys.contains(key) || key.count > 1 ? Theme.dim : Theme.ink)
            .frame(maxWidth: .infinity)
            .frame(height: Self.keyHeight)
            .background(Theme.card)
            .overlay { RoundedRectangle(cornerRadius: 10).stroke(Theme.edge, lineWidth: 1) }
            .clipShape(RoundedRectangle(cornerRadius: 10))
        }
        .buttonStyle(AppPressButtonStyle())
        .accessibilityLabel(Self.spokenName(of: key))
    }

    private static func spokenName(of key: String) -> String {
        switch key {
        case "⌫": "Delete"
        case ".": "Decimal point"
        case "next": "Next field"
        case "hide": "Close"
        case "calculator": "Calculator"
        case "+": "Plus"
        case "-": "Minus"
        case "×": "Times"
        case "÷": "Divided by"
        default: key
        }
    }
}
