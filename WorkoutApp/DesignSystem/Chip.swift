import SwiftUI

/// A category/status chip — tinted text, a hairline border in the same
/// tint, transparent fill.
struct Chip: View {
    let text: String
    var color: Color = Theme.dim

    var body: some View {
        Text(text.uppercased())
            .sessionFont(10, weight: .bold)
            .tracking(0.6)
            .foregroundStyle(color)
            // Every chip must fail by truncating, never by wrapping
            // mid-word ("Failur e") — a hard backstop alongside whatever
            // layout keeps a given chip row from compressing.
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, 8)
            .padding(.vertical, 2)
            .overlay {
                Capsule().stroke(color.opacity(0.45), lineWidth: 1)
            }
    }
}
