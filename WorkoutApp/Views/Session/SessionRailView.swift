import SwiftUI
import WorkoutCore
import WorkoutFlow

/// The session tab's active screen: one scrollable logbook rail over
/// `engine.rows` — every station, stretch, rest, drill, and ride block
/// is a row; the engine decided everything (placement,
/// pills, countdowns, judgments) upstream. Rows only render models and
/// send actions.
struct SessionRailView: View {
    @Bindable var engine: SessionEngine
    @Binding var selectedTab: AppTab
    var onEntrySheetPresentationChanged: (Bool) -> Void = { _ in }
    @State private var entrySheetItemID: String?
    @State private var editingItemID: String?
    @State private var openingFieldID: String?
    @State private var removingItemID: String?
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(spacing: 0) {
                    header
                    LazyVStack(spacing: 8) {
                        ForEach(engine.rows) { row in
                            rowView(row)
                                .id(row.id)
                        }
                        footer
                    }
                    .padding(.horizontal)
                    .padding(.bottom, 24)
                }
            }
            .onChange(of: engine.stepNumber) {
                scrollToCurrent(proxy)
            }
            .onChange(of: dynamicTypeSize) {
                scrollToCurrent(proxy)
            }
            .onAppear {
                scrollToCurrent(proxy)
                presentAwaitedResult()
            }
        }
        // A drill that finished and needs a typed result asks for it now,
        // instead of sitting on a row the athlete has to decode.
        .onChange(of: engine.itemAwaitingResultID) {
            presentAwaitedResult()
        }
        .background(Theme.bg)
        .sheet(item: $entrySheetItemID, onDismiss: {
            onEntrySheetPresentationChanged(false)
        }) { itemID in
            if let item = engine.item(withID: itemID) {
                EntrySheetView(engine: engine, item: item, openingFieldID: openingFieldID)
                    .presentationDetents([.large])
                    .preferredColorScheme(.dark)
            }
        }
        .sheet(item: $editingItemID, onDismiss: removeRequestedSet) { itemID in
            if let item = engine.item(withID: itemID),
               let set = engine.loggedSets(for: item).first {
                let sets = engine.loggedSets(for: item)
                LoggedSetEditSheet(
                    set: set,
                    linkedSets: Array(sets.dropFirst()),
                    onSubmit: { correction in
                        engine.correctLoggedSets(sets, for: item, correction: correction)
                    },
                    onRemove: { removingItemID = itemID }
                )
                    .presentationDetents([.large])
            }
        }
    }

    /// After the sheet is gone: it still reads the set while it closes.
    private func removeRequestedSet() {
        guard let itemID = removingItemID else { return }
        removingItemID = nil
        withItem(itemID) { engine.removeLoggedSets(for: $0) }
    }

    private func scrollToCurrent(_ proxy: ScrollViewProxy) {
        guard let currentID = engine.rows.first(where: { row in
            switch row {
            case .header: false
            case .exercise(let model): model.placement == .current
            case .rest(let model): model.placement == .current
            }
        })?.id else { return }
        withAnimation(reduceMotion ? nil : AppMotion.animation(.stateChange)) {
            proxy.scrollTo(currentID, anchor: .center)
        }
    }

    // MARK: - Header

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            AdaptiveRow(alignment: .firstTextBaseline) {
                Text(engine.plan?.dayName ?? engine.workoutName)
                    .sessionFont(20, weight: .heavy)
                    .foregroundStyle(Theme.ink)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if let position = engine.workPosition?.text {
                    Text(position)
                        .sessionFont(14, weight: .semibold)
                        .foregroundStyle(Theme.dim)
                        .monospacedDigit()
                        .contentTransition(.numericText())
                        .appMotion(.numeric, value: position)
                        .accessibilityIdentifier("work-position")
                }
            }
            if engine.isTestWeek {
                Chip(text: "Test week", color: Theme.dim)
            }
            if let plan = engine.plan {
                CoachWorkoutInfo(plan: plan)
            }
            if let notes = engine.plan?.notes {
                Text(notes)
                    .sessionFont(13)
                    .foregroundStyle(Theme.dim)
            }
            if let dayNote = engine.plan?.coachNotes?.day {
                Text("Coach: \(dayNote)")
                    .sessionFont(13)
                    .foregroundStyle(Theme.ink)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding()
    }

    private var footer: some View {
        Group {
            if engine.phase == .superset, engine.hasPersistableRoundWork, !engine.canCompleteRound {
                Button("End round early") {
                    engine.endRoundEarly()
                }
                .buttonStyle(.app(.quiet))
                .padding(.top, 8)
            }
        }
    }

    // MARK: - Row dispatch

    @ViewBuilder
    private func rowView(_ row: SessionRow) -> some View {
        switch row {
        case .header(let model):
            RailHeaderRow(model: model)
        case .exercise(let model):
            ExerciseRowView(
                model: model,
                win: engine.liveWinItemID == model.itemID ? engine.liveWin : nil,
                onOpenField: { presentEntrySheet(itemID: model.itemID, fieldID: $0) },
                onConfirm: { confirmExercise(model) },
                onUnconfirm: { engine.unconfirm(itemID: model.itemID) },
                onOpenSheet: { presentEntrySheet(itemID: model.itemID) },
                onStopwatch: { toggleStopwatch(model) },
                onSwap: { exerciseID in
                    if let item = engine.item(withID: model.itemID), let slotID = item.slotID {
                        engine.swap(slotID: slotID, to: exerciseID)
                    }
                },
                onTempoToggle: {
                    if model.timed != nil {
                        engine.toggleTimedExercise()
                    } else {
                        withItem(model.itemID) { engine.toggleTempo(for: $0) }
                    }
                },
                onComplete: { withItem(model.itemID) { engine.completeTempoItem($0) } },
                onSkip: { engine.skipCurrentStep() },
                onAdjustReps: { delta in withItem(model.itemID) { engine.adjustPendingRepCount(for: $0, by: delta) } },
                onFinishPartialTimed: { engine.finishPartialTimedExercise() },
                onAdjustMetric: { metric, delta in engine.adjustTimedMetric(metric, by: delta) },
                onEdit: {
                    if model.editableSetID != nil {
                        editingItemID = model.itemID
                    }
                }
            )
        case .rest(let model):
            RestRowView(
                model: model,
                onToggle: { withItem(model.itemID) { engine.toggleTempo(for: $0) } },
                onSkip: { engine.skipCurrentStep() },
                onAdjust: { engine.adjustRest(by: $0) }
            )
        }
    }

    private func withItem(_ itemID: String, _ action: (PlannedItem) -> Void) {
        if let item = engine.item(withID: itemID) {
            action(item)
        }
    }

    /// The row checkmark always opens the editor so a station cannot be
    /// completed accidentally without reviewing and entering its values.
    private func confirmExercise(_ model: ExerciseRowModel) {
        presentEntrySheet(itemID: model.itemID)
    }

    private func presentAwaitedResult() {
        guard let itemID = engine.itemAwaitingResultID, entrySheetItemID == nil,
              editingItemID == nil else { return }
        presentEntrySheet(itemID: itemID)
    }

    private func presentEntrySheet(itemID: String, fieldID: String? = nil) {
        openingFieldID = fieldID
        onEntrySheetPresentationChanged(true)
        entrySheetItemID = itemID
    }

    private func toggleStopwatch(_ model: ExerciseRowModel) {
        guard let item = engine.item(withID: model.itemID) else { return }
        if engine.runningStopwatchItemID == item.id {
            engine.stopStopwatch()
        } else {
            engine.startStopwatch(for: item)
        }
    }
}

extension String: @retroactive Identifiable {
    public var id: String { self }
}
