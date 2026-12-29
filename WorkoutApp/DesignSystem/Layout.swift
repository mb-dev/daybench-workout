import SwiftUI

/// Side by side, or one under the other once the text is too large for a
/// line: words are never cut in the middle.
struct AdaptiveRow<Content: View>: View {
    var alignment: VerticalAlignment = .center
    var spacing: CGFloat = 8
    var stackedSpacing: CGFloat = 6
    @ViewBuilder let content: () -> Content
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        if dynamicTypeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: stackedSpacing, content: content)
                .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            HStack(alignment: alignment, spacing: spacing, content: content)
        }
    }
}

/// Lines of small things, such as a name and its badges: what no longer fits
/// goes to a line of its own.
struct WrapRow: Layout {
    var spacing: CGFloat = 6
    var lineSpacing: CGFloat = 4

    private struct Line {
        var indices: [Int] = []
        var width: CGFloat = 0
        var height: CGFloat = 0
    }

    private func lines(width: CGFloat, sizes: [CGSize]) -> [Line] {
        var lines: [Line] = []
        for (index, size) in sizes.enumerated() {
            if var last = lines.last, last.width + spacing + size.width <= width {
                last.indices.append(index)
                last.width += spacing + size.width
                last.height = max(last.height, size.height)
                lines[lines.count - 1] = last
            } else {
                lines.append(Line(indices: [index], width: size.width, height: size.height))
            }
        }
        return lines
    }

    private func sizes(_ subviews: Subviews, width: CGFloat) -> [CGSize] {
        subviews.map { $0.sizeThatFits(ProposedViewSize(width: width, height: nil)) }
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        let lines = lines(width: width, sizes: sizes(subviews, width: width))
        return CGSize(
            width: min(width, lines.map(\.width).max() ?? 0),
            height: lines.map(\.height).reduce(0, +) + lineSpacing * CGFloat(max(lines.count - 1, 0))
        )
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let sizes = sizes(subviews, width: bounds.width)
        var y = bounds.minY
        for line in lines(width: bounds.width, sizes: sizes) {
            var x = bounds.minX
            for index in line.indices {
                subviews[index].place(
                    at: CGPoint(x: x, y: y + (line.height - sizes[index].height) / 2),
                    proposal: ProposedViewSize(sizes[index])
                )
                x += sizes[index].width + spacing
            }
            y += line.height + lineSpacing
        }
    }
}

/// What a pushed screen shares: the page color, and a bar that takes the
/// page color and the title once the content scrolls under it. Goes on the
/// screen's `ScrollView`, whose content starts with a `ScreenHeader`.
private struct ScreenBar: ViewModifier {
    let title: String
    @State private var isScrolled = false

    func body(content: Content) -> some View {
        content
            .onScrollGeometryChange(for: Bool.self) { geometry in
                geometry.contentOffset.y + geometry.contentInsets.top > 30
            } action: { _, scrolled in
                isScrolled = scrolled
            }
            .background(Theme.bg)
            .preferredColorScheme(.dark)
            .navigationTitle(isScrolled ? title : "")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(Theme.bg, for: .navigationBar)
            .toolbarBackground(isScrolled ? .visible : .automatic, for: .navigationBar)
    }
}

extension View {
    func screenBar(_ title: String) -> some View {
        modifier(ScreenBar(title: title))
    }
}

/// What just happened at the bottom of the screen, with the way back.
struct UndoBar: View {
    let text: String
    let button: String
    let id: String
    let action: () -> Void

    var body: some View {
        HStack {
            Text(text)
                .sessionFont(15)
                .foregroundStyle(Theme.dim)
            Spacer()
            Button(button, action: action)
                .buttonStyle(.app(.quiet, fillsWidth: false))
                .accessibilityIdentifier(id)
        }
        .padding(.horizontal)
        .padding(.vertical, 6)
        .background(Theme.bg)
    }
}
