import SwiftUI
import WebKit

struct YouTubeInlinePreview: View {
    static let minimumPlayerHeight: CGFloat = 220

    let url: URL
    @Environment(\.openURL) private var openURL
    @State private var loadFailed = false

    private var videoID: String? {
        YouTubeEmbed.videoID(from: url)
    }

    var body: some View {
        ZStack(alignment: .topTrailing) {
            if let videoID {
                thumbnailLayer(videoID: videoID)
            }

            if loadFailed {
                fallbackButton
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(.thinMaterial)
            } else {
                YouTubeWebPreview(url: url, loadFailed: $loadFailed)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }

            Button {
                openURL(url)
            } label: {
                Image(systemName: "safari")
                    .font(.caption)
                    .frame(width: 28, height: 28)
            }
            .buttonStyle(.bordered)
            .buttonBorderShape(.circle)
            .controlSize(.small)
            .padding(8)
            .accessibilityLabel("Open video in YouTube")
        }
    }

    @ViewBuilder
    private func thumbnailLayer(videoID: String) -> some View {
        if let thumbnailURL = YouTubeEmbed.thumbnailURL(videoID: videoID) {
            AsyncImage(url: thumbnailURL) { phase in
                switch phase {
                case .success(let image):
                    image
                        .resizable()
                        .scaledToFill()
                default:
                    Color.secondary.opacity(0.12)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .clipped()
        } else {
            Color.secondary.opacity(0.12)
        }
    }

    private var fallbackButton: some View {
        Button {
            openURL(url)
        } label: {
            Label("Open Video", systemImage: "safari")
                .font(.subheadline)
                .fontWeight(.semibold)
        }
        .buttonStyle(.borderedProminent)
        .controlSize(.large)
    }
}

struct YouTubeEmbed {
    static func videoID(from url: URL) -> String? {
        let host = (url.host ?? "").lowercased()
        let pathComponents = Array(url.pathComponents.dropFirst())

        if host.contains("youtu.be") {
            return sanitizedVideoID(pathComponents.first)
        }

        guard host.contains("youtube.com"),
              let components = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            return nil
        }

        if let markerIndex = pathComponents.firstIndex(where: { ["embed", "shorts", "live"].contains($0) }),
           pathComponents.indices.contains(markerIndex + 1) {
            return sanitizedVideoID(pathComponents[markerIndex + 1])
        }

        return sanitizedVideoID(components.queryItems?.first { $0.name == "v" }?.value)
    }

    static func embedHTML(videoID: String) -> String {
        let playerURL = embedURLString(videoID: videoID)
        return """
        <!doctype html>
        <html>
        <head>
          <meta name="viewport" content="width=device-width, initial-scale=1">
          <style>
            html, body { margin: 0; padding: 0; background: transparent; height: 100%; overflow: hidden; }
            iframe { width: 100%; height: 100%; border: 0; }
          </style>
        </head>
        <body>
          <iframe
            src="\(playerURL)"
            allow="accelerometer; autoplay; clipboard-write; encrypted-media; gyroscope; picture-in-picture; web-share"
            allowfullscreen>
          </iframe>
        </body>
        </html>
        """
    }

    static func embedURLString(videoID: String) -> String {
        var components = URLComponents()
        components.scheme = "https"
        components.host = "www.youtube.com"
        components.path = "/embed/\(videoID)"
        components.queryItems = [
            URLQueryItem(name: "playsinline", value: "1"),
            URLQueryItem(name: "rel", value: "0"),
            URLQueryItem(name: "enablejsapi", value: "1"),
            URLQueryItem(name: "origin", value: "https://www.youtube.com"),
        ]
        return components.url?.absoluteString ?? "https://www.youtube.com/embed/\(videoID)"
    }

    static func thumbnailURL(videoID: String) -> URL? {
        URL(string: "https://img.youtube.com/vi/\(videoID)/hqdefault.jpg")
    }

    private static func sanitizedVideoID(_ rawValue: String?) -> String? {
        guard let rawValue, !rawValue.isEmpty else { return nil }
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_-")
        guard rawValue.unicodeScalars.allSatisfy({ allowed.contains($0) }) else { return nil }
        return rawValue
    }
}

private struct YouTubeWebPreview: UIViewRepresentable {
    let url: URL
    @Binding var loadFailed: Bool

    func makeCoordinator() -> Coordinator {
        Coordinator(loadFailed: $loadFailed)
    }

    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.allowsInlineMediaPlayback = true
        configuration.mediaTypesRequiringUserActionForPlayback = []

        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.navigationDelegate = context.coordinator
        webView.scrollView.isScrollEnabled = false
        webView.isOpaque = false
        webView.backgroundColor = .clear
        return webView
    }

    func updateUIView(_ webView: WKWebView, context: Context) {
        guard context.coordinator.loadedURL != url else { return }
        context.coordinator.loadedURL = url
        DispatchQueue.main.async {
            loadFailed = false
        }

        if let videoID = YouTubeEmbed.videoID(from: url) {
            webView.loadHTMLString(YouTubeEmbed.embedHTML(videoID: videoID), baseURL: URL(string: "https://www.youtube.com"))
        } else {
            webView.load(URLRequest(url: url))
        }
    }

    final class Coordinator: NSObject, WKNavigationDelegate {
        var loadedURL: URL?
        private var loadFailed: Binding<Bool>

        init(loadFailed: Binding<Bool>) {
            self.loadFailed = loadFailed
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            loadFailed.wrappedValue = false
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            loadFailed.wrappedValue = true
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            loadFailed.wrappedValue = true
        }
    }
}
