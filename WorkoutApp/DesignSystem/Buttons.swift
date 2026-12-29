import SwiftUI

/// The four ranks of a button. A screen has at most one `main`, and what
/// removes something stands last, never beside it.
enum ButtonRank {
    /// Filled ink.
    case main
    /// Outlined.
    case second
    /// Ink text only.
    case quiet
    /// Red text: removes something.
    case destructive
}

/// The look of a rank. `main` and `second` side by side have the same
/// height and shape; nothing is smaller than a thumb.
struct AppButtonStyle: ButtonStyle {
    let rank: ButtonRank
    /// For a button inside a row of a card.
    var isCompact = false
    var fillsWidth = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isEnabled) private var isEnabled

    private var height: CGFloat {
        switch rank {
        case .main, .second: isCompact ? 44 : 50
        case .quiet, .destructive: 44
        }
    }

    private var textColor: Color {
        switch rank {
        case .main: Theme.frame
        case .second, .quiet: Theme.ink
        case .destructive: Theme.missed
        }
    }

    private var hasShape: Bool { rank == .main || rank == .second }

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .sessionFont(isCompact ? 14 : 15, weight: .semibold)
            .multilineTextAlignment(.center)
            .foregroundStyle(textColor)
            .padding(.horizontal, hasShape ? 14 : 4)
            .padding(.vertical, 6)
            .frame(maxWidth: fillsWidth ? .infinity : nil, minHeight: height)
            .background {
                if rank == .main {
                    RoundedRectangle(cornerRadius: 12).fill(Theme.ink)
                } else if rank == .second {
                    RoundedRectangle(cornerRadius: 12).strokeBorder(Theme.outline, lineWidth: 1)
                }
            }
            .contentShape(Rectangle())
            // Flattened first, so dimming keeps the label apart from its fill.
            .compositingGroup()
            .opacity(isEnabled ? (configuration.isPressed ? 0.75 : 1) : 0.45)
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.985 : 1)
            .animation(reduceMotion ? nil : AppMotion.animation(.press), value: configuration.isPressed)
    }
}

extension ButtonStyle where Self == AppButtonStyle {
    static func app(_ rank: ButtonRank, isCompact: Bool = false, fillsWidth: Bool = true) -> AppButtonStyle {
        AppButtonStyle(rank: rank, isCompact: isCompact, fillsWidth: fillsWidth)
    }
}

/// A full-width button that says what happens.
struct CTAButton: View {
    let title: String
    var icon: String? = nil
    var rank: ButtonRank = .main
    var isCompact = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            if let icon {
                Label(title, systemImage: icon)
            } else {
                Text(title)
            }
        }
        .buttonStyle(.app(rank, isCompact: isCompact))
    }
}

/// A round symbol button in a tab's header. The symbol is small, the target
/// is not, and the name says what it opens.
struct HeaderIcon: View {
    let systemImage: String

    var body: some View {
        Image(systemName: systemImage)
            .font(.system(size: 15))
            .foregroundStyle(Theme.ink)
            .frame(width: 34, height: 34)
            .overlay { Circle().stroke(Theme.outline, lineWidth: 1) }
            .frame(width: 44, height: 44)
            .contentShape(Rectangle())
    }
}

/// Visual acknowledgement for direct workout controls. It deliberately has
/// no haptic; tactile feedback belongs to completed workout events.
struct AppPressButtonStyle: ButtonStyle {
    var pressedScale = 0.94
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? pressedScale : 1)
            .opacity(configuration.isPressed ? 0.72 : 1)
            .animation(reduceMotion ? nil : AppMotion.animation(.press), value: configuration.isPressed)
    }
}
