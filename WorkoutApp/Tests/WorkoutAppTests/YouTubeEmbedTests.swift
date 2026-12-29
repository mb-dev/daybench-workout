import XCTest
import WorkoutCore
@testable import WorkoutApp

/// `YouTubeEmbed.videoID(from:)` — every URL shape the catalog's
/// `demoURL` fields actually use (`watch?v=`, `youtu.be/`, `/shorts/`,
/// `/embed/`) resolves, and a malformed query value fails safely instead
/// of returning garbage. Also the glue invariant that every demo link the
/// (package-side) catalog actually ships resolves through this
/// (app-side) embed resolver — YouTubeEmbed lives here, not in
/// WorkoutCore, because it's bundled with the WebKit preview view.
final class YouTubeEmbedTests: XCTestCase {
    func testYouTubeDemoURLResolverSupportsCatalogURLShapes() throws {
        XCTAssertEqual(
            YouTubeEmbed.videoID(from: try XCTUnwrap(URL(string: "https://www.youtube.com/watch?v=my0tLDaWyDU"))),
            "my0tLDaWyDU"
        )
        XCTAssertEqual(
            YouTubeEmbed.videoID(from: try XCTUnwrap(URL(string: "https://youtu.be/abcDEF12345?si=abc"))),
            "abcDEF12345"
        )
        XCTAssertEqual(
            YouTubeEmbed.videoID(from: try XCTUnwrap(URL(string: "https://www.youtube.com/shorts/U1HUBv88e3Y"))),
            "U1HUBv88e3Y"
        )
        XCTAssertEqual(
            YouTubeEmbed.videoID(from: try XCTUnwrap(URL(string: "https://www.youtube.com/embed/ZaDlbm8E8Tg"))),
            "ZaDlbm8E8Tg"
        )
        XCTAssertNil(
            YouTubeEmbed.videoID(from: try XCTUnwrap(URL(string: "https://www.youtube.com/watch?v=%3Cscript%3E")))
        )
    }

    /// Glue invariant: every demo link the catalog actually ships must
    /// resolve to a playable embed, or a lifter taps "how to" and gets
    /// nothing.
    func testCatalogDemoURLsCanResolveToInlineYouTubeEmbeds() throws {
        let catalogURLs = Catalog.exercises.compactMap(\.demoURL)
        let allURLs = Set(catalogURLs)

        XCTAssertFalse(allURLs.isEmpty)
        for urlString in allURLs.sorted() {
            let url = try XCTUnwrap(URL(string: urlString), urlString)
            XCTAssertNotNil(YouTubeEmbed.videoID(from: url), urlString)
        }
    }

    func testInlineEmbedURLUsesIOSPlaybackParameters() throws {
        let url = try XCTUnwrap(URL(string: YouTubeEmbed.embedURLString(videoID: "my0tLDaWyDU")))
        let components = try XCTUnwrap(URLComponents(url: url, resolvingAgainstBaseURL: false))
        let queryItems = Dictionary(uniqueKeysWithValues: try XCTUnwrap(components.queryItems).map { ($0.name, $0.value) })

        XCTAssertEqual(components.scheme, "https")
        XCTAssertEqual(components.host, "www.youtube.com")
        XCTAssertEqual(components.path, "/embed/my0tLDaWyDU")
        XCTAssertEqual(queryItems["playsinline"], "1")
        XCTAssertEqual(queryItems["rel"], "0")
        XCTAssertEqual(queryItems["enablejsapi"], "1")
        XCTAssertEqual(queryItems["origin"], "https://www.youtube.com")
    }
}
