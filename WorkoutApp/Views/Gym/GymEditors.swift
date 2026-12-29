import SwiftUI
import WorkoutCore

/// A sheet that edits one thing: Cancel drops the changes, Save keeps them.
private struct GymEditorSheet<Content: View>: View {
    let title: String
    let canSave: Bool
    let save: () -> Void
    @ViewBuilder let content: () -> Content

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Group { content() }
                    .listRowBackground(Theme.card)
            }
            .gymListStyle(title: title)
            .scrollDismissesKeyboard(.interactively)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        save()
                        dismiss()
                    }
                    .disabled(!canSave)
                    .accessibilityIdentifier("gym-editor-save")
                }
            }
        }
    }
}

struct GymSectionEditor: View {
    @State var section: GymSection
    let onSave: (GymSection) -> Void

    var body: some View {
        GymEditorSheet(title: "Section", canSave: !section.name.trimmed.isEmpty) {
            var saved = section
            saved.name = section.name.trimmed
            onSave(saved)
        } content: {
            TextField("Name, such as Racks or Back wall", text: $section.name)
                .accessibilityIdentifier("gym-section-name")
        }
    }
}

struct GymMachineEditor: View {
    /// One load field as typed.
    private struct LoadDraft: Identifiable {
        let id = UUID()
        var field: String
        var unit: WeightUnit
        var stack: String
        var addOns: String

        var options: MachineLoadOptions? {
            guard let stack = WeightRack.parse(stack), !stack.sizes.isEmpty,
                  let addOns = WeightRack.parse(addOns) else { return nil }
            return MachineLoadOptions(
                field: field, unit: unit, stackValues: stack.sizes,
                addOnValues: addOns.sizes.isEmpty ? nil : addOns.sizes
            )
        }
    }

    private static let fields: [(id: String, name: String)] = [
        ("total", "Weight"), ("iron", "Plates"), ("air", "Air"),
        ("band", "Band"), ("assistance", "Assistance"),
    ]

    let sections: [GymSection]
    let units: WeightUnit
    let onSave: (GymMachine) -> Void
    @State private var machine: GymMachine
    @State private var loads: [LoadDraft]

    init(machine: GymMachine, sections: [GymSection], units: WeightUnit, onSave: @escaping (GymMachine) -> Void) {
        self.sections = sections
        self.units = units
        self.onSave = onSave
        _machine = State(initialValue: machine)
        _loads = State(initialValue: machine.loads.map {
            LoadDraft(
                field: $0.field, unit: $0.unit,
                stack: WeightRack.text(sizes: $0.stackValues, counts: nil),
                addOns: WeightRack.text(sizes: $0.addOnValues ?? [], counts: nil)
            )
        })
    }

    var body: some View {
        GymEditorSheet(
            title: "Machine",
            canSave: !machine.name.trimmed.isEmpty && loads.allSatisfy { $0.options != nil }
        ) {
            var saved = machine
            saved.name = machine.name.trimmed
            saved.loads = loads.compactMap(\.options)
            saved.notes = machine.notes?.trimmed.isEmpty == false ? machine.notes?.trimmed : nil
            onSave(saved)
        } content: {
            Section {
                TextField("Name", text: $machine.name)
                    .accessibilityIdentifier("gym-machine-name")
                GymSectionPicker(selection: $machine.section, sections: sections)
                GymExerciseLink(title: "Exercises it serves", selection: $machine.exerciseIds)
            }
            ForEach($loads) { $load in
                Section("Load choices") {
                    Picker("Sets", selection: $load.field) {
                        ForEach(Self.fields, id: \.id) { Text($0.name).tag($0.id) }
                    }
                    Picker("Unit", selection: $load.unit) {
                        Text("lbs").tag(WeightUnit.lbs)
                        Text("kg").tag(WeightUnit.kg)
                    }
                    LabeledSizes(label: "Stack", prompt: "10-200 by 10", text: $load.stack)
                    LabeledSizes(label: "Add-ons", prompt: "2.5, 5", text: $load.addOns)
                    Button("Remove these choices", role: .destructive) {
                        loads.removeAll { $0.id == load.id }
                    }
                }
            }
            Section {
                Button("Add load choices", systemImage: "plus") {
                    loads.append(LoadDraft(field: "total", unit: units, stack: "", addOns: ""))
                }
            }
            Section("Notes") {
                TextField("Notes", text: Binding(
                    get: { machine.notes ?? "" },
                    set: { machine.notes = $0 }
                ), axis: .vertical)
            }
        }
    }
}

struct WeightRackEditor: View {
    let sections: [GymSection]
    let units: WeightUnit
    let onSave: (WeightRack) -> Void
    @State private var rack: WeightRack
    @State private var sizes: String
    @State private var bar: String
    @State private var lifts: [String]

    init(rack: WeightRack, sections: [GymSection], units: WeightUnit, onSave: @escaping (WeightRack) -> Void) {
        self.sections = sections
        self.units = units
        self.onSave = onSave
        _rack = State(initialValue: rack)
        _sizes = State(initialValue: WeightRack.text(sizes: rack.sizes, counts: rack.counts))
        _bar = State(initialValue: rack.bar.map { Format.compact($0) } ?? "")
        _lifts = State(initialValue: rack.exerciseIds ?? [])
    }

    private var parsed: (sizes: [Double], counts: [String: Int])? {
        WeightRack.parse(sizes)
    }

    private var barWeight: Double? {
        Double(bar.trimmed)
    }

    var body: some View {
        GymEditorSheet(
            title: rack.kind.displayName,
            canSave: !rack.name.trimmed.isEmpty && parsed?.sizes.isEmpty == false
                && (bar.trimmed.isEmpty || (barWeight ?? 0) > 0)
        ) {
            var saved = rack
            saved.name = rack.name.trimmed
            saved.sizes = parsed?.sizes ?? []
            saved.counts = parsed?.counts.isEmpty == false ? parsed?.counts : nil
            saved.bar = rack.kind == .plates ? barWeight : nil
            saved.exerciseIds = lifts.isEmpty ? nil : lifts
            onSave(saved)
        } content: {
            Section {
                TextField("Name", text: $rack.name)
                GymSectionPicker(selection: $rack.section, sections: sections)
            }
            Section {
                TextField("Sizes", text: $sizes, axis: .vertical)
                    .keyboardType(.numbersAndPunctuation)
                    .autocorrectionDisabled()
                    .accessibilityLabel("Sizes in \(units.rawValue)")
                    .accessibilityIdentifier("gym-rack-sizes")
                if rack.kind == .plates {
                    LabeledSizes(label: "Bar", prompt: units == .lbs ? "45" : "20", text: $bar)
                }
            } header: {
                Text("Sizes (\(units.rawValue))")
            } footer: {
                Text(footnote)
            }
            Section {
                GymExerciseLink(title: "Only for these lifts", selection: $lifts)
            } footer: {
                Text("Leave empty for the gym's general rack.")
            }
        }
    }

    private var footnote: String {
        let format = "Separate with commas. 5-50 by 5 is a range."
        return switch rack.kind {
        case .dumbbell: "\(format) Each size is one dumbbell."
        case .plates: "\(format) 45x4 means there are four 45 plates."
        case .kettlebell, .fixedBarbell: format
        }
    }
}

private struct LabeledSizes: View {
    let label: String
    let prompt: String
    @Binding var text: String

    var body: some View {
        LabeledContent(label) {
            TextField(prompt, text: $text)
                .keyboardType(.numbersAndPunctuation)
                .autocorrectionDisabled()
                .multilineTextAlignment(.trailing)
                .accessibilityLabel(label)
        }
    }
}

private struct GymSectionPicker: View {
    @Binding var selection: String?
    let sections: [GymSection]

    var body: some View {
        Picker("Section", selection: $selection) {
            Text("None").tag(String?.none)
            ForEach(sections) { Text($0.name).tag(String?.some($0.id)) }
        }
    }
}

private struct GymExerciseLink: View {
    let title: String
    @Binding var selection: [String]

    var body: some View {
        NavigationLink {
            GymExercisePicker(title: title, selection: $selection)
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                if !selection.isEmpty {
                    Text(selection.map { Catalog.exercise(id: $0)?.name ?? $0 }.joined(separator: ", "))
                        .font(.caption)
                        .foregroundStyle(Theme.dim)
                        .lineLimit(3)
                }
            }
        }
    }
}

private struct GymExercisePicker: View {
    let title: String
    @Binding var selection: [String]
    @State private var query = ""
    /// Chosen moves sit at the top, as chosen when the list opened.
    @State private var first: Set<String> = []

    private var exercises: [Exercise] {
        Catalog.exercises
            .filter { query.isEmpty || $0.name.localizedCaseInsensitiveContains(query) }
            .sorted {
                (first.contains($0.id) ? 0 : 1, $0.name) < (first.contains($1.id) ? 0 : 1, $1.name)
            }
    }

    var body: some View {
        List(exercises) { exercise in
            Button {
                if let index = selection.firstIndex(of: exercise.id) {
                    selection.remove(at: index)
                } else {
                    selection.append(exercise.id)
                }
            } label: {
                HStack {
                    Text(exercise.name).foregroundStyle(Theme.ink)
                    Spacer()
                    if selection.contains(exercise.id) {
                        Image(systemName: "checkmark")
                    }
                }
                .contentShape(Rectangle())
            }
            .accessibilityAddTraits(selection.contains(exercise.id) ? .isSelected : [])
            .listRowBackground(Theme.card)
        }
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search exercises")
        .gymListStyle(title: title)
        .onAppear { first = Set(selection) }
    }
}

private extension String {
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
}
