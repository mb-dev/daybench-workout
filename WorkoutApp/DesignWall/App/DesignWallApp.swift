import SwiftUI
import SwiftData
import WorkoutCore
import WorkoutFlow

/// The Design Wall's entry point. A separate app target from
/// `WorkoutApp` (see `project.yml`) — never embedded in the shipping
/// bundle — whose whole job is rendering every screen of the app at once,
/// with deterministic fixture data, for design review and (eventually)
/// snapshot goldens. Uses its own in-memory preview container
/// (`makePreviewContainer()`, `WorkoutFlow`) rather than the shared App
/// Group container `WorkoutApp` reads — the Wall's fixtures are seeded
/// fresh every launch, never real user data.
@main
struct DesignWallApp: App {
    let container = makePreviewContainer()

    var body: some Scene {
        WindowGroup {
            if let sceneName = ProcessInfo.processInfo.environment["README_CAPTURE_SCENE"],
               let scene = ReadmeCaptureRootView.Scene(rawValue: sceneName) {
                ReadmeCaptureRootView(scene: scene)
                    .modelContainer(container)
            } else {
                DesignWallRootView(captureOnly: ProcessInfo.processInfo.environment["WALL_CAPTURE"] != nil, modelContainer: container)
                    .modelContainer(container)
                    .tint(Theme.ink)
            }
        }
    }
}
