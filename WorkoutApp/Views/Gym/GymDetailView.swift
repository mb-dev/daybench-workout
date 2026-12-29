import SwiftUI
import WorkoutCore
import WorkoutFlow

/// One gym: its sections, machines, weight racks and other equipment.
/// Every change is saved as it is made.
struct GymDetailView: View {
    let gymID: String

    @State private var gyms = GymStore.shared
    @State private var editedSection: GymSection?
    @State private var editedMachine: GymMachine?
    @State private var editedRack: WeightRack?
    @State private var startedAt: Gym?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        if let gym = gyms.gym(id: gymID) {
            content(gym)
        } else {
            ContentUnavailableView("This gym was removed", systemImage: "trash")
        }
    }

    private func change(_ edit: (inout Gym) -> Void) {
        guard var gym = gyms.gym(id: gymID) else { return }
        let before = gym
        edit(&gym)
        if gym != before { gyms.save(gym) }
    }

    private func content(_ gym: Gym) -> some View {
        List {
            Group {
                basics(gym)
                sections(gym)
                machines(gym)
                racks(gym)
                equipment(gym)
                Section {
                    Button("Remove this gym", role: .destructive) {
                        dismiss()
                        gyms.delete(id: gymID)
                    }
                    .accessibilityIdentifier("gym-remove")
                }
            }
            .listRowBackground(Theme.card)
        }
        .gymListStyle(title: gym.name)
        .scrollDismissesKeyboard(.interactively)
        .toolbar { EditButton() }
        .onAppear { startedAt = startedAt ?? gym }
        .onDisappear {
            if gyms.gym(id: gymID) != startedAt { GymSync.push() }
        }
        .sheet(item: $editedSection) { section in
            GymSectionEditor(section: section) { saved in
                change { gym in
                    if let index = gym.sections.firstIndex(where: { $0.id == saved.id }) {
                        gym.sections[index] = saved
                    } else {
                        gym.sections.append(saved)
                    }
                }
            }
        }
        .sheet(item: $editedMachine) { machine in
            GymMachineEditor(machine: machine, sections: gym.orderedSections, units: gym.units) { saved in
                change { gym in
                    if let index = gym.machines.firstIndex(where: { $0.id == saved.id }) {
                        gym.machines[index] = saved
                    } else {
                        gym.machines.append(saved)
                    }
                }
            }
        }
        .sheet(item: $editedRack) { rack in
            WeightRackEditor(rack: rack, sections: gym.orderedSections, units: gym.units) { saved in
                change { gym in
                    if let index = gym.racks.firstIndex(where: { $0.id == saved.id }) {
                        gym.racks[index] = saved
                    } else {
                        gym.racks.append(saved)
                    }
                }
            }
        }
    }

    private func basics(_ gym: Gym) -> some View {
        Section("Gym") {
            TextField("Name", text: Binding(
                get: { gym.name },
                set: { name in change { $0.name = name } }
            ))
            .accessibilityIdentifier("gym-name")
            Picker("Weights in", selection: Binding(
                get: { gym.units },
                set: { units in change { $0.units = units } }
            )) {
                Text("lb").tag(WeightUnit.lbs)
                Text("kg").tag(WeightUnit.kg)
            }
            if gyms.usualGym.id == gym.id {
                Label("Your usual gym", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(Theme.dim)
            } else {
                Button("Use as my usual gym") { gyms.setUsualGym(id: gym.id) }
                    .accessibilityIdentifier("gym-make-usual")
            }
        }
    }

    private func sections(_ gym: Gym) -> some View {
        Section("Sections") {
            ForEach(gym.orderedSections) { section in
                row(section.name, detail: nil) { editedSection = section }
            }
            .onDelete { offsets in
                let removed = Set(offsets.map { gym.orderedSections[$0].id })
                change { gym in
                    gym.sections.removeAll { removed.contains($0.id) }
                    for index in gym.machines.indices where removed.contains(gym.machines[index].section ?? "") {
                        gym.machines[index].section = nil
                    }
                    for index in gym.racks.indices where removed.contains(gym.racks[index].section ?? "") {
                        gym.racks[index].section = nil
                    }
                }
            }
            .onMove { from, to in
                var ordered = gym.orderedSections
                ordered.move(fromOffsets: from, toOffset: to)
                change { gym in
                    gym.sections = ordered.enumerated().map { GymSection(id: $0.element.id, name: $0.element.name, order: $0.offset) }
                }
            }
            Button("Add section", systemImage: "plus") {
                editedSection = GymSection(
                    id: unusedID("section", taken: gym.sections.map(\.id)),
                    name: "",
                    order: (gym.sections.map(\.order).max() ?? -1) + 1
                )
            }
            .accessibilityIdentifier("gym-add-section")
        }
    }

    private func machines(_ gym: Gym) -> some View {
        Section("Machines") {
            ForEach(gym.machines) { machine in
                row(machine.name, detail: [
                    sectionName(machine.section, in: gym),
                    "\(machine.exerciseIds.count) exercise\(machine.exerciseIds.count == 1 ? "" : "s")",
                ].compactMap(\.self).joined(separator: " · ")) { editedMachine = machine }
            }
            .onDelete { offsets in
                change { $0.machines.remove(atOffsets: offsets) }
            }
            Button("Add machine", systemImage: "plus") {
                editedMachine = GymMachine(
                    id: unusedID("machine", taken: gym.machines.map(\.id)),
                    name: "", exerciseIds: [], loads: []
                )
            }
            .accessibilityIdentifier("gym-add-machine")
        }
    }

    private func racks(_ gym: Gym) -> some View {
        Section {
            ForEach(gym.racks) { rack in
                row(rack.name, detail: [
                    sectionName(rack.section, in: gym),
                    WeightRack.text(sizes: rack.sizes, counts: rack.counts),
                ].compactMap(\.self).joined(separator: " · ")) { editedRack = rack }
            }
            .onDelete { offsets in
                change { $0.racks.remove(atOffsets: offsets) }
            }
            Menu {
                ForEach(WeightRack.Kind.allCases, id: \.self) { kind in
                    Button(kind.displayName) {
                        editedRack = WeightRack(
                            id: unusedID(kind.rawValue, taken: gym.racks.map(\.id)),
                            name: kind.displayName, kind: kind, sizes: []
                        )
                    }
                }
            } label: {
                Label("Add weight rack", systemImage: "plus")
            }
            .accessibilityIdentifier("gym-add-rack")
        } header: {
            Text("Weight racks")
        } footer: {
            Text("Without a dumbbell or plate rack, a standard one is assumed.")
        }
    }

    private func equipment(_ gym: Gym) -> some View {
        Section("Other equipment") {
            ForEach(Equipment.allCases.filter { $0 != .bodyweight }, id: \.self) { item in
                Toggle(item.displayName, isOn: Binding(
                    get: { gym.equipment.contains(item) },
                    set: { isOn in
                        change { gym in
                            gym.equipment.removeAll { $0 == item }
                            if isOn { gym.equipment.append(item) }
                        }
                    }
                ))
            }
        }
    }

    private func row(_ title: String, detail: String?, open: @escaping () -> Void) -> some View {
        Button(action: open) {
            NavRow(title: title, subtitle: detail?.isEmpty == false ? detail : nil, subtitleLineLimit: 2)
        }
        .buttonStyle(.plain)
    }

    private func sectionName(_ id: String?, in gym: Gym) -> String? {
        gym.sections.first { $0.id == id }?.name
    }

    private func unusedID(_ stem: String, taken: [String]) -> String {
        (1...).lazy.map { "\(stem)-\($0)" }.first { !taken.contains($0) } ?? stem
    }
}

/// Sends changes to the computer, when there is one to send them to.
enum GymSync {
    @MainActor static func push() {
        Task { await DefinitionSync.shared.check() }
    }
}

extension View {
    /// The list every gym screen uses.
    func gymListStyle(title: String) -> some View {
        scrollContentBackground(.hidden)
            .background(Theme.bg)
            .tint(Theme.ink)
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(Theme.bg, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
    }
}
