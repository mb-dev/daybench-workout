import XCTest
import WorkoutCore
@testable import WorkoutApp

final class ExerciseVideoTests: XCTestCase {
    func testALinkOpensAsWrittenWithItsStartTime() throws {
        for link in [
            "https://www.youtube.com/watch?v=my0tLDaWyDU&t=95s",
            "https://youtu.be/abcDEF12345?t=12",
            "https://www.youtube.com/shorts/U1HUBv88e3Y",
            "https://example.com/squat.mp4#t=3",
        ] {
            let url = try XCTUnwrap(URL(string: link))
            XCTAssertEqual(Exercise.watchPage(for: url), url)
        }
    }

    func testAnEmbeddedPlayerLinkOpensTheVideosPageAtTheSameTime() throws {
        XCTAssertEqual(
            Exercise.watchPage(for: try XCTUnwrap(URL(string: "https://www.youtube.com/embed/ZaDlbm8E8Tg?start=40&rel=0"))),
            URL(string: "https://www.youtube.com/watch?v=ZaDlbm8E8Tg&t=40")
        )
        XCTAssertEqual(
            Exercise.watchPage(for: try XCTUnwrap(URL(string: "https://www.youtube-nocookie.com/embed/ZaDlbm8E8Tg"))),
            URL(string: "https://www.youtube.com/watch?v=ZaDlbm8E8Tg")
        )
    }

    func testEveryCatalogueVideoOpens() {
        for exercise in Catalog.exercises where exercise.demoURL != nil {
            XCTAssertEqual(exercise.videoURL?.scheme, "https", exercise.id)
        }
    }
}
