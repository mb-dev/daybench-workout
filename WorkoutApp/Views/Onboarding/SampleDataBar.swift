import SwiftUI

/// Over every tab while the app shows made-up history.
struct SampleDataBar: View {
    let onLeave: () -> Void

    var body: some View {
        HStack {
            Label("Sample data", systemImage: "eyes")
                .sessionFont(12, weight: .semibold)
                .foregroundStyle(Theme.matched)
                .accessibilityIdentifier("sample-data")
            Spacer()
            Button("Leave", action: onLeave)
                .sessionFont(12, weight: .bold)
                .foregroundStyle(Theme.ink)
                .padding(.horizontal, 14)
                .padding(.vertical, 5)
                .overlay { Capsule().stroke(Theme.edge, lineWidth: 1) }
                .contentShape(Rectangle())
                .accessibilityLabel("Leave sample data")
                .accessibilityIdentifier("sample-leave")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 5)
        .background(Theme.bg)
    }
}
