import SwiftUI

/// The app's one call-to-action button — prominent (filled chalk, dark
/// label: every screen is dark-themed and `.borderedProminent` does not
/// reliably auto-flip its label there) or quiet (bordered). Tint is
/// baked in so no call site can leak the system accent.
struct CTAButton: View {
    let title: String
    var icon: String? = nil
    var isProminent: Bool = true
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Group {
                if let icon {
                    Label(title, systemImage: icon)
                } else {
                    Text(title)
                }
            }
            .frame(maxWidth: .infinity)
            .foregroundStyle(isProminent ? Theme.frame : Theme.ink)
        }
        .buttonStyle(CTAButtonStyle(isProminent: isProminent))
        .controlSize(.large)
        .tint(Theme.ink)
    }
}

private struct CTAButtonStyle: ButtonStyle {
    let isProminent: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        Group {
            if isProminent {
                configuration.label
                    .padding(.vertical, 12)
                    .background(Theme.ink.opacity(configuration.isPressed ? 0.8 : 1))
                    .clipShape(RoundedRectangle(cornerRadius: 12))
            } else {
                configuration.label
                    .padding(.vertical, 12)
                    .overlay { RoundedRectangle(cornerRadius: 12).stroke(Theme.edge, lineWidth: 1) }
                    .opacity(configuration.isPressed ? 0.7 : 1)
            }
        }
        .sessionFont(15, weight: .semibold)
        // Flattened first, so dimming keeps the label apart from its fill.
        .compositingGroup()
        .opacity(isEnabled ? 1 : 0.45)
        .scaleEffect(configuration.isPressed && !reduceMotion ? 0.985 : 1)
        .animation(reduceMotion ? nil : AppMotion.animation(.press), value: configuration.isPressed)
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
