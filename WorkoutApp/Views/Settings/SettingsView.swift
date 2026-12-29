import SwiftUI
import WorkoutCore
import WorkoutFlow

/// Everything that is set up once. Every row says how things stand and opens
/// one page.
struct SettingsView: View {
    var programStore = ProgramProgressStore.shared
    @State private var gyms = GymStore.shared
    @State private var naming = false
    @State private var newName = ""
    @State private var alerts = WorkoutNotificationCoordinator.shared
    /// Keeps the row in place after it was switched on.
    @State private var showsRestAlerts = WorkoutNotificationCoordinator.shared.isDeclined
    @Environment(\.navigate) private var navigate

    var body: some View {
        SettingsPage(title: "Settings") {
            SettingsSection("Places") {
                ForEach(gyms.all) { gym in
                    SettingsPageLink(
                        title: gym.name,
                        symbol: gym.isHome ? "house" : "dumbbell",
                        detail: Self.summary(gym),
                        state: gym.id == gyms.usualGym.id ? "Usual" : nil,
                        route: .gym(id: gym.id)
                    )
                    .accessibilityIdentifier("gym-row-\(gym.id)")
                }
                Button {
                    newName = ""
                    naming = true
                } label: {
                    SettingsRow("Add a place", symbol: "plus")
                }
                .buttonStyle(SettingsRowStyle())
                .accessibilityIdentifier("gym-add")
            }
            SettingsSection("Training") {
                SettingsPageLink(
                    title: "Program", symbol: "calendar",
                    state: ProgramLibrary.activeProgram(store: programStore)?.name ?? "Not here yet",
                    route: .programSettings
                )
                SettingsPageLink(title: "Weights", symbol: "scalemass", state: WeightUnit.current.label, route: .weightSettings)
                if showsRestAlerts {
                    SettingsSwitch(title: "Rest alerts", symbol: "bell", isOn: Binding(
                        get: { !alerts.isDeclined },
                        set: { alerts.answerRestAlerts($0) }
                    ))
                }
            }
            connections
            SettingsSection("About", footer: "For general fitness, not medical advice.\nDaybench \(Self.version)") {
                SettingsPageLink(title: "Privacy", symbol: "hand.raised", route: .privacySettings)
                SettingsPageLink(title: "Help", symbol: "questionmark.circle", route: .helpSettings)
            }
        }
        .alert("New place", isPresented: $naming) {
            TextField("Name", text: $newName)
            Button("Cancel", role: .cancel) {}
            Button("Add") { add(newName.trimmingCharacters(in: .whitespacesAndNewlines)) }
        }
    }

    @ViewBuilder private var connections: some View {
        if SampleData.isActive {
            SettingsSection("Connections", footer: "Off while you look around with sample data.") {
                SettingsRow("Computer and coach", symbol: "desktopcomputer", state: "Off")
                SettingsRow("Apple Health", symbol: "heart", state: "Off")
            }
        } else {
            SettingsSection("Connections") {
                SettingsPageLink(
                    title: "Computer and coach", symbol: "desktopcomputer",
                    state: ComputerConnection.current.isConnected ? "Connected" : "Not connected",
                    route: .computerSettings
                )
                .accessibilityIdentifier("settings-computer")
                SettingsPageLink(
                    title: "Apple Health", symbol: "heart",
                    state: HealthSettingsView.isOn ? "On" : "Off",
                    route: .healthSettings
                )
            }
        }
    }

    static var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
    }

    /// "8 machines, 2 need weights", or what there is to lift without any.
    static func summary(_ gym: Gym) -> Text {
        guard !gym.machines.isEmpty else { return Text(gym.equipmentText) }
        let count = gym.machines.count
        let machines = "\(count) machine\(count == 1 ? "" : "s")"
        let missing = gym.machines.filter(\.loads.isEmpty).count
        guard missing > 0 else { return Text(machines) }
        let need = Text("\(missing) \(missing == 1 ? "needs" : "need") weights").foregroundStyle(Theme.matched)
        return Text("\(machines), \(need)")
    }

    /// A new place starts with everything, so nothing disappears from a plan
    /// before it has been described.
    private func add(_ name: String) {
        guard !name.isEmpty else { return }
        let id = gyms.newID(for: name)
        gyms.save(Gym(id: id, name: name, equipment: Equipment.allCases.filter { $0 != .bodyweight }))
        navigate(.gym(id: id))
    }
}

private extension Gym {
    var isHome: Bool {
        id.localizedCaseInsensitiveContains("home") || name.localizedCaseInsensitiveContains("home")
    }

    var equipmentText: String {
        let held = equipment.filter { $0 != .bodyweight }
        if held.count == Equipment.allCases.count - 1 { return "All equipment" }
        guard !held.isEmpty else { return "No equipment" }
        let words = held.prefix(3).map(\.settingsName) + (held.count > 3 ? ["and more"] : [])
        let text = words.joined(separator: ", ")
        return text.prefix(1).uppercased() + text.dropFirst()
    }
}

private extension Equipment {
    var settingsName: String {
        switch self {
        case .dumbbell, .kettlebell, .cable, .machine, .plate: displayName.lowercased() + "s"
        default: displayName.lowercased()
        }
    }
}

/// The unit weights are shown and typed in.
struct WeightSettingsView: View {
    var body: some View {
        SettingsPage(title: "Weights") {
            SettingsSection(footer: "What you logged stays as it is. A place can have its own unit for its machines and plates.") {
                row("Pounds (lb)", .lbs)
                row("Kilograms (kg)", .kg)
            }
        }
    }

    private func row(_ title: String, _ unit: WeightUnit) -> some View {
        let isChosen = WeightUnit.current == unit
        return Button {
            AthleteStore.shared.setUnits(unit)
            GymSync.push()
        } label: {
            SettingsRow(title: title) {
                if isChosen {
                    Image(systemName: "checkmark")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(Theme.ink)
                }
            }
        }
        .buttonStyle(SettingsRowStyle())
        .accessibilityAddTraits(isChosen ? .isSelected : [])
    }
}

struct PrivacySettingsView: View {
    var body: some View {
        SettingsPage(title: "Privacy", note: "The people who make Daybench get none of your data. There is no account, no ads and no tracking.") {
            text("On this iPhone", "Your workouts, body weight, program and places stay on this iPhone and your Apple Watch, unless you turn on a connection.")
            text("Your computer", "When it is connected, your workouts, cardio and body weight go to your own computer, and to a coach that runs there. The daily Health summary has sleep, steps, resting heart rate, heart rate variability, exercise minutes, active energy, VO2 max and body weight. Disconnect stops all of it.")
            text("Apple Health", "Daybench reads heart rate during a workout, and runs, stairs and body weight if you turn them on. It saves your workouts and the body weight you log.")
            text("GitHub", "If you sign in, Daybench reads program files from the project you choose. It sends no training there.")
            SettingsSection {
                SettingsWebLink(title: "Full privacy policy", symbol: "hand.raised", url: WebPages.privacy)
                    .accessibilityIdentifier("privacy-policy")
            }
        }
    }

    private func text(_ title: String, _ body: String) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(title)
                .sessionFont(13, weight: .semibold)
                .foregroundStyle(Theme.dim)
                .accessibilityAddTraits(.isHeader)
            Text(body)
                .sessionFont(16)
                .foregroundStyle(Theme.ink)
        }
        .padding(.horizontal, 4)
        .padding(.top, 20)
    }
}

struct HelpSettingsView: View {
    var body: some View {
        SettingsPage(title: "Help") {
            SettingsSection(footer: "For general fitness, not medical advice. Check with a doctor before you start, and stop if something hurts.") {
                SettingsWebLink(title: "Questions and support", symbol: "questionmark.circle", url: WebPages.support)
                SettingsWebLink(title: "How to set up the computer", symbol: "desktopcomputer", url: WebPages.connect)
            }
        }
    }
}

/// Which program runs, since when, and how it makes you stronger.
struct ProgramSettingsView: View {
    var programStore = ProgramProgressStore.shared
    private let sync = DefinitionSync.shared

    private var planID: String { ProgramLibrary.activePlanID(store: programStore) }

    private var next: String? {
        guard let next = AthleteStore.shared.upcoming(on: .now),
              let program = ContentRegistry.shared.snapshot.program(id: next.program) else { return nil }
        return "\(program.name) starts \(next.start.formatted(.dateTime.weekday(.wide).month().day()))."
    }

    var body: some View {
        SettingsPage(title: "Program") {
            if let program = ProgramLibrary.activeProgram(store: programStore) {
                SettingsSection(footer: next) {
                    SettingsRow(program.name, symbol: "calendar", detail: Text(sync.activeOriginDescription))
                    SettingsRow("Now", state: ProgramLibrary.weekText(on: .now, store: programStore))
                    SettingsRow(title: "Week 1 began") { startDate }
                }
            } else {
                SettingsSection { SettingsRow("Your program is not on this phone yet", symbol: "calendar") }
            }
            let progression = ProgramLibrary.current.strengthProgression
            SettingsSection("How you get stronger", footer: progression.summary) {
                ForEach(Array(progression.rules.enumerated()), id: \.offset) { _, rule in
                    SettingsRow(rule)
                }
            }
        }
    }

    private var startDate: some View {
        DatePicker(
            "Week 1 began",
            selection: Binding(
                get: { programStore.startDate(for: planID) },
                set: { programStore.setStartDate(Calendar.current.startOfDay(for: $0), for: planID) }
            ),
            displayedComponents: .date
        )
        .labelsHidden()
        .tint(Theme.ink)
        // `labelsHidden` also takes the name and the value from VoiceOver.
        .accessibilityLabel("Program start date")
        .accessibilityValue(programStore.startDate(for: planID).formatted(date: .abbreviated, time: .omitted))
    }
}
