import SwiftUI
import WorkoutCore
import WorkoutFlow

/// The way into the gyms, naming the one in use.
struct ProfileGymsCard: View {
    @State private var gyms = GymStore.shared
    @Environment(\.navigate) private var navigate

    var body: some View {
        Card(.tile) {
            Button {
                navigate(.gyms)
            } label: {
                NavRow(
                    title: "Gyms",
                    subtitle: gyms.usualGym.isStandard
                        ? "Places you train, and what each one has"
                        : "Usual: \(gyms.usualGym.name)"
                )
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("profile-gyms")
        }
    }
}
