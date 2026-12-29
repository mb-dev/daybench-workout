import SwiftUI

/// The app's one list/navigation row: optional leading accessory, a
/// title with optional subtitle, optional trailing accessory, and a
/// chevron. Replaces the ten hand-built icon·title·subtitle·trailing
/// rows the tabs each grew separately. Wrap in `Card()` (and a `Button`
/// or routed link) at the call site.
struct NavRow<Leading: View, Trailing: View>: View {
    let title: String
    var subtitle: String? = nil
    var subtitleLineLimit: Int = 1
    var showsChevron: Bool = true
    @ViewBuilder var leading: () -> Leading
    @ViewBuilder var trailing: () -> Trailing

    var body: some View {
        HStack(spacing: 10) {
            leading()
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .sessionFont(14, weight: .semibold)
                    .foregroundStyle(Theme.ink)
                    .lineLimit(1)
                if let subtitle {
                    Text(subtitle)
                        .sessionFont(11)
                        .foregroundStyle(Theme.dim)
                        .lineLimit(subtitleLineLimit)
                }
            }
            Spacer(minLength: 6)
            trailing()
            if showsChevron {
                Image(systemName: "chevron.right")
                    .sessionFont(10)
                    .foregroundStyle(Theme.faint)
            }
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
    }
}

extension NavRow where Leading == EmptyView {
    init(
        title: String,
        subtitle: String? = nil,
        subtitleLineLimit: Int = 1,
        showsChevron: Bool = true,
        @ViewBuilder trailing: @escaping () -> Trailing
    ) {
        self.init(
            title: title,
            subtitle: subtitle,
            subtitleLineLimit: subtitleLineLimit,
            showsChevron: showsChevron,
            leading: { EmptyView() },
            trailing: trailing
        )
    }
}

extension NavRow where Leading == EmptyView, Trailing == EmptyView {
    init(title: String, subtitle: String? = nil, subtitleLineLimit: Int = 1, showsChevron: Bool = true) {
        self.init(
            title: title,
            subtitle: subtitle,
            subtitleLineLimit: subtitleLineLimit,
            showsChevron: showsChevron,
            leading: { EmptyView() },
            trailing: { EmptyView() }
        )
    }
}

/// A labeled metric cell for summary grids — caption label over a
/// monospaced-digit value. Replaces the five per-view `detailMetric`/
/// `metric`/`timingMetric` copies.
struct MetricCell: View {
    let label: String
    let value: String

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .sessionFont(10)
                .foregroundStyle(Theme.dim)
            Text(value)
                .sessionFont(15, weight: .semibold)
                .monospacedDigit()
                .foregroundStyle(Theme.ink)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A circular leading badge — category-tinted icon or station label.
struct RowBadge: View {
    var systemImage: String? = nil
    var text: String? = nil
    var color: Color = Theme.dim

    var body: some View {
        Group {
            if let systemImage {
                Image(systemName: systemImage)
                    .sessionFont(11, weight: .bold)
            } else if let text {
                Text(text)
                    .sessionFont(11, weight: .bold)
            }
        }
        .foregroundStyle(Theme.frame)
        .frame(width: 26, height: 26)
        .background(color)
        .clipShape(Circle())
    }
}
