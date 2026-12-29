import Foundation

/// A link that pairs this phone with a computer. `scripts/progress/pair.py`
/// prints `https://…/pair/CODE`; that page opens
/// `workout://pair?url=…&code=CODE`. Either form works here. The link holds a
/// code to exchange for this phone's token, never the token.
public struct PairLink: Equatable, Sendable {
    /// The server's address, without a trailing slash.
    public var server: String
    public var code: String

    public init?(_ link: URL) {
        guard let parts = URLComponents(url: link, resolvingAgainstBaseURL: false) else { return nil }
        var address: String
        let code: String
        switch parts.scheme?.lowercased() {
        case "workout" where parts.host == "pair":
            func value(_ name: String) -> String { parts.queryItems?.first { $0.name == name }?.value ?? "" }
            (address, code) = (value("url"), value("code"))
        case "https", "http":
            guard parts.path.hasPrefix("/pair/"), parts.query == nil else { return nil }
            var base = parts
            base.path = ""
            (address, code) = (base.string ?? "", String(parts.path.dropFirst("/pair/".count)))
        default:
            return nil
        }
        while address.hasSuffix("/") { address.removeLast() }
        guard code.wholeMatch(of: /[0-9a-f]{24}/) != nil, Self.allows(address) else { return nil }
        (self.server, self.code) = (address, code)
    }

    public init?(_ text: String) {
        guard let url = URL(string: text.trimmingCharacters(in: .whitespacesAndNewlines)) else { return nil }
        self.init(url)
    }

    /// HTTPS only, except to this device itself (a test server).
    private static func allows(_ address: String) -> Bool {
        guard let url = URL(string: address), let host = url.host()?.lowercased(), !host.isEmpty,
              url.path().isEmpty, url.query() == nil, url.user() == nil else { return false }
        switch url.scheme?.lowercased() {
        case "https": return true
        case "http": return ["localhost", "127.0.0.1", "::1"].contains(host)
        default: return false
        }
    }
}
