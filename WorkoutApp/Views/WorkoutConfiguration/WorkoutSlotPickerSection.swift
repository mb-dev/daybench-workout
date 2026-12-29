import SwiftUI
import WorkoutCore

/// The giant-set option picker under the gym the day runs at — the same
/// rows whether the assembled day starts a session right now
/// (`WorkoutConfigureView`) or is saved for an upcoming date. Choosing
/// another gym moves the rows to what that gym can do.
struct WorkoutSlotPickerSection: View {
    @Binding var configuredPlan: SessionPlan
    @Binding var expandedVideoOptionID: String?
    var onSelect: (String, String) -> Void
    var onSelectGym: (Gym) -> Void

    @State private var gyms = GymStore.shared

    var body: some View {
        if gyms.all.count > 1 {
            gymMenu
        }
        if !configuredPlan.stationLineup.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                CardHeader(title: "Giant Set", subtitle: "Select the option you actually use")
                ForEach(Array(configuredPlan.stationLineup.enumerated()), id: \.element.id) { index, item in
                    WorkoutSlotOptionsCard(
                        configuredPlan: $configuredPlan,
                        item: item,
                        slotNumber: index + 1,
                        expandedVideoOptionID: $expandedVideoOptionID,
                        onSelect: onSelect
                    )
                }
            }
        }
    }

    private var gymMenu: some View {
        let current = gyms.gymInUse(configuredPlan)
        return Menu {
            Picker("Gym", selection: Binding(
                get: { current.id },
                set: { id in
                    if let gym = gyms.gym(id: id) { onSelectGym(gym) }
                }
            )) {
                ForEach(gyms.all) { Text($0.name).tag($0.id) }
            }
        } label: {
            Label {
                HStack(spacing: 6) {
                    Text("Gym: \(current.name)")
                    Image(systemName: "chevron.up.chevron.down")
                        .sessionFont(10)
                }
            } icon: {
                Image(systemName: "mappin.and.ellipse")
            }
            .sessionFont(13, weight: .semibold)
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(.bordered)
        .controlSize(.regular)
        .tint(Theme.ink)
        .accessibilityIdentifier("configure-gym")
    }
}
