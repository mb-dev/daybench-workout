import SwiftUI
import WorkoutCore

/// The one route into `WorkoutConfigureView` — the per-slot variant
/// picker (with inline video previews) is the configuration experience
/// for a dated day, whether that day is today (pre-start) or upcoming
/// (saved as that date's override). Every surface that offers it (the
/// Home and Session tabs' Today cards, `WorkoutDetailView`) reuses this
/// exact button so the label, destination, and visibility gate
/// (`hasConfigurableChoices`) can never drift between call sites.
struct WorkoutConfigureLinkButton: View {
    let plan: SessionPlan
    let date: Date

    @Environment(\.navigate) private var navigate

    var body: some View {
        if plan.hasConfigurableChoices {
            Button {
                navigate(.workoutConfigure(date: date))
            } label: {
                Label("Configure", systemImage: "slider.horizontal.3")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            .controlSize(.large)
        }
    }
}
