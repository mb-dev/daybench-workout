import SwiftUI
import SwiftData
import WorkoutCore
import WorkoutFlow

@main
struct WorkoutApp: App {
    private let store: Result<ModelContainer, Error>

    @MainActor
    init() {
        store = Result { try openSharedModelContainer() }
        // Screenshot/UI-test hook `prepareForMirroring()` is
        // what triggers the HealthKit authorization dialog, which blocks
        // automated screenshot capture on every fresh install/reset —
        // there's no way to pre-answer a system permission dialog from
        // outside the app. Skipping it when `SYNTHETIC_HEART_RATE_BPM` is
        // set (RootView then substitutes a `SyntheticHeartRateProvider`
        // instead of the real HealthKit-backed coordinator) avoids ever
        // showing that dialog for a synthetic-HR screenshot run. No
        // effect on a normal launch, where the env var is never set.
        // `SCREENSHOT_LIVE_ACTIVITY`
        // gets the same skip — it drives the same no-tap-automation
        // auto-start path to put a real Live Activity on screen for a
        // Dynamic Island screenshot.
        // Fetched definitions outlive the process — make them live again
        // before the first frame resolves any plan.
        ContentActivation.restoreActiveVersion()
        // A program that is not here is waited for, never stood in for.
        DefinitionSync.shared.noteMissingTraining()
        // Before anything publishes: a paired phone sends its own token.
        PhonePairing.connect()
        if case .success(let container) = store { FirstRun.keepProgram(context: container.mainContext) }
        if ProcessInfo.processInfo.environment["SYNTHETIC_HEART_RATE_BPM"] == nil,
           ProcessInfo.processInfo.environment["SCREENSHOT_LIVE_ACTIVITY"] == nil,
           ProcessInfo.processInfo.environment["UITEST_BACKGROUND_TEMPO"] == nil {
            // Handler wiring only — the HealthKit authorization request
            // is DEFERRED to the first timed-cardio session start
            // (the moment mirroring becomes relevant), so a fresh
            // install's first launch shows no permission dialogs.
            if case .success(let container) = store {
                HeartRateMirroringCoordinator.shared.onStartRequest = {
                    PhoneSession.shared.startForWatch(context: container.mainContext)
                }
                HeartRateMirroringCoordinator.shared.onResumeRequest = {
                    PhoneSession.shared.resumeForWatch(context: container.mainContext)
                }
            }
            HeartRateMirroringCoordinator.shared.configureMirroringHandler()
        }
    }

    var body: some Scene {
        WindowGroup {
            switch store {
            case .success(let container):
                AppRootView(container: container)
            case .failure(let error):
                StoreUnavailableView(error: error)
            }
        }
    }
}

/// Shown instead of the app when the saved data could not be opened.
/// Nothing here writes to the store: the point is that the data is still
/// on disk and the message says what to do next.
struct StoreUnavailableView: View {
    let error: Error

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("Your workout data could not be opened")
                    .font(.title2.weight(.semibold))
                Text("Nothing was deleted. Your history is still saved on this phone. Install the previous build, or send the details below to whoever maintains the app.")
                    .foregroundStyle(.secondary)
                Text(String(describing: error))
                    .font(.footnote.monospaced())
                    .textSelection(.enabled)
            }
            .padding(24)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(Color.black)
        .foregroundStyle(.white)
    }
}
