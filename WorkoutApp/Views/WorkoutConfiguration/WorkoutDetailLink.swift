import SwiftUI
import WorkoutCore

/// A control that leads to a workout's detail page. Routed — the
/// destination resolves the template by id and picks up the session
/// view model from the environment, so call sites carry neither.
struct WorkoutDetailLink<Label: View>: View {
    let workoutID: String
    @ViewBuilder let label: () -> Label

    @Environment(\.navigate) private var navigate

    var body: some View {
        Button {
            navigate(.workoutDetail(workoutID: workoutID))
        } label: {
            label()
        }
        .buttonStyle(.plain)
    }
}
