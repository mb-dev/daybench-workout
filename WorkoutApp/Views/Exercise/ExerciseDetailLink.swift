import SwiftUI
import WorkoutFlow

/// A control that leads to an exercise's history page. Purely a routed
/// button — the destination and its query data are built centrally by
/// `appRouteDestinations`, so call sites describe the exercise, not
/// the data the history screen happens to need.
struct ExerciseDetailLink<Label: View>: View {
    let exerciseID: String
    let exerciseName: String
    let pattern: String
    let usesLoggedSets: Bool
    @ViewBuilder let label: () -> Label

    @Environment(\.navigate) private var navigate

    var body: some View {
        Button {
            navigate(.exerciseHistory(
                exerciseID: exerciseID,
                exerciseName: exerciseName,
                pattern: pattern,
                usesLoggedSets: usesLoggedSets
            ))
        } label: {
            label()
        }
        .buttonStyle(.plain)
    }
}
