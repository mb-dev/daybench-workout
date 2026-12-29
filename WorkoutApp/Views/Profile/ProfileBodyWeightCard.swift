import SwiftUI
import SwiftData
import WorkoutCore
import WorkoutFlow

/// Frame G's body-weight card — current value, delta since program start,
/// one-tap "+ Log", a trend spark, and dated history rows tagged with
/// provenance ("Health" / "logged here"). This is bodyweight's ONE home
/// now (`ProgressAdminRow`'s pill routes here; the old
/// `BodyWeightProgressCard`/`BodyWeightDetailView` are retired).
struct ProfileBodyWeightCard: View {
    let entries: [BodyWeightEntry]
    let programStartDate: Date
    @Environment(\.modelContext) private var modelContext
    @State private var showingLogSheet = false
    @State private var editingEntry: BodyWeightEntry?
    private let unit = WeightUnit.current

    private var sortedEntries: [BodyWeightEntry] {
        entries.sorted { $0.date < $1.date }
    }

    private var recentEntries: [BodyWeightEntry] {
        Array(sortedEntries.reversed().prefix(8))
    }

    private var summary: BodyWeightSummary {
        bodyWeightSummary(entries: entries, programStartDate: programStartDate, unit: unit)
    }

    var body: some View {
        Card(.tile) {
            SectionLabel(text: "Body weight · used at each exercise's date")
                .onAppear {
                    // First visit IS the opt-in moment for Health
                    // body-weight sync — the deferred authorization
                    // happens where the feature lives, not at launch.
                    guard !BodyWeightHealthKitCoordinator.isSyncEnabled else { return }
                    BodyWeightHealthKitCoordinator.isSyncEnabled = true
                    BodyWeightHealthKitCoordinator.shared.start(modelContext: modelContext)
                }
            HStack(alignment: .lastTextBaseline, spacing: 10) {
                if let current = summary.current {
                    // `Text` concatenation (`+`) requires both operands to
                    // stay `Text` — call `Theme.scaledFont` directly
                    // (same Dynamic Type scaling as `.sessionFont`/`.sessionMono`,
                    // preserves the concrete `Text` type `+` needs).
                    (Text(current.weight.value(in: unit).formatted(.number.precision(.fractionLength(0...0))))
                        .font(Theme.scaledFont(size: 28, weight: .bold, design: .monospaced, relativeTo: Theme.relativeStyle(forSize: 28)))
                        + Text(" \(unit.label)").font(Theme.scaledFont(size: 13, relativeTo: Theme.relativeStyle(forSize: 13))).foregroundStyle(Theme.dim))
                        .foregroundStyle(Theme.ink)
                } else {
                    Text("No entries yet")
                        .sessionFont(15)
                        .foregroundStyle(Theme.dim)
                }
                if let delta = summary.deltaSinceStart {
                    let improving = delta < 0 // losing weight reads as "beat" here, matching the mock's ▼ 3 = beat-green
                    Text("\(delta < 0 ? "▼" : (delta > 0 ? "▲" : "•")) \(abs(delta).formatted(.number.precision(.fractionLength(0...1)))) since start")
                        .sessionMono(12, weight: .semibold)
                        .foregroundStyle(improving ? Theme.beat : Theme.matched)
                }
                Spacer()
                Button {
                    showingLogSheet = true
                } label: {
                    Text("+ Log")
                        .sessionFont(12, weight: .bold)
                        .foregroundStyle(Theme.ink)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 4)
                        .overlay { Capsule().stroke(Theme.edge, lineWidth: 1) }
                }
            }
            if sortedEntries.count > 1 {
                Sparkline(values: sortedEntries.map { $0.weight.value(in: unit) }, tint: Theme.faint)
            }
            ForEach(recentEntries, id: \.id) { entry in
                BodyWeightHistoryRow(
                    entry: entry,
                    unit: unit,
                    isFirstEntry: entry.id == sortedEntries.first?.id,
                    onEdit: entry.source == .loggedHere ? { editingEntry = entry } : nil
                )
            }
        }
        .sheet(isPresented: $showingLogSheet) {
            BodyWeightQuickLogSheet(unit: unit) { weight, date in
                let entry = BodyWeightEntry(date: date, weight: weight, source: .loggedHere)
                modelContext.insert(entry)
                try? modelContext.save()
                BodyWeightHealthKitCoordinator.shared.writeBackPendingEntries(entries: entries + [entry])
            }
            .presentationDragIndicator(.visible)
        }
        .sheet(item: $editingEntry) { entry in
            BodyWeightEntryEditorSheet(entry: entry)
                .presentationDragIndicator(.visible)
        }
    }
}

private struct BodyWeightHistoryRow: View {
    let entry: BodyWeightEntry
    let unit: WeightUnit
    let isFirstEntry: Bool
    let onEdit: (() -> Void)?

    private var provenanceText: String {
        switch entry.source {
        case .health: "Health"
        case .loggedHere: isFirstEntry ? "first entry" : "logged here"
        }
    }

    var body: some View {
        Button {
            onEdit?()
        } label: {
            HStack {
                VStack(alignment: .leading, spacing: 1) {
                    Text(entry.date.formatted(.dateTime.month(.abbreviated).day()))
                        .sessionFont(13)
                        .foregroundStyle(Theme.ink)
                    Text(provenanceText)
                        .sessionFont(10)
                        .foregroundStyle(Theme.faint)
                }
                Spacer()
                (Text(entry.weight.value(in: unit).formatted(.number.precision(.fractionLength(0...1))))
                    .font(Theme.scaledFont(size: 13, weight: .semibold, design: .monospaced, relativeTo: Theme.relativeStyle(forSize: 13)))
                    + Text(" \(unit.label)").font(Theme.scaledFont(size: 10, relativeTo: Theme.relativeStyle(forSize: 10))).foregroundStyle(Theme.dim))
                    .foregroundStyle(Theme.ink)
            }
            .padding(.vertical, 3)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(onEdit == nil)
    }
}

/// The "+ Log" sheet — deliberately minimal (date defaults to now, one
/// numeric field) since the design contract calls this "quick to log,"
/// unlike the old Progress card's always-visible inline field + chart.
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
            .navigationTitle("Log Body Weight")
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
                            .foregroundStyle(.red)
                    }
                }
                Section {
                    Button("Delete Entry", role: .destructive) {
                        modelContext.delete(entry)
                        try? modelContext.save()
                        dismiss()
                    }
                }
                if let saveError {
                    Section {
                        Text(saveError).font(.caption).foregroundStyle(.red)
                    }
                }
            }
            .navigationTitle("Edit Body Weight")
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
