import SwiftUI

/// Settings and every page under it are made of these parts only: one title,
/// one card, one row, and three text sizes (28, 16, 13).
struct SettingsPage<Content: View>: View {
    let title: String
    var note: String?
    @ViewBuilder let content: () -> Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Text(title)
                    .sessionFont(28, weight: .bold)
                    .foregroundStyle(Theme.ink)
                    .accessibilityAddTraits(.isHeader)
                    .padding(.horizontal, 4)
                if let note {
                    Text(note)
                        .sessionFont(16)
                        .foregroundStyle(Theme.dim)
                        .padding(.top, 4)
                        .padding(.horizontal, 4)
                }
                content()
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 16)
            .padding(.bottom, 24)
        }
        .screenBar(title)
    }
}

/// Rows in one card, with a name above and small text below it.
struct SettingsSection<Content: View>: View {
    var title: String?
    var footer: String?
    @ViewBuilder let content: () -> Content

    init(_ title: String? = nil, footer: String? = nil, @ViewBuilder content: @escaping () -> Content) {
        self.title = title
        self.footer = footer
        self.content = content
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            if let title {
                Text(title)
                    .sessionFont(13, weight: .semibold)
                    .foregroundStyle(Theme.dim)
                    .accessibilityAddTraits(.isHeader)
                    .padding(.horizontal, 4)
            }
            VStack(alignment: .leading, spacing: 0) {
                Group(subviews: content()) { rows in
                    ForEach(rows) { row in
                        if row.id != rows.first?.id {
                            Rectangle().fill(Theme.edge).frame(height: 1)
                        }
                        row
                    }
                }
            }
            .background(Theme.card)
            .clipShape(RoundedRectangle(cornerRadius: 14))
            .overlay { RoundedRectangle(cornerRadius: 14).stroke(Theme.edge, lineWidth: 1) }
            if let footer {
                SettingsNote(footer)
            }
        }
        .padding(.top, 20)
    }
}

/// Small text on the page, outside the cards.
struct SettingsNote: View {
    let text: String

    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .sessionFont(13)
            .foregroundStyle(Theme.dim)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 4)
    }
}

/// A symbol, a name, and how it stands.
struct SettingsRow<Accessory: View>: View {
    let title: String
    var symbol: String?
    var detail: Text?
    var state: String?
    var titleColor = Theme.ink
    var stateColor = Theme.dim
    var opensPage = false
    @ViewBuilder var accessory: () -> Accessory

    var body: some View {
        HStack(spacing: 12) {
            if let symbol {
                Image(systemName: symbol)
                    .font(.system(size: 16))
                    .foregroundStyle(Theme.dim)
                    .frame(width: 22)
                    .accessibilityHidden(true)
            }
            AdaptiveRow(spacing: 12, stackedSpacing: 2) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .sessionFont(16, weight: .medium)
                        .foregroundStyle(titleColor)
                    detail?
                        .sessionFont(13)
                        .foregroundStyle(Theme.dim)
                }
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
                if let state {
                    Text(state)
                        .sessionFont(16)
                        .foregroundStyle(stateColor)
                        .layoutPriority(1)
                }
            }
            accessory()
            if opensPage {
                Image(systemName: "chevron.right")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Theme.dim)
                    .accessibilityHidden(true)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .frame(minHeight: detail == nil ? 50 : 62)
        .contentShape(Rectangle())
    }
}

extension SettingsRow where Accessory == EmptyView {
    init(
        _ title: String, symbol: String? = nil, detail: Text? = nil, state: String? = nil,
        titleColor: Color = Theme.ink, stateColor: Color = Theme.dim, opensPage: Bool = false
    ) {
        self.init(
            title: title, symbol: symbol, detail: detail, state: state, titleColor: titleColor,
            stateColor: stateColor, opensPage: opensPage, accessory: { EmptyView() }
        )
    }
}

/// A row that opens a page of the app.
struct SettingsPageLink: View {
    let title: String
    let symbol: String
    var detail: Text?
    var state: String?
    let route: AppRoute
    @Environment(\.navigate) private var navigate

    var body: some View {
        Button {
            navigate(route)
        } label: {
            SettingsRow(title, symbol: symbol, detail: detail, state: state, opensPage: true)
        }
        .buttonStyle(SettingsRowStyle())
    }
}

/// A row that opens a page on the web.
struct SettingsWebLink: View {
    let title: String
    let symbol: String
    let url: URL

    var body: some View {
        Link(destination: url) {
            SettingsRow(title, symbol: symbol, opensPage: true)
        }
        .buttonStyle(SettingsRowStyle())
    }
}

/// A row that is itself on or off.
struct SettingsSwitch: View {
    let title: String
    let symbol: String
    @Binding var isOn: Bool

    var body: some View {
        SettingsRow(title: title, symbol: symbol) {
            Toggle(title, isOn: $isOn)
                .labelsHidden()
                .tint(Theme.beat)
        }
    }
}

struct SettingsRowStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(configuration.isPressed ? Theme.cardHi : .clear)
            .opacity(isEnabled ? 1 : 0.45)
    }
}

/// The one text field of these pages, a row of its card.
struct SettingsField: View {
    let title: String
    @Binding var text: String
    var isSecret = false

    var body: some View {
        AdaptiveRow(spacing: 12) {
            Text(title)
                .sessionFont(16, weight: .medium)
                .foregroundStyle(Theme.ink)
            Group {
                if isSecret {
                    SecureField(title, text: $text, prompt: Text("Optional").foregroundStyle(Theme.faint))
                } else {
                    TextField(title, text: $text, prompt: Text(""))
                }
            }
            .sessionFont(16)
            .foregroundStyle(Theme.ink)
            .multilineTextAlignment(.trailing)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
        }
        .padding(.horizontal, 14)
        .frame(minHeight: 50)
    }
}

/// The app's pages on the web.
enum WebPages {
    private static let docs = "https://github.com/mb-dev/daybench-workout/blob/main/"
    static let privacy = URL(string: docs + "PRIVACY.md")!
    static let support = URL(string: docs + "SUPPORT.md")!
    static let connect = URL(string: docs + "docs/connect-your-computer.md")!
}
