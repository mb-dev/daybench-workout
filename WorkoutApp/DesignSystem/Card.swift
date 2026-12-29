import SwiftUI

/// The app's one card. Two styles, replacing the former
/// `SessionCard`/`ProgressCard` pair (and the `.regularMaterial`
/// light-theme rows that leaked onto dark screens):
/// - `.row` — a rail/list row: tight padding, natural width.
/// - `.tile` — a screen-section tile: looser padding, full width, its
///   content stacked leading-aligned.
enum CardStyle {
    case row, tile
}

struct Card<Content: View>: View {
    var style: CardStyle = .row
    var isElevated: Bool = false
    @ViewBuilder let content: () -> Content

    init(_ style: CardStyle = .row, isElevated: Bool = false, @ViewBuilder content: @escaping () -> Content) {
        self.style = style
        self.isElevated = isElevated
        self.content = content
    }

    private var cornerRadius: CGFloat { style == .tile ? 14 : 12 }

    var body: some View {
        Group {
            switch style {
            case .row:
                content()
                    .padding(10)
            case .tile:
                VStack(alignment: .leading, spacing: 8) {
                    content()
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .background(isElevated ? Theme.cardHi : Theme.card)
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius))
        .overlay {
            RoundedRectangle(cornerRadius: cornerRadius)
                .stroke(isElevated ? Theme.dim.opacity(0.5) : Theme.edge, lineWidth: 1)
        }
        .shadow(color: isElevated ? .black.opacity(0.35) : .clear, radius: 10, y: 4)
    }
}
