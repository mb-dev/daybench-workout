import SwiftUI

/// A category/status chip — tinted text, a hairline border in the same
/// tint, transparent fill.
struct Chip: View {
    let text: String
    var color: Color = Theme.dim
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        Text(text.uppercased())
            .sessionFont(10, weight: .bold)
            .tracking(0.6)
            .foregroundStyle(color)
            // Never broken in the middle of a word: one line that keeps its
            // width. Very large text may take more lines instead; a row of
            // chips is a `WrapRow`, which gives each its own line.
            .lineLimit(dynamicTypeSize.isAccessibilitySize ? 3 : 1)
            .fixedSize(horizontal: !dynamicTypeSize.isAccessibilitySize, vertical: true)
            .padding(.horizontal, 8)
            .padding(.vertical, 2)
            .overlay {
                RoundedRectangle(cornerRadius: 10).stroke(color.opacity(0.45), lineWidth: 1)
            }
    }
}
