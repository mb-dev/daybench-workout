import SwiftData
import SwiftUI
import WorkoutCore
import WorkoutFlow

/// What comes in from Apple Health. iOS asks for each when it is turned on.
struct HealthSettingsView: View {
    @Environment(\.modelContext) private var modelContext
    @State private var importsCardio = HealthKitCardioImporter.isSyncEnabled
    @State private var syncsBodyWeight = BodyWeightHealthKitCoordinator.isSyncEnabled

    static var isOn: Bool {
        HealthKitCardioImporter.isSyncEnabled || BodyWeightHealthKitCoordinator.isSyncEnabled
    }

    var body: some View {
        SettingsPage(title: "Apple Health") {
            SettingsSection(footer: "Runs and stair climbs join your cardio. Body weight goes both ways: what you log here is saved to Apple Health too.") {
                SettingsSwitch(title: "Runs and stairs", symbol: "figure.run", isOn: $importsCardio)
                SettingsSwitch(title: "Body weight", symbol: "scalemass", isOn: $syncsBodyWeight)
            }
            SettingsSection(footer: "Heart rate comes from your Apple Watch during a workout. To see or change what Daybench may read, open the Health app, then your picture, Apps, Daybench.") {
                SettingsRow("Heart rate", symbol: "heart", state: "During workouts")
            }
        }
        .onChange(of: importsCardio) { _, isOn in
            HealthKitCardioImporter.isSyncEnabled = isOn
            if isOn { Task { await HealthKitCardioImporter.shared.sync(modelContext: modelContext) } }
        }
        .onChange(of: syncsBodyWeight) { _, isOn in
            BodyWeightHealthKitCoordinator.isSyncEnabled = isOn
            if isOn {
                BodyWeightHealthKitCoordinator.shared.start(modelContext: modelContext)
            } else {
                BodyWeightHealthKitCoordinator.shared.stop()
            }
        }
    }
}
