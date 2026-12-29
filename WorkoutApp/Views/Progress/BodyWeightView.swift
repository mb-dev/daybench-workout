import SwiftUI
import SwiftData
import WorkoutCore
import WorkoutFlow

/// Body weight's one home, under Progress: what it is now, how it moved, and
/// every entry with where it came from.
struct BodyWeightView: View {
    let entries: [BodyWeightEntry]
    let programStartDate: Date
    @Environment(\.modelContext) private var modelContext
    @State private var showingLogSheet = false
    @State private var editingEntry: BodyWeightEntry?
    private let unit = WeightUnit.current

    private var sortedEntries: [BodyWeightEntry] {
        entries.sorted { $0.date < $1.date }
    }

    private var summary: BodyWeightSummary {
        bodyWeightSummary(entries: entries, programStartDate: programStartDate, unit: unit)
    }

    /// The app does not know whether the person wants more or less.
    private func change(_ delta: Double) -> String {
        guard abs(delta) >= 0.05 else { return "Same as when your program began" }
        let amount = abs(delta).formatted(.number.precision(.fractionLength(0...1)))
        return "\(amount) \(unit.label) \(delta < 0 ? "less" : "more") than when your program began"
    }

    var body: some View {
        SettingsPage(title: "Body weight") {
            VStack(alignment: .leading, spacing: 4) {
                if let current = summary.current {
                    Text(current.weight.display(in: unit))
                        .sessionMono(28, weight: .bold)
                        .foregroundStyle(Theme.ink)
                    if let delta = summary.deltaSinceStart {
                        SettingsNote(change(delta)).padding(.horizontal, -4)
                    }
                    if sortedEntries.count > 1 {
                        Sparkline(values: sortedEntries.map { $0.weight.value(in: unit) }, tint: Theme.faint)
                            .padding(.top, 8)
                    }
                } else {
                    Text("Nothing logged yet.")
                        .sessionFont(16)
                        .foregroundStyle(Theme.dim)
                }
            }
            .padding(.horizontal, 4)
            .padding(.top, 12)
            CTAButton(title: "Log body weight") { showingLogSheet = true }
                .padding(.top, 20)
            if !entries.isEmpty {
                SettingsSection("Logged") {
                    ForEach(sortedEntries.reversed(), id: \.id) { entry in
                        row(entry)
                    }
                }
            }
        }
        .sheet(isPresented: $showingLogSheet) {
            BodyWeightQuickLogSheet(unit: unit) { weight, date in
                let entry = BodyWeightEntry(date: date, weight: weight, source: .loggedHere)
                modelContext.insert(entry)
                try? modelContext.save()
                syncWithHealth(entry)
            }
            .presentationDragIndicator(.visible)
        }
        .sheet(item: $editingEntry) { entry in
            BodyWeightEntryEditorSheet(entry: entry)
                .presentationDragIndicator(.visible)
        }
    }

    /// An entry from Apple Health is corrected there.
    @ViewBuilder private func row(_ entry: BodyWeightEntry) -> some View {
        let isOwn = entry.source == .loggedHere
        let row = SettingsRow(
            entry.date.formatted(.dateTime.month(.abbreviated).day().year()),
            detail: isOwn ? nil : Text("Apple Health"),
            state: entry.weight.display(in: unit),
            opensPage: isOwn
        )
        if isOwn {
            Button { editingEntry = entry } label: { row }
                .buttonStyle(SettingsRowStyle())
        } else {
            row
        }
    }

    /// The first weight a person logs is when iOS asks about Apple Health:
    /// opening the page never does.
    func syncWithHealth(_ entry: BodyWeightEntry) {
        let coordinator = BodyWeightHealthKitCoordinator.shared
        if !BodyWeightHealthKitCoordinator.isChosen {
            BodyWeightHealthKitCoordinator.isSyncEnabled = true
            coordinator.start(modelContext: modelContext)
        }
        coordinator.writeBackPendingEntries(entries: entries + [entry])
    }
}

/// Quick to log: the date is now unless changed, and one number.
private struct BodyWeightQuickLogSheet: View {
    let unit: WeightUnit
    let onSave: (LoggedWeight, Date) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var draftWeight: Double = 0
    @State private var date = Date.now

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    DatePicker("Date", selection: $date)
                    LogField(label: unit.label, value: $draftWeight, keyboardType: .decimalPad, range: 0...1000)
                }
            }
            .navigationTitle("Body weight")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        onSave(LoggedWeight(value: draftWeight, unit: unit), date)
                        dismiss()
                    }
                    .disabled(draftWeight <= 0)
                }
            }
        }
    }
}

private struct BodyWeightEntryEditorSheet: View {
    @Bindable var entry: BodyWeightEntry
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @State private var draft: BodyWeightEntryDraft
    @State private var saveError: String?

    init(entry: BodyWeightEntry) {
        self.entry = entry
        self._draft = State(initialValue: BodyWeightEntryDraft(entry: entry))
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Measurement") {
                    DatePicker("Date", selection: $draft.date)
                    TextField("Weight", text: $draft.weightText)
                        .keyboardType(.decimalPad)
                    Picker("Unit", selection: $draft.unit) {
                        ForEach(WeightUnit.allCases, id: \.self) { unit in
                            Text(unit.label).tag(unit)
                        }
                    }
                    .pickerStyle(.segmented)
                    if !draft.trimmedWeightText.isEmpty && !draft.weightIsValid {
                        Text("Use a weight greater than 0 and at or below 1000.")
                            .font(.caption)
                            .foregroundStyle(Theme.missed)
                    }
                }
                Section {
                    Button("Delete", role: .destructive) {
                        let id = entry.id
                        modelContext.delete(entry)
                        try? modelContext.save()
                        PhonePairing.deleted(.bodyweight, id: id, context: modelContext)
                        dismiss()
                    }
                }
                if let saveError {
                    Section {
                        Text(saveError).font(.caption).foregroundStyle(Theme.missed)
                    }
                }
            }
            .navigationTitle("Correct body weight")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        draft.apply(to: entry)
                        do {
                            try modelContext.save()
                            dismiss()
                        } catch {
                            modelContext.rollback()
                            saveError = error.localizedDescription
                        }
                    }
                    .disabled(!draft.canSave)
                }
            }
        }
    }
}

extension BodyWeightEntry: @retroactive Identifiable {}
