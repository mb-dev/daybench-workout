import SwiftUI

/// A cell's approval state, shown as a chrome badge — the Wall's whole
/// point is making this visible at a glance across the entire app instead
/// of buried in a tracker.
enum WallCellStatus: String {
    case shipped
    case proposed
    case needsReview = "needs review"

    var tint: Color {
        switch self {
        case .shipped: Theme.beat
        case .proposed: Theme.matched
        case .needsReview: Theme.missed
        }
    }
}

/// Stable identifier for one Wall cell — the join key between a cell's
/// position in the scroll (`WallCell(id:)`), `ScrollViewReader`
/// scroll-to-target, and `WallHotspot.destinationCellID`.
typealias WallCellID = String

/// Layout constants shared by `WallSection`/`WallCell` — pulled out of
/// `WallCell` itself because Swift doesn't allow a stored static property
/// on a generic type.
enum WallLayout {
    static let cellWidth: CGFloat = 393
}

/// One row of the taxonomy/section grouping: a titled, subtitled group of
/// cells, rendered as a header followed by a flow of `WallCell`s.
struct WallSection<Content: View>: View {
    let title: String
    let subtitle: String
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title.uppercased())
                    .font(.system(size: 13, weight: .bold))
                    .tracking(1.2)
                    .foregroundStyle(Theme.ink)
                Text(subtitle)
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.dim)
            }
            .padding(.horizontal, 20)

            // A `LazyVGrid`, not a nested `ScrollView` — the whole Wall is
            // ONE `ScrollView` (see `DesignWallRootView`) so a single
            // `ScrollViewReader` can `scrollTo(_:)` any cell's `id()`
            // regardless of which section it's in; a per-section
            // horizontal `ScrollView` would be invisible to that proxy.
            // Wraps to multiple columns on a wide window (Mac "Designed
            // for iPhone"), single column on an actual iPhone-width run.
            LazyVGrid(columns: [GridItem(.adaptive(minimum: WallLayout.cellWidth), spacing: 20, alignment: .top)], alignment: .leading, spacing: 20) {
                content()
            }
            .padding(.horizontal, 20)
        }
        .padding(.vertical, 18)
        .background(Theme.frame)
    }
}

/// Per-cell chrome, OUTSIDE the 393pt rendered content: label, caption
/// ("what is this · how you get here"), and a status badge. The rendered
/// content is always hit-testable — real controls (`ExerciseDetailLink`,
/// `WorkoutDetailLink`, etc.) are the sitemap now, reached via the
/// `\.navigate` handler `DesignWallRootView` injects, which scrolls to and
/// flashes the destination cell instead of pushing. A stray tap mutating
/// a cell's own fixture state (e.g. the tempo bench's stopwatch) is
/// acceptable — every cell's data is a per-render fixture, never shared.
struct WallCell<Content: View>: View {
    let id: WallCellID
    let label: String
    let caption: String
    let status: WallCellStatus
    var height: CGFloat = 780
    /// Set only by the sole cell of a single-cell section (see
    /// `DesignWallRootView.cell(...)`) to its enclosing section's title —
    /// `nil` for every cell in a multi-cell section. When set, this cell
    /// is the section's whole content, so the section header (title +
    /// subtitle, drawn by `WallSection`/`WallCaptureCoordinator` just
    /// above) already carries the identity this cell's own label row
    /// would otherwise repeat. Compared case-insensitively since chrome
    /// text casing varies (section titles render `.uppercased()`, cell
    /// labels don't).
    var enclosingSectionTitle: String? = nil
    /// Same collapse, one line down: the section's subtitle, compared
    /// against `caption` — drop the caption too if it says nothing the
    /// subtitle didn't already.
    var enclosingSectionSubtitle: String? = nil
    /// Set by `DesignWallRootView` while its hotspot-flash animation is
    /// targeting this cell — a brief highlight ring, not a persistent
    /// selection state.
    var isFlashHighlighted: Bool = false
    @ViewBuilder var content: () -> Content

    /// True when this cell is its section's only cell AND its label just
    /// restates the section title (e.g. section "Home" → cell "Home") —
    /// the "HOME → Home → [Home screen]" redundant-chrome case. Multi-cell
    /// sections never set `enclosingSectionTitle`, so they're never
    /// affected.
    private var labelDuplicatesSectionTitle: Bool {
        guard let enclosingSectionTitle else { return false }
        return label.caseInsensitiveCompare(enclosingSectionTitle) == .orderedSame
    }

    private var captionDuplicatesSectionSubtitle: Bool {
        guard let enclosingSectionSubtitle else { return false }
        return caption.caseInsensitiveCompare(enclosingSectionSubtitle) == .orderedSame
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                if !labelDuplicatesSectionTitle {
                    Text(label)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Theme.ink)
                }
                Spacer()
                Text(status.rawValue.uppercased())
                    .font(.system(size: 9, weight: .bold))
                    .tracking(0.6)
                    .foregroundStyle(status.tint)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .overlay(Capsule().stroke(status.tint.opacity(0.5), lineWidth: 1))
            }
            if !(labelDuplicatesSectionTitle && captionDuplicatesSectionSubtitle) {
                Text(caption)
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.dim)
                    .fixedSize(horizontal: false, vertical: true)
            }

            content()
                .frame(width: WallLayout.cellWidth, height: height, alignment: .top)
                .clipShape(RoundedRectangle(cornerRadius: 20))
                .overlay {
                    RoundedRectangle(cornerRadius: 20)
                        .stroke(isFlashHighlighted ? Theme.beat : Theme.edge, lineWidth: isFlashHighlighted ? 3 : 1)
                }
                .animation(.easeOut(duration: 0.25), value: isFlashHighlighted)
        }
        .frame(width: WallLayout.cellWidth)
        .id(id)
    }
}
