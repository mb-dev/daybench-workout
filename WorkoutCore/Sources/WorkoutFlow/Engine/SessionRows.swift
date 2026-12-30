import Foundation
import WorkoutCore

/// The finished render list for the session rail — every display
/// decision (titles, pills, dimming, judgment edges, countdown numbers)
/// made HERE, upstream, so the row views are dumb renderers with action
/// callbacks. Live and completed rows are the same types.
public enum SessionRow: Identifiable, Sendable {
    case header(HeaderRowModel)
    case exercise(ExerciseRowModel)
    case rest(RestRowModel)

    public var id: String {
        switch self {
        case .header(let model): model.id
        case .exercise(let model): model.id
        case .rest(let model): model.id
        }
    }
}

/// Where a row stands relative to the walk — drives dimming and
/// interactivity, decided by the builder.
public enum RowPlacement: String, Sendable {
    case done
    case current
    case upcoming
}

public struct PartialFinishModel: Sendable, Equatable {
    public let title: String
    public let accessibilityIdentifier: String

    public init(title: String, accessibilityIdentifier: String) {
        self.title = title
        self.accessibilityIdentifier = accessibilityIdentifier
    }
}

public struct HeaderRowModel: Sendable, Identifiable {
    public let id: String
    public let title: String
    public let detail: String?
    public let placement: RowPlacement

    public init(id: String, title: String, detail: String?, placement: RowPlacement) {
        self.id = id
        self.title = title
        self.detail = detail
        self.placement = placement
    }
}

/// One exercise row, driven by capabilities rather than category:
/// value pills, tempo progress, fixed-duration progress, live metrics,
/// optional/pass controls, swap/edit affordances, and status.
public struct ExerciseRowModel: Sendable, Identifiable {
    public let id: String
    public let itemID: String
    public let exerciseID: String?
    public let title: String
    /// Round-cycled position variation ("Neutral") or side chip, already resolved.
    public let variation: String?
    /// The target/guidance line under the name.
    public let subtitle: String?
    /// "watch for knees caving" style authoring note, when present.
    public let cue: String?
    /// The coach's note for this slot this week; set on rows that are not
    /// done yet, so a finished row never repeats it.
    public var coachNote: String? = nil
    /// Set where the coach changed the program's session: what it had.
    public var coachChange: String? = nil
    public let placement: RowPlacement
    public let status: EntryStatus
    public let isOptional: Bool
    public let isConfirmed: Bool
    /// Judgment edge color key — `nil` renders no edge.
    public let judgment: SlotJudgment?
    /// Load/effort pills, already formatted.
    public let pills: [PillModel]
    /// Whether pills/trailing controls should behave like a station set
    /// (confirm/checkmark). Guided activities can still expose load pills.
    public let usesStationControls: Bool
    /// Whether the one-tap ✓ (Layer 1) is available — a computed target
    /// exists and nothing was hand-entered yet.
    public let canConfirmTarget: Bool
    public let isStopwatch: Bool
    /// Elapsed seconds while this row's stopwatch runs; `nil` otherwise.
    public let stopwatchSeconds: Int?
    /// Set while a per-side stopwatch hold is the current row: it then
    /// gets the same control cluster as a guided stretch.
    public let sidedStopwatch: SidedStopwatchReadout?
    /// The persisted set's ID when this is a finished row whose logged
    /// fields can still be edited in place; `nil` while live or for rows
    /// that did not persist a set.
    public let editableSetID: String?
    /// Swap pool (excluding the current exercise), when swappable.
    public let swapOptions: [SwapOption]
    public let noteEcho: String?
    /// Prior-session reference ("Last: 8/8 reps — avg 31s").
    public let baseline: String?
    /// Exact plates for a barbell total, when the gym's bar and plates can
    /// build the current or completed load.
    public let barbellPlateLayout: BarbellPlateLayout?
    /// The unit of that bar and its plates: the rack's, not the app's.
    public var barbellUnit: WeightUnit = .current
    /// Whether the entry sheet of this row has anything besides a note.
    public var hasDetailsToLog = true
    public let tempo: TempoReadout?
    public let timed: TimedReadout?
    public let metrics: [MetricDialModel]

    public init(
        id: String,
        itemID: String,
        exerciseID: String?,
        title: String,
        variation: String?,
        subtitle: String?,
        cue: String?,
        placement: RowPlacement,
        status: EntryStatus,
        isOptional: Bool,
        isConfirmed: Bool,
        judgment: SlotJudgment?,
        pills: [PillModel],
        usesStationControls: Bool = false,
        canConfirmTarget: Bool,
        isStopwatch: Bool,
        stopwatchSeconds: Int?,
        sidedStopwatch: SidedStopwatchReadout? = nil,
        editableSetID: String?,
        swapOptions: [SwapOption],
        noteEcho: String?,
        baseline: String?,
        barbellPlateLayout: BarbellPlateLayout? = nil,
        tempo: TempoReadout?,
        timed: TimedReadout?,
        metrics: [MetricDialModel]
    ) {
        self.id = id
        self.itemID = itemID
        self.exerciseID = exerciseID
        self.title = title
        self.variation = variation
        self.subtitle = subtitle
        self.cue = cue
        self.placement = placement
        self.status = status
        self.isOptional = isOptional
        self.isConfirmed = isConfirmed
        self.judgment = judgment
        self.pills = pills
        self.usesStationControls = usesStationControls
        self.canConfirmTarget = canConfirmTarget
        self.isStopwatch = isStopwatch
        self.stopwatchSeconds = stopwatchSeconds
        self.sidedStopwatch = sidedStopwatch
        self.editableSetID = editableSetID
        self.swapOptions = swapOptions
        self.noteEcho = noteEcho
        self.baseline = baseline
        self.barbellPlateLayout = barbellPlateLayout
        self.tempo = tempo
        self.timed = timed
        self.metrics = metrics
    }

    public struct PillModel: Sendable, Identifiable {
        public let id: String
        public let label: String
        public let value: String
        public let isPlaceholder: Bool

        public init(id: String, label: String, value: String, isPlaceholder: Bool) {
            self.id = id
            self.label = label
            self.value = value
            self.isPlaceholder = isPlaceholder
        }

        /// The cell of the number pad this number belongs to.
        public var editorFieldID: String {
            switch id {
            case "effort": ExerciseEntryEditorFieldID.effort
            case "first-set": ExerciseEntryEditorFieldID.firstSet
            case "bodyweight": ExerciseEntryEditorFieldID.load(LoggedSetField.totalLoadID)
            default: ExerciseEntryEditorFieldID.load(id)
            }
        }
    }

    public struct SwapOption: Sendable, Identifiable {
        public let id: String
        public let name: String

        public init(id: String, name: String) {
            self.id = id
            self.name = name
        }
    }

    /// A stopwatch hold done one side at a time: which side is up, and
    /// what the left side already logged.
    public struct SidedStopwatchReadout: Sendable, Equatable {
        public let side: ExerciseSide
        /// Elapsed seconds while the watch runs; `nil` when stopped.
        public let runningSeconds: Int?
        public let leftSeconds: Int?

        public init(side: ExerciseSide, runningSeconds: Int?, leftSeconds: Int?) {
            self.side = side
            self.runningSeconds = runningSeconds
            self.leftSeconds = leftSeconds
        }
    }

    public struct TempoReadout: Sendable {
        public let mode: TempoState.Mode
        public let stepLabel: String?
        public let secondsRemaining: Int
        public let pass: Int
        public let totalPasses: Int
        /// Athlete-facing progress. Per-side exercises describe reps per
        /// side instead of exposing the runner's doubled L/R pass count.
        public let progressLabel: String
        public let sideLabel: String?
        public let pendingRepCount: Int
        public let repRange: ClosedRange<Int>?
        /// Available when paused with partial work that can be logged
        /// honestly instead of skipped.
        public let partialFinish: PartialFinishModel?
        /// Set once the timer has finished and the drill is waiting for a
        /// typed result: the button title that opens the entry sheet.
        public let resultPrompt: String?
        /// Why the rep dial opened on its number ("Last time 5: one more").
        public let repCountNote: String?
        /// The running step is a hold the athlete ends: the transport
        /// button stops and logs it instead of pausing.
        public let endsHoldOnTap: Bool

        public init(
            mode: TempoState.Mode,
            stepLabel: String?,
            secondsRemaining: Int,
            pass: Int,
            totalPasses: Int,
            progressLabel: String,
            sideLabel: String?,
            pendingRepCount: Int,
            repRange: ClosedRange<Int>?,
            partialFinish: PartialFinishModel?,
            resultPrompt: String? = nil,
            repCountNote: String? = nil,
            endsHoldOnTap: Bool = false
        ) {
            self.mode = mode
            self.stepLabel = stepLabel
            self.secondsRemaining = secondsRemaining
            self.pass = pass
            self.totalPasses = totalPasses
            self.progressLabel = progressLabel
            self.sideLabel = sideLabel
            self.pendingRepCount = pendingRepCount
            self.repRange = repRange
            self.partialFinish = partialFinish
            self.resultPrompt = resultPrompt
            self.repCountNote = repCountNote
            self.endsHoldOnTap = endsHoldOnTap
        }
    }

    public struct TimedReadout: Sendable {
        public let mode: TimedRunState.Mode
        public let secondsRemaining: Int
        public let totalSeconds: Int
        public let heartRate: Int?
        public let zone: HeartRateZoneState?
        public let partialFinish: PartialFinishModel?

        public init(
            mode: TimedRunState.Mode,
            secondsRemaining: Int,
            totalSeconds: Int,
            heartRate: Int?,
            zone: HeartRateZoneState?,
            partialFinish: PartialFinishModel?
        ) {
            self.mode = mode
            self.secondsRemaining = secondsRemaining
            self.totalSeconds = totalSeconds
            self.heartRate = heartRate
            self.zone = zone
            self.partialFinish = partialFinish
        }
    }

    public struct MetricDialModel: Sendable, Identifiable {
        public var id: ExerciseMetric { metric }
        public let metric: ExerciseMetric
        public let label: String
        public let value: Int

        public init(metric: ExerciseMetric, label: String, value: Int) {
            self.metric = metric
            self.label = label
            self.value = value
        }
    }
}

public struct RestRowModel: Sendable, Identifiable {
    public let id: String
    public let itemID: String
    /// "Rest" or the stretch's name.
    public let title: String
    public let placement: RowPlacement
    /// Plain rest countdown, when running.
    public let secondsRemaining: Int?
    public let totalSeconds: Int?
    /// A rest stretch renders a tempo control instead of a countdown.
    public let tempo: ExerciseRowModel.TempoReadout?
    public let isStretch: Bool

    public init(
        id: String,
        itemID: String,
        title: String,
        placement: RowPlacement,
        secondsRemaining: Int?,
        totalSeconds: Int?,
        tempo: ExerciseRowModel.TempoReadout?,
        isStretch: Bool
    ) {
        self.id = id
        self.itemID = itemID
        self.title = title
        self.placement = placement
        self.secondsRemaining = secondsRemaining
        self.totalSeconds = totalSeconds
        self.tempo = tempo
        self.isStretch = isStretch
    }
}

// MARK: - Builder

public extension SessionEngine {
    /// The whole rail, one row per plan step element, grouped naturally
    /// by the plan's own order. Rounds get header rows; placement is
    /// derived from the walk cursor.
    var rows: [SessionRow] {
        guard let state else { return [] }
        var rows: [SessionRow] = []
        var seenRounds = Set<Int>()
        var seenSlots = Set<String>()
        let currentIndices = Set(currentGroup?.itemIndices ?? [])
        let currentGroupIndex = state.groupIndex

        for (index, item) in state.plan.items.enumerated() {
            let groupIndex = groupIndex(containing: index)
            let placement: RowPlacement = currentIndices.contains(index)
                ? .current
                : (groupIndex < currentGroupIndex ? .done : .upcoming)

            if state.plan.ordering == .slotMajor {
                // Straight sets: one header per SLOT boundary (round
                // numbers repeat per slot, so round headers would lie).
                if item.role == .work, let slotID = item.slotID, !seenSlots.contains(slotID) {
                    seenSlots.insert(slotID)
                    rows.append(.header(HeaderRowModel(
                        id: "header-slot-\(slotID)",
                        title: exercise(for: item)?.name ?? item.exerciseName ?? "Exercise",
                        detail: state.plan.guidanceText(for: item),
                        placement: placement
                    )))
                }
            } else if item.round > 0, !seenRounds.contains(item.round), item.role == .work {
                seenRounds.insert(item.round)
                rows.append(.header(HeaderRowModel(
                    id: "header-r\(item.round)",
                    title: state.plan.roundPosition(ofRound: item.round).label,
                    detail: nil,
                    placement: placement
                )))
            }

            // The coach's note rides on every row still ahead of or at the
            // walk, whichever builder made it.
            func exerciseRow(_ model: ExerciseRowModel) -> SessionRow {
                var model = model
                if placement != .done {
                    model.coachNote = state.plan.coachNote(for: item)
                    model.coachChange = item.coachChanged
                }
                return .exercise(model)
            }

            switch item.role {
            case .work:
                // Presentation follows the prescription, not the round
                // style: a tempo item is a guided activity; anything
                // effort-shaped is a station with pills + confirm.
                if item.prescription == .timed {
                    rows.append(exerciseRow(timedExerciseRow(item: item, placement: placement)))
                } else if item.prescription == .tempo {
                    rows.append(exerciseRow(activityRow(item: item, placement: placement)))
                } else {
                    rows.append(exerciseRow(stationRow(item: item, placement: placement)))
                }
            case .restStretch:
                rows.append(exerciseRow(stretchRow(item: item, placement: placement)))
            case .rest:
                // Older saved plans can contain several rests with the same
                // item ID. Keep persistence unchanged, but give SwiftUI and
                // scrollTo a distinct identity for each occurrence.
                rows.append(.rest(restRow(item: item, rowID: "\(item.id)-rail-\(index)", placement: placement)))
            }
        }
        return rows
    }

    internal func groupIndex(containing itemIndex: Int) -> Int {
        groups.firstIndex { $0.itemIndices.contains(itemIndex) } ?? 0
    }

    /// How many sets a slot-major slot runs — the "of N" in "Set n of N".
    private func setCount(forSlot item: PlannedItem) -> Int {
        guard let state, let slotID = item.slotID else { return item.round }
        return state.plan.items.filter { $0.role == .work && $0.slotID == slotID }.count
    }

    private func stationRow(item: PlannedItem, placement: RowPlacement) -> ExerciseRowModel {
        let exercise = exercise(for: item)
        let entry = entry(for: item.id)
        let suggestedTarget = hasComputedTarget(for: item) ? target(for: item) : nil

        // A finished strength row reads and edits its persisted set — the
        // source of truth once logged — not the pre-persist entry buffer.
        let doneSet = placement == .done ? loggedSet(for: item) : nil
        if let doneSet {
            let guidance = state?.plan.guidanceText(for: item)
            let doneSubtitle: String?
            if state?.plan.ordering == .slotMajor {
                doneSubtitle = ["Set \(item.round) of \(setCount(forSlot: item))", guidance]
                    .compactMap { $0 }
                    .joined(separator: " · ")
            } else {
                doneSubtitle = guidance
            }
            return ExerciseRowModel(
                id: item.id,
                itemID: item.id,
                exerciseID: item.exerciseID,
                title: exercise?.name ?? item.exerciseName ?? "Exercise",
                variation: doneSet.progressionOptionLabel ?? doneSet.grip?.displayName ?? item.grip?.displayName,
                subtitle: doneSubtitle,
                cue: nil,
                placement: placement,
                status: .confirmed,
                isOptional: false,
                isConfirmed: true,
                judgment: nil,
                pills: loggedStationPills(from: doneSet),
                canConfirmTarget: false,
                isStopwatch: false,
                stopwatchSeconds: nil,
                editableSetID: doneSet.id,
                swapOptions: [],
                noteEcho: doneSet.note.flatMap { $0.isEmpty ? nil : $0 },
                baseline: nil,
                barbellPlateLayout: barbellPlateLayout(for: doneSet, exercise: exercise),
                tempo: nil,
                timed: nil,
                metrics: []
            )
        }

        var pills = loadPills(
            for: item,
            exercise: exercise,
            entry: entry,
            suggestedTarget: suggestedTarget
        )
        let unit = exercise?.effortUnit ?? .reps
        if case .restPause = item.prescription {
            let firstSet = entry.firstSetEffort ?? 0
            pills.append(ExerciseRowModel.PillModel(
                id: "first-set",
                label: "first",
                value: firstSet > 0 ? Format.compact(firstSet) : "—",
                isPlaceholder: firstSet <= 0
            ))
        }
        pills.append(ExerciseRowModel.PillModel(
            id: "effort",
            label: item.prescription.isRestPause ? "total" : unit.inputLabel,
            value: entry.effort > 0
                ? Format.compact(entry.effort)
                : suggestedTarget?.effortValue.map { Format.compact($0) } ?? "—",
            isPlaceholder: entry.effort <= 0 && suggestedTarget?.effortValue == nil
        ))

        let subtitle: String?
        let guidance = state?.plan.guidanceText(for: item)
        let computedTarget = suggestedTarget == nil ? nil : targetText(for: item)
        if state?.plan.ordering == .slotMajor {
            let setLabel = "Set \(item.round) of \(setCount(forSlot: item))"
            subtitle = placement == .current
                ? [setLabel, guidance, computedTarget].compactMap { $0 }.joined(separator: " · ")
                : setLabel
        } else if placement == .current {
            subtitle = [guidance, computedTarget].compactMap { $0 }.joined(separator: " · ")
        } else {
            subtitle = guidance
        }

        let swapOptions: [ExerciseRowModel.SwapOption]
        if placement != .done {
            swapOptions = Catalog.exerciseSelectionOptions(
                policy: .swapPool(item.swapPool),
                preferredID: item.exerciseID
            )
                .filter { $0.id != item.exerciseID }
                .map { ExerciseRowModel.SwapOption(id: $0.id, name: $0.name) }
        } else {
            swapOptions = []
        }

        var row = ExerciseRowModel(
            id: item.id,
            itemID: item.id,
            exerciseID: item.exerciseID,
            title: exercise?.name ?? item.exerciseName ?? "Exercise",
            variation: exercise?.progressionOption(id: entry.progressionOptionID)?.label ?? item.grip?.displayName,
            subtitle: subtitle,
            cue: exercise?.localizedCue(),
            placement: placement,
            status: entry.status,
            isOptional: item.optional,
            isConfirmed: entry.status == .confirmed,
            judgment: placement == .current ? judgment(for: item) : nil,
            pills: pills,
            usesStationControls: true,
            canConfirmTarget: placement == .current && hasComputedTarget(for: item) && entry.status != .confirmed,
            isStopwatch: isStopwatchItem(item),
            stopwatchSeconds: stopwatchElapsedSeconds(for: item.id),
            sidedStopwatch: sidedStopwatch(item: item, exercise: exercise, entry: entry, placement: placement),
            editableSetID: nil,
            swapOptions: swapOptions,
            noteEcho: entry.note.isEmpty ? nil : entry.note,
            baseline: targets.lastReferenceText(for: item, exercise: exercise),
            barbellPlateLayout: barbellPlateLayout(for: item, exercise: exercise, entry: entry),
            tempo: placement == .current ? tempoReadout(item: item, exercise: exercise) : nil,
            timed: nil,
            metrics: []
        )
        if let unit = targets.primaryLoadField(for: item, exercise: exercise)?.unit { row.barbellUnit = unit }
        return row
    }

    /// The current per-side stopwatch hold's side and times; `nil` for
    /// every other row.
    private func sidedStopwatch(
        item: PlannedItem,
        exercise: Exercise?,
        entry: EntryState,
        placement: RowPlacement
    ) -> ExerciseRowModel.SidedStopwatchReadout? {
        guard placement == .current, entry.status != .confirmed, isStopwatchItem(item),
              exercise?.sides.isPerSide == true else { return nil }
        let leftDone = entry.leftEffort != nil && entry.rightEffort == nil
        return .init(
            side: leftDone ? .right : .left,
            runningSeconds: stopwatchElapsedSeconds(for: item.id),
            leftSeconds: leftDone ? entry.leftEffort.map { Int($0) } : nil
        )
    }

    private func loadPills(
        for item: PlannedItem,
        exercise: Exercise?,
        entry: EntryState,
        suggestedTarget: SlotTarget? = nil
    ) -> [ExerciseRowModel.PillModel] {
        let fields = targets.loadFields(for: item, exercise: exercise)
        if targets.isRelativeStrengthExercise(item: item, exercise: exercise) {
            let assistance = entry.loads[LoggedSetField.assistanceLoadID] ?? 0
            let added = entry.loads[LoggedSetField.totalLoadID] ?? 0
            let hasExplicitLoad = entry.loads[LoggedSetField.assistanceLoadID] != nil
                || entry.loads[LoggedSetField.totalLoadID] != nil
            if assistance > 0 {
                return [ExerciseRowModel.PillModel(
                    id: LoggedSetField.assistanceLoadID,
                    label: "load",
                    value: "assist \(Format.weight(assistance)) \(WeightUnit.current.label)",
                    isPlaceholder: false
                )]
            }
            if added > 0 {
                return [ExerciseRowModel.PillModel(
                    id: LoggedSetField.totalLoadID,
                    label: "load",
                    value: "added \(Format.weight(added)) \(WeightUnit.current.label)",
                    isPlaceholder: false
                )]
            }
            if !hasExplicitLoad,
               suggestedTarget?.loadFieldID == LoggedSetField.assistanceLoadID,
               let load = suggestedTarget?.loadValue {
                return [ExerciseRowModel.PillModel(
                    id: LoggedSetField.assistanceLoadID,
                    label: "load",
                    value: "assist \(Format.weight(load)) \(WeightUnit.current.label)",
                    isPlaceholder: false
                )]
            }
            if !hasExplicitLoad,
               suggestedTarget?.loadFieldID == LoggedSetField.totalLoadID,
               let load = suggestedTarget?.loadValue {
                return [ExerciseRowModel.PillModel(
                    id: LoggedSetField.totalLoadID,
                    label: "load",
                    value: "added \(Format.weight(load)) \(WeightUnit.current.label)",
                    isPlaceholder: false
                )]
            }
            // Nothing typed and nothing recommended (first time, or back
            // after a long layoff): shown as open, not as a target.
            if !hasExplicitLoad, suggestedTarget == nil {
                return [ExerciseRowModel.PillModel(
                    id: LoggedSetField.assistanceLoadID,
                    label: "",
                    value: "Bodyweight",
                    isPlaceholder: true
                )]
            }
            return [ExerciseRowModel.PillModel(
                id: "bodyweight",
                label: "",
                value: "Bodyweight",
                isPlaceholder: false
            )]
        }
        let targetLoadFieldID = suggestedTarget?.loadFieldID
            ?? targets.primaryLoadField(for: item, exercise: exercise)?.id
        var pills: [ExerciseRowModel.PillModel] = []
        for field in fields {
            let enteredValue = entry.loads[field.id] ?? 0
            let suggestedValue = entry.loads[field.id] == nil && field.id == targetLoadFieldID
                ? suggestedTarget?.loadValue
                : nil
            if field.isOptional, enteredValue <= 0, (suggestedValue ?? 0) <= 0 {
                let isWeight = field.id == LoggedSetField.totalLoadID
                let isBodyweight = exercise?.movesBodyweight == true
                    || exercise?.equipment.contains(.bodyweight) == true
                pills.append(ExerciseRowModel.PillModel(
                    id: field.id,
                    label: isWeight ? "" : field.label,
                    value: isWeight ? (isBodyweight ? "Bodyweight" : "No weight") : "none",
                    isPlaceholder: false
                ))
                continue
            }
            let saysEach = exercise?.logsOneOfTwoDumbbells == true && (enteredValue > 0 || suggestedValue != nil)
            pills.append(ExerciseRowModel.PillModel(
                id: field.id,
                // "40 lb each" says it.
                label: saysEach ? "" : field.label,
                value: enteredValue > 0
                    ? "\(Format.weight(enteredValue)) \(field.unit.label(for: exercise))"
                    : suggestedValue.map { "\(Format.weight($0)) \(field.unit.label(for: exercise))" } ?? "—",
                isPlaceholder: enteredValue <= 0 && suggestedValue == nil
            ))
        }
        return pills
    }

    private func barbellPlateLayout(
        for item: PlannedItem,
        exercise: Exercise?,
        entry: EntryState
    ) -> BarbellPlateLayout? {
        guard exercise?.equipment.contains(.barbell) == true,
              let primary = targets.primaryLoadField(for: item, exercise: exercise),
              primary.id == LoggedSetField.totalLoadID else { return nil }
        let enteredLoad = entry.loads[primary.id] ?? 0
        let displayedLoad = enteredLoad > 0
            ? enteredLoad
            : (targets.target(for: item, exercise: exercise).loadValue ?? 0)
        guard let bar = targets.gym().barInventory(for: exercise?.id ?? "", unit: primary.unit) else { return nil }
        let canonical = BarbellPlateLayout(totalWeight: displayedLoad, barWeight: bar.barWeight, availablePlates: bar.plates, counts: bar.counts)
        guard let retained = retainedBarbellPlateLayout(
            before: item,
            fieldID: primary.id,
            targetWeight: displayedLoad,
            bar: bar
        ) else { return canonical }
        return retained
    }

    /// Replays only confirmed loads from earlier rounds in this slot, so
    /// the next plate guide reflects what is actually still on the bar.
    /// Planned targets never enter this chain: a schedule is not proof a
    /// set happened or that its plates were loaded.
    private func retainedBarbellPlateLayout(
        before item: PlannedItem,
        fieldID: String,
        targetWeight: Double,
        bar: BarbellPlateLayout.Inventory
    ) -> BarbellPlateLayout? {
        guard let state,
              let itemIndex = state.plan.items.firstIndex(where: { $0.id == item.id }) else { return nil }
        var loadedLayout: BarbellPlateLayout?

        for prior in state.plan.items[..<itemIndex] where
            prior.role == .work && prior.slotID == item.slotID && prior.exerciseID == item.exerciseID {
            let priorEntry = state[entry: prior.id]
            guard priorEntry.status == .confirmed,
                  let priorWeight = priorEntry.loads[fieldID],
                  priorWeight > 0 else { continue }
            let canonical = BarbellPlateLayout(totalWeight: priorWeight, barWeight: bar.barWeight, availablePlates: bar.plates, counts: bar.counts)
            if let existingLayout = loadedLayout,
               let additive = BarbellPlateLayout(
                   totalWeight: priorWeight,
                   barWeight: bar.barWeight,
                   retaining: existingLayout.platesPerSide,
                   availablePlates: bar.plates,
                   counts: bar.counts
               ) {
                loadedLayout = additive
            } else {
                loadedLayout = canonical
            }
        }

        guard let loadedLayout else { return nil }
        return BarbellPlateLayout(
            totalWeight: targetWeight,
            barWeight: bar.barWeight,
            retaining: loadedLayout.platesPerSide,
            availablePlates: bar.plates,
            counts: bar.counts
        )
    }

    private func barbellPlateLayout(for set: LoggedSet, exercise: Exercise?) -> BarbellPlateLayout? {
        guard exercise?.equipment.contains(.barbell) == true,
              let bar = targets.gym().barInventory(for: set.exerciseID, unit: .current) else { return nil }
        return BarbellPlateLayout(
            totalWeight: set.totalLoad(in: .current),
            barWeight: bar.barWeight,
            availablePlates: bar.plates,
            counts: bar.counts
        )
    }

    /// A finished strength row's pills, read from the persisted set so an
    /// edit made after the round closed shows immediately.
    private func loggedStationPills(from set: LoggedSet) -> [ExerciseRowModel.PillModel] {
        set.displayPills(unit: .current)
    }

    private func tempoReadout(item: PlannedItem, exercise: Exercise?) -> ExerciseRowModel.TempoReadout? {
        guard let tempo = entry(for: item.id).tempo, let exercise else { return nil }
        let completedPasses = TempoRunner.completedPasses(tempo)
        let partialFinish = tempo.mode == .paused && completedPasses > 0
            ? PartialFinishModel(
                title: "Finish · \(completedPasses) reps",
                accessibilityIdentifier: "finish-tempo-early"
            )
            : nil
        return ExerciseRowModel.TempoReadout(
            mode: tempo.mode,
            stepLabel: TempoRunner.currentStep(tempo, exercise: exercise)?.label,
            secondsRemaining: tempo.remainingInStep,
            pass: tempo.pass,
            totalPasses: tempo.totalPasses,
            progressLabel: tempoProgressLabel(tempo, exercise: exercise),
            sideLabel: tempoSideDisplayLabel(tempo, exercise: exercise),
            pendingRepCount: tempo.pendingRepCount,
            repRange: exercise.tempo?.repRange,
            partialFinish: partialFinish,
            resultPrompt: itemAwaitingResultID == item.id
                ? (exercise.tracksWeight ? "Enter weight" : "Enter result")
                : nil,
            repCountNote: tempo.mode == .awaitingRepCount
                ? suggestedTempoReps(for: item, exercise: exercise)?.note
                : nil,
            endsHoldOnTap: tempo.mode == .running && TempoRunner.isAthleteEndedHold(tempo, exercise: exercise)
        )
    }

    private func tempoProgressLabel(_ tempo: TempoState, exercise: Exercise) -> String {
        let pass = min(max(tempo.pass, 1), max(tempo.totalPasses, 1))
        guard exercise.sides.isPerSide else {
            return "Rep \(pass)/\(max(tempo.totalPasses, 1))"
        }

        let repsPerSide = max(tempo.totalPasses / 2, 1)
        if repsPerSide == 1 {
            return "1 rep per side"
        }

        let currentRep = TempoRunner.repetitionNumber(
            pass: pass,
            totalPasses: tempo.totalPasses,
            sides: exercise.sides
        )
        let ordering = exercise.sides == .alternating ? " · alternating" : ""
        return "Rep \(min(currentRep, repsPerSide))/\(repsPerSide) per side\(ordering)"
    }

    private func tempoSideDisplayLabel(_ tempo: TempoState, exercise: Exercise) -> String? {
        switch TempoRunner.sideLabel(pass: tempo.pass, totalPasses: tempo.totalPasses, sides: exercise.sides) {
        case "L": "Left"
        case "R": "Right"
        case let label?: label
        case nil: nil
        }
    }

    private func activityRow(item: PlannedItem, placement: RowPlacement) -> ExerciseRowModel {
        let exercise = exercise(for: item)
        let entry = entry(for: item.id)
        let doneSet = placement == .done ? loggedSets(for: item).first : nil
        var row = ExerciseRowModel(
            id: item.id,
            itemID: item.id,
            exerciseID: item.exerciseID,
            title: exercise?.name ?? item.exerciseName ?? "Exercise",
            variation: doneSet?.progressionOptionLabel
                ?? exercise?.progressionOption(id: entry.progressionOptionID)?.label
                ?? doneSet?.grip?.displayName
                ?? item.grip?.displayName
                ?? exercise?.roundVariation(forRound: circuitRound(of: item)),
            subtitle: exercise?.humanizedPrescriptionText,
            cue: exercise?.localizedCue(),
            placement: placement,
            status: entry.status,
            isOptional: item.optional,
            isConfirmed: entry.status == .confirmed,
            judgment: nil,
            pills: doneSet.map(loggedStationPills(from:))
                ?? loadPills(for: item, exercise: exercise, entry: entry),
            canConfirmTarget: false,
            isStopwatch: false,
            stopwatchSeconds: nil,
            editableSetID: doneSet?.id,
            swapOptions: [],
            noteEcho: doneSet?.note.flatMap { $0.isEmpty ? nil : $0 }
                ?? (entry.note.isEmpty ? nil : entry.note),
            baseline: placement == .current ? exercise.flatMap { history.baselineText(for: $0) } : nil,
            tempo: placement == .current ? tempoReadout(item: item, exercise: exercise) : nil,
            timed: nil,
            metrics: []
        )
        row.hasDetailsToLog = !targets.loadFields(for: item, exercise: exercise).isEmpty
            || exercise?.progressionOptions.isEmpty == false
            || takenMeasurement(for: exercise) != nil
        return row
    }

    private func stretchRow(item: PlannedItem, placement: RowPlacement) -> ExerciseRowModel {
        let exercise = exercise(for: item)
        let entry = entry(for: item.id)
        let doneSet = placement == .done ? loggedSets(for: item).first : nil
        return ExerciseRowModel(
            id: item.id,
            itemID: item.id,
            exerciseID: item.exerciseID,
            title: exercise?.name ?? "Rest Stretch",
            variation: doneSet?.progressionOptionLabel
                ?? exercise?.progressionOption(id: entry.progressionOptionID)?.label
                ?? doneSet?.grip?.displayName
                ?? item.grip?.displayName
                ?? exercise?.roundVariation(forRound: circuitRound(of: item)),
            subtitle: exercise?.humanizedPrescriptionText,
            cue: exercise?.localizedCue(),
            placement: placement,
            status: entry.status,
            isOptional: item.optional,
            isConfirmed: entry.status == .confirmed,
            judgment: nil,
            pills: doneSet.map(loggedStationPills(from:)) ?? [],
            canConfirmTarget: false,
            isStopwatch: false,
            stopwatchSeconds: nil,
            editableSetID: doneSet?.id,
            swapOptions: [],
            noteEcho: doneSet?.note.flatMap { $0.isEmpty ? nil : $0 }
                ?? (entry.note.isEmpty ? nil : entry.note),
            baseline: nil,
            tempo: placement == .current ? tempoReadout(item: item, exercise: exercise) : nil,
            timed: timedReadout(item: item, exercise: exercise, placement: placement),
            metrics: []
        )
    }

    private func restRow(item: PlannedItem, rowID: String, placement: RowPlacement) -> RestRowModel {
        guard case .rest(let seconds) = item.prescription else {
            return RestRowModel(id: rowID, itemID: item.id, title: "Rest", placement: placement, secondsRemaining: nil, totalSeconds: nil, tempo: nil, isStretch: false)
        }
        return RestRowModel(
            id: rowID,
            itemID: item.id,
            title: "Rest",
            placement: placement,
            secondsRemaining: placement == .current ? restSecondsRemaining : nil,
            totalSeconds: Self.uiTestClamped(seconds),
            tempo: nil,
            isStretch: false
        )
    }

    /// The timer readout a fixed-duration item shows while current — the
    /// same control for a timed exercise and a timed rest stretch. `nil`
    /// for any other prescription or any non-current row.
    private func timedReadout(item: PlannedItem, exercise: Exercise?, placement: RowPlacement) -> ExerciseRowModel.TimedReadout? {
        guard item.prescription == .timed, placement == .current else { return nil }
        let totalSeconds = Self.uiTestClamped(exercise?.durationSeconds ?? 0)
        let secondsRemaining = timedSecondsRemaining
        let servedSeconds = max(0, totalSeconds - secondsRemaining)
        let partialFinish = timedState == .paused && servedSeconds > 0 && servedSeconds < totalSeconds
            ? PartialFinishModel(
                title: "Finish · \(servedSeconds.mmss)",
                accessibilityIdentifier: "finish-timed-partial"
            )
            : nil
        return ExerciseRowModel.TimedReadout(
            mode: timedState,
            secondsRemaining: secondsRemaining,
            totalSeconds: totalSeconds,
            heartRate: currentTimedHeartRate.map { Int($0.rounded()) },
            zone: timedZoneState,
            partialFinish: partialFinish
        )
    }

    private func timedExerciseRow(item: PlannedItem, placement: RowPlacement) -> ExerciseRowModel {
        let exercise = exercise(for: item)
        let entry = entry(for: item.id)
        let timed = timedReadout(item: item, exercise: exercise, placement: placement)
        return ExerciseRowModel(
            id: item.id,
            itemID: item.id,
            exerciseID: item.exerciseID,
            title: exercise?.name ?? item.exerciseName ?? "Exercise",
            variation: nil,
            subtitle: exercise?.target?.summary,
            cue: exercise?.localizedCue(),
            placement: placement,
            status: entry.status,
            isOptional: item.optional,
            isConfirmed: entry.status == .confirmed,
            judgment: nil,
            pills: [],
            canConfirmTarget: false,
            isStopwatch: false,
            stopwatchSeconds: nil,
            editableSetID: nil,
            swapOptions: [],
            noteEcho: entry.note.isEmpty ? nil : entry.note,
            baseline: nil,
            tempo: nil,
            timed: timed,
            metrics: (exercise?.metrics ?? []).sorted { $0.displayOrder < $1.displayOrder }.map { metric in
                ExerciseRowModel.MetricDialModel(
                    metric: metric,
                    label: metric.label,
                    value: timedActuals.value(for: metric)
                )
            }
        )
    }
}
