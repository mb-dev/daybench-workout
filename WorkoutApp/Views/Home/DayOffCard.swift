import SwiftUI

/// Home's stand-in for the Today card on a planned day off ("Flying").
/// The plan only changes what is offered: "Train anyway" brings the
/// normal Today card back for the rest of the day.
struct DayOffCard: View {
    let reason: String
    let onTrainAnyway: () -> Void

    var body: some View {
        Card(.tile) {
            CardHeader(title: "Today · No workout", subtitle: reason)
            Button("Train anyway", action: onTrainAnyway)
                .sessionFont(12, weight: .semibold)
                .foregroundStyle(Theme.dim)
                .buttonStyle(.plain)
                .padding(.top, 4)
        }
    }
}
