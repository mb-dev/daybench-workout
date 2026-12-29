// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "WorkoutCore",
    platforms: [
        .iOS(.v18),
        .watchOS(.v11),
        .macOS(.v15),
    ],
    products: [
        .library(name: "WorkoutCore", targets: ["WorkoutCore"]),
        .library(name: "WorkoutFlow", targets: ["WorkoutFlow"]),
    ],
    dependencies: [
        .package(url: "https://github.com/apple/swift-algorithms", from: "1.2.1"),
        .package(url: "https://github.com/apple/swift-collections", from: "1.7.7"),
    ],
    targets: [
        .target(
            name: "WorkoutCore",
            dependencies: [
                .product(name: "Algorithms", package: "swift-algorithms"),
                .product(name: "Collections", package: "swift-collections"),
            ],
            // `.copy` (not `.process`) so shipped bytes == git bytes ==
            // content hashes.
            resources: [.copy("Content/Bundled")]
        ),
        /// Points test runs at the made-up programs.
        .target(name: "TestContent", path: "Tests/TestContent"),
        .testTarget(
            name: "WorkoutCoreTests",
            dependencies: ["WorkoutCore", "TestContent"],
            // Golden fixtures are read via #filePath (repo files, not
            // bundle resources) — excluded so SwiftPM doesn't warn.
            exclude: ["Fixtures"]
        ),
        /// The session-driving flow layer — SwiftData `@Model`s
        /// (`WorkoutSession`, `LoggedSet`, ...), `SessionViewModel`,
        /// `ExerciseTempoTimerViewModel` — on top of `WorkoutCore`'s pure
        /// catalog/periodization types. Ships on macOS too so
        /// `ScenarioDriver` can run a real `SessionViewModel` against an
        /// in-memory `ModelContainer` headlessly in `swift test`, not
        /// just in the iOS/watchOS apps.
        .target(
            name: "WorkoutFlow",
            dependencies: ["WorkoutCore"]
        ),
        /// `swift run validate-program <file.json>`: the app's own
        /// activation check for a program or pack file, from the terminal.
        .executableTarget(
            name: "validate-program",
            dependencies: ["WorkoutCore"]
        ),
        .testTarget(
            name: "WorkoutFlowTests",
            dependencies: ["WorkoutFlow", "WorkoutCore", "TestContent"]
        ),
    ]
)
