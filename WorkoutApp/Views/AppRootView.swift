import SwiftData
import SwiftUI
import WorkoutCore
import WorkoutFlow

/// Which logbook the app is showing: the person's own, or for as long as
/// they look around, a made-up one that is only in memory. Each gets screens
/// of its own, so nothing carries from one to the other.
struct AppRootView: View {
    let container: ModelContainer
    @State private var sample: ModelContainer?
    /// A link opened during the sample, to be used once it is gone.
    @State private var openedLink: URL?

    var body: some View {
        RootView(
            isSample: sample != nil,
            openedLink: $openedLink,
            onLookAround: { sample = SampleTraining.begin() },
            onLeaveSample: leave
        )
            .modelContainer(sample ?? container)
            .id(sample == nil)
            // The token grammar's ink, not the system accent, is the
            // app's only tint.
            .tint(Theme.ink)
    }

    private func leave() {
        SampleTraining.end()
        sample = nil
    }
}
