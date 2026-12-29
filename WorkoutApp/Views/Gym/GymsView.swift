import SwiftUI
import WorkoutCore
import WorkoutFlow

/// Every place to train. Edits save on the phone at once, with or without
/// the computer; `GymSync` sends them on.
struct GymsView: View {
    @State private var gyms = GymStore.shared
    @State private var naming = false
    @State private var newName = ""
    @Environment(\.navigate) private var navigate

    var body: some View {
        List {
            Section {
                ForEach(gyms.all) { gym in
                    Button {
                        navigate(.gym(id: gym.id))
                    } label: {
                        NavRow(title: gym.name, subtitle: summary(gym)) {
                            if gym.id == gyms.usualGym.id {
                                Chip(text: "usual", color: Theme.matched)
                            }
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("gym-row-\(gym.id)")
                }
                .onDelete { offsets in
                    let all = gyms.all
                    offsets.forEach { gyms.delete(id: all[$0].id) }
                    GymSync.push()
                }
                Button("Add gym", systemImage: "plus") {
                    newName = ""
                    naming = true
                }
                    .accessibilityIdentifier("gym-add")
            } footer: {
                Text(gyms.all.isEmpty
                    ? "With no gym set up, the app assumes every piece of equipment and a standard rack."
                    : "The usual gym sets the weights and moves offered. Pick another one when you configure a day.")
            }
            .listRowBackground(Theme.card)
        }
        .gymListStyle(title: "Gyms")
        .alert("New gym", isPresented: $naming) {
            TextField("Name", text: $newName)
            Button("Cancel", role: .cancel) {}
            Button("Add") { add(newName.trimmingCharacters(in: .whitespacesAndNewlines)) }
        }
    }

    private func summary(_ gym: Gym) -> String {
        [
            counted(gym.sections.count, "section"),
            counted(gym.machines.count, "machine"),
            counted(gym.racks.count, "weight rack"),
        ].joined(separator: " · ")
    }

    private func counted(_ count: Int, _ noun: String) -> String {
        "\(count) \(noun)\(count == 1 ? "" : "s")"
    }

    /// A new gym starts with everything, so nothing disappears from a plan
    /// before it has been described.
    private func add(_ name: String) {
        guard !name.isEmpty else { return }
        let id = gyms.newID(for: name)
        gyms.save(Gym(id: id, name: name, equipment: Equipment.allCases.filter { $0 != .bodyweight }))
        navigate(.gym(id: id))
    }
}

/// Sends changes to the computer, when there is one to send them to.
enum GymSync {
    @MainActor static func push() {
        Task { await DefinitionSync.shared.check() }
    }
}

extension View {
    /// The dark list every gym screen uses.
    func gymListStyle(title: String) -> some View {
        scrollContentBackground(.hidden)
            .background(Theme.bg)
            .preferredColorScheme(.dark)
            .tint(Theme.matched)
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(Theme.bg, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
    }
}

#Preview {
    NavigationStack { GymsView() }
}
