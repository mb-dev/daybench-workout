import SwiftUI

/// One header grammar for every tab root — a large bold title with an
/// optional sub-line, standing in for the stock `navigationTitle`.
struct TabHeader: View {
    let title: String
    var subtitle: String? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .sessionFont(28, weight: .heavy)
                .foregroundStyle(Theme.ink)
            if let subtitle {
                Text(subtitle)
                    .sessionFont(13)
                    .foregroundStyle(Theme.dim)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 16)
        .padding(.top, 8)
        .padding(.bottom, 2)
    }
}

/// Every pushed screen gets one left-aligned custom title (+ optional
/// subtitle) in the content, instead of the system's centered
/// `navigationTitle`. The call site still sets `.navigationTitle("")`
/// (so the back chevron survives with no centered system title).
struct ScreenHeader: View {
    let title: String
    var subtitle: String? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .sessionFont(22, weight: .bold)
                .foregroundStyle(Theme.ink)
            if let subtitle {
                Text(subtitle)
                    .sessionFont(11)
                    .foregroundStyle(Theme.dim)
            }
        }
    }
}

/// A card's section header — title plus optional explainer line, in
/// tokens (replaces the system-font `SectionHeader`).
struct CardHeader: View {
    let title: String
    var subtitle: String? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .sessionFont(15, weight: .semibold)
                .foregroundStyle(Theme.ink)
            if let subtitle {
                Text(subtitle)
                    .sessionFont(11)
                    .foregroundStyle(Theme.dim)
            }
        }
    }
}

/// A tiny eyebrow label with a color key square — the quiet section
/// marker tiles use above their content.
struct SectionLabel: View {
    let text: String
    var color: Color = Theme.dim

    var body: some View {
        HStack(spacing: 8) {
            RoundedRectangle(cornerRadius: 2).fill(color).frame(width: 7, height: 7)
            Text(text.uppercased())
                .sessionFont(10, weight: .semibold)
                .tracking(0.6)
                .foregroundStyle(Theme.faint)
        }
    }
}
