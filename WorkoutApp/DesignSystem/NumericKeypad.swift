import SwiftUI

/// The session's custom numeric keypad — digits, dot, backspace, an
/// optional "next" hop key beside 0, a hide key, and the big confirm
/// spanning two rows. Pure input surface: what each key does belongs to
/// the caller.
struct NumericKeypad: View {
    /// Key height: 44pt is the minimum comfortable target with sweaty hands.
    private static let keyHeight: CGFloat = 44
    private static let spacing: CGFloat = 6

    var operatorKeys: [String] = []
    /// Shows "next" in the slot beside 0; the slot stays empty otherwise.
    var showsNext = false
    var isConfirmEnabled = true
    let onConfirm: () -> Void
    let onKey: (String) -> Void

    var body: some View {
        // Four columns, not four rows: the confirm key is two keys tall,
        // and a row-based layout would stretch its whole row to fit it.
        let columns: [[String]] = [
            ["1", "4", "7", "."],
            ["2", "5", "8", "0"],
            ["3", "6", "9", showsNext ? "next" : ""],
            ["⌫", "go", "hide"],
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
            if !operatorKeys.isEmpty {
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
        .accessibilityIdentifier("keypad-log")
    }

    private func keypadKey(_ key: String) -> some View {
        Button {
            onKey(key)
        } label: {
            Group {
                if key.count == 1 {
                    Text(key).sessionMono(18, weight: .semibold)
                } else {
                    Text(key).sessionFont(12, weight: .semibold)
                }
            }
            .foregroundStyle(key == "⌫" || operatorKeys.contains(key) || key == "hide" || key == "next" ? Theme.dim : Theme.ink)
            .frame(maxWidth: .infinity)
            .frame(height: Self.keyHeight)
            .background(Theme.card)
            .overlay { RoundedRectangle(cornerRadius: 10).stroke(Theme.edge, lineWidth: 1) }
            .clipShape(RoundedRectangle(cornerRadius: 10))
        }
        .buttonStyle(AppPressButtonStyle())
    }
}
