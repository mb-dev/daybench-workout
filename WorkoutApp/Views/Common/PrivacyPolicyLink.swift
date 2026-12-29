import SwiftUI

/// The published privacy policy, next to the switches it explains.
struct PrivacyPolicyLink: View {
    static let url = URL(string: "https://github.com/mb-dev/daybench-workout/blob/main/PRIVACY.md")!

    var body: some View {
        Link("Privacy policy", destination: Self.url)
            .font(.caption)
            .underline()
            .foregroundStyle(Theme.dim)
            .accessibilityIdentifier("privacy-policy")
    }
}
