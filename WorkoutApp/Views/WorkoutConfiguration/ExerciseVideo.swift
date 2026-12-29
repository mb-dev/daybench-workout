import Foundation
import WorkoutCore

extension Exercise {
    /// Where the demo video opens, outside the app: iOS gives a YouTube link
    /// to the YouTube app when it is installed, else to the browser.
    var videoURL: URL? {
        guard let url = demoURL.flatMap(URL.init(string:)) else { return nil }
        return Self.watchPage(for: url)
    }

    /// An embedded player's link names its start time `start`, and the
    /// YouTube app does not take it; the video's own page does, as `t`.
    static func watchPage(for url: URL) -> URL {
        guard var parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              parts.host?.hasSuffix("youtube.com") == true || parts.host?.hasSuffix("youtube-nocookie.com") == true,
              parts.path.hasPrefix("/embed/") else { return url }
        let start = parts.queryItems?.first { $0.name == "start" }?.value
        parts.host = "www.youtube.com"
        parts.queryItems = [URLQueryItem(name: "v", value: String(parts.path.dropFirst("/embed/".count)))]
            + (start.map { [URLQueryItem(name: "t", value: $0)] } ?? [])
        parts.path = "/watch"
        return parts.url ?? url
    }
}
