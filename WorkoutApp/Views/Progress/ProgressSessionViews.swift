import SwiftUI
import SwiftData
import Charts
import WorkoutCore
import WorkoutFlow

// MARK: - Workout detail

private struct CompletedSetEditTarget: Identifiable {
    let setIDs: [String]

    var id: String { Self.encoded(setIDs: setIDs) }

    init(encodedSetIDs: String) {
        self.setIDs = encodedSetIDs
            .split(separator: "|", omittingEmptySubsequences: true)
            .map(String.init)
    }

    static func encoded(setIDs: [String]) -> String {
        setIDs.joined(separator: "|")
    }
}

struct WorkoutSessionDetailView: View {
    @Bindable var session: WorkoutSession
    var knownLoggedSets: [LoggedSet] = []
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.navigate) private var navigate
    @State private var showingMetadataEditor = false
    @State private var showingDeleteConfirm = false
    @State private var deleteError: String?
    @State private var editingSetTarget: CompletedSetEditTarget?
    @State private var isEditingRows = false
    private let unit = WeightUnit.current

    private var sortedTimings: [WorkoutActivityTiming] {
        session.activityTimings.sorted { $0.activityIndex < $1.activityIndex }
    }

    private var completedLoggedSets: [LoggedSet] {
        knownLoggedSets.filter { $0.round?.session?.id == session.id }
    }

    private var completedRows: [SessionRow] {
        completedTimedRows + completedSetRows
    }

    private var completedSetRows: [SessionRow] {
        let grouped = Dictionary(grouping: completedLoggedSets) { set in
            set.round?.roundNumber ?? Int.max
        }
        return grouped.keys.sorted().flatMap { roundNumber in
            completedRows(roundNumber: roundNumber, sets: grouped[roundNumber] ?? [])
        }
    }

    private var completedTimedRows: [SessionRow] {
        let timings = sortedTimings.filter { $0.kind == .timed }
        guard !timings.isEmpty else { return [] }
        let header = SessionRow.header(HeaderRowModel(
            id: "completed-header-timed-\(session.id)",
            title: "Timed Blocks",
            detail: timings.reduce(0) { $0 + $1.durationSeconds }.durationText,
            placement: .done
        ))
        return [header] + timings.map { .exercise(completedTimedExerciseRow(for: $0)) }
    }

    private var sessionNote: String? {
        guard let note = session.note?.trimmingCharacters(in: .whitespacesAndNewlines), !note.isEmpty else {
            return nil
        }
        return note
    }

    private var completedExerciseCount: Int {
        Set(completedLoggedSets.map(\.exerciseID)).count
    }

    private var progressComparisons: [CompletedExerciseProgress] {
        let sessionID = session.id
        let descriptor = FetchDescriptor<SessionTargetSnapshot>(
            predicate: #Predicate { $0.sessionID == sessionID }
        )
        return CompletedWorkoutProgressEngine.comparisons(
            session: session,
            targetSnapshots: (try? modelContext.fetch(descriptor)) ?? [],
            context: modelContext
        )
    }

    private var workoutWins: CompletedWorkoutWins? {
        let sessionID = session.id
        let descriptor = FetchDescriptor<SessionTargetSnapshot>(
            predicate: #Predicate { $0.sessionID == sessionID }
        )
        let snapshots = (try? modelContext.fetch(descriptor)) ?? []
        return TrainingAchievementEngine.completedWins(
            session: session,
            targetSnapshots: snapshots,
            comparisons: progressComparisons,
            context: modelContext
        )
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                if session.isComplete {
                    WorkoutCompletionHero(
                        eyebrow: session.workoutName.uppercased(),
                        title: "Complete",
                        durationSeconds: session.durationSeconds,
                        roundCount: session.rounds.count,
                        setCount: completedLoggedSets.count,
                        exerciseCount: completedExerciseCount,
                        date: session.date
                    )
                } else {
                    ScreenHeader(title: session.workoutName)
                }
                if session.isComplete, let workoutWins, !workoutWins.isEmpty {
                    WorkoutWinsCard(wins: workoutWins)
                }
                summaryCard
                if !session.cardioLogs.isEmpty {
                    cardioLogsSection
                }
                if !progressComparisons.isEmpty {
                    WorkoutProgressCard(comparisons: progressComparisons)
                }
                if !session.heartRateSamples.isEmpty {
                    heartRateCard
                }
                if !completedRows.isEmpty {
                    completedRowsSection
                }
            }
            .padding()
        }
        .background(Theme.bg)
        .preferredColorScheme(.dark)
        .navigationTitle("")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button(isEditingRows ? "Done" : "Edit") {
                    withAnimation(reduceMotion ? nil : AppMotion.animation(.stateChange)) {
                        isEditingRows.toggle()
                    }
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button {
                        showingMetadataEditor = true
                    } label: {
                        Label("Edit Details", systemImage: "pencil")
                    }
                    Button(role: .destructive) {
                        showingDeleteConfirm = true
                    } label: {
                        Label("Delete Workout", systemImage: "trash")
                    }
                } label: {
                    Label("Actions", systemImage: "ellipsis.circle")
                }
            }
        }
        .sheet(isPresented: $showingMetadataEditor) {
            RecordMetadataEditor(session: session)
                .presentationDragIndicator(.visible)
        }
        .sheet(item: $editingSetTarget) { target in
            let sets = target.setIDs.compactMap { setID in
                completedLoggedSets.first { $0.id == setID }
            }
            if let set = sets.first {
                LoggedSetEditSheet(set: set, linkedSets: Array(sets.dropFirst()))
                    .presentationDetents([.large])
                    .presentationDragIndicator(.visible)
            }
        }
        .confirmationDialog(
            "Delete this workout?",
            isPresented: $showingDeleteConfirm,
            titleVisibility: .visible
        ) {
            Button("Delete Workout", role: .destructive, action: deleteWorkout)
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This permanently deletes the workout, timing, sets, mobility entries, and linked cardio logs.")
        }
        .alert(
            "Could Not Delete Workout",
            isPresented: Binding(
                get: { deleteError != nil },
                set: { if !$0 { deleteError = nil } }
            )
        ) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(deleteError ?? "")
        }
    }

    private var cardioLogsSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            CardHeader(title: "Cardio", subtitle: "Tap to add distance or edit metrics")
            ForEach(session.cardioLogs.sorted { $0.date < $1.date }, id: \.id) { log in
                Button {
                    navigate(.cardioSessionLogDetail(logID: log.id))
                } label: {
                    CardioSessionDetailCard(log: log, showsDisclosure: true)
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var completedRowsSection: some View {
        LazyVStack(alignment: .leading, spacing: 8) {
            ForEach(completedRows) { row in
                rowView(row)
            }
        }
    }

    @ViewBuilder
    private func rowView(_ row: SessionRow) -> some View {
        switch row {
        case .header(let model):
            RailHeaderRow(model: model)
        case .exercise(let model):
            ExerciseRowView(
                model: model,
                isReadOnly: !isEditingRows,
                onConfirm: {},
                onUnconfirm: {},
                onOpenSheet: {},
                onStopwatch: {},
                onSwap: { _ in },
                onTempoToggle: {},
                onComplete: {},
                onSkip: {},
                onAdjustReps: { _ in },
                onFinishPartialTimed: {},
                onAdjustMetric: { _, _ in },
                onEdit: {
                    if isEditingRows, let editableSetID = model.editableSetID {
                        editingSetTarget = CompletedSetEditTarget(encodedSetIDs: editableSetID)
                    }
                }
            )
        case .rest(let model):
            RestRowView(model: model, onToggle: {}, onSkip: {})
        }
    }

    private func completedRows(roundNumber: Int, sets: [LoggedSet]) -> [SessionRow] {
        let sets = sets.sorted { $0.date < $1.date }
        guard !sets.isEmpty else { return [] }

        let header = SessionRow.header(HeaderRowModel(
            id: "completed-header-\(session.id)-\(roundNumber)",
            title: completedRoundTitle(roundNumber),
            detail: completedRoundDuration(roundNumber).flatMap { $0 > 0 ? $0.durationText : nil },
            placement: .done
        ))
        return [header] + completedDisplayGroups(from: sets).map { .exercise(completedExerciseRow(for: $0)) }
    }

    private func completedRoundTitle(_ roundNumber: Int) -> String {
        switch roundNumber {
        case Int.max: "Logged Work"
        default: "Round \(roundNumber)"
        }
    }

    private func completedRoundDuration(_ roundNumber: Int) -> Int? {
        session.rounds.first { $0.roundNumber == roundNumber }?.durationSeconds
    }

    private func completedDisplayGroups(from sets: [LoggedSet]) -> [[LoggedSet]] {
        sets.reduce(into: []) { groups, set in
            guard let lastIndex = groups.indices.last,
                  canCollapseTempoSet(set, into: groups[lastIndex]) else {
                groups.append([set])
                return
            }
            groups[lastIndex].append(set)
        }
    }

    private func canCollapseTempoSet(_ set: LoggedSet, into group: [LoggedSet]) -> Bool {
        guard set.isTempoEntry,
              let side = set.side,
              let first = group.first,
              first.isTempoEntry,
              first.exerciseID == set.exerciseID,
              group.allSatisfy({ $0.isTempoEntry && $0.exerciseID == first.exerciseID }),
              !group.contains(where: { $0.side == side }) else {
            return false
        }
        return normalized(set.note) == normalized(first.note)
            && completedTechniqueSubtitle(for: set) == completedTechniqueSubtitle(for: first)
    }

    private func completedExerciseRow(for sets: [LoggedSet]) -> ExerciseRowModel {
        let set = sets[0]
        let setIDs = sets.map(\.id)
        return ExerciseRowModel(
            id: "completed-set-\(setIDs.joined(separator: "-"))",
            itemID: setIDs.joined(separator: "|"),
            exerciseID: set.exerciseID,
            title: set.exerciseName,
            variation: set.isTempoEntry ? completedTechniqueVariation(for: sets) : nil,
            subtitle: set.isTempoEntry ? completedTechniqueSubtitle(for: set) : nil,
            cue: nil,
            placement: .done,
            status: .confirmed,
            isOptional: false,
            isConfirmed: true,
            judgment: nil,
            pills: set.isTempoEntry ? [] : completedPills(for: set),
            canConfirmTarget: false,
            isStopwatch: false,
            stopwatchSeconds: nil,
            editableSetID: CompletedSetEditTarget.encoded(setIDs: setIDs),
            swapOptions: [],
            noteEcho: normalized(set.note),
            baseline: nil,
            tempo: nil,
            timed: nil,
            metrics: []
        )
    }

    private func completedTechniqueVariation(for sets: [LoggedSet]) -> String? {
        let sides = sets.compactMap(\.side)
        guard !sides.isEmpty else { return nil }
        return ExerciseSide.allCases
            .filter { side in sides.contains(side) }
            .map(\.label)
            .joined(separator: "/")
    }

    private func completedTimedExerciseRow(for timing: WorkoutActivityTiming) -> ExerciseRowModel {
        let reading = completedReading(for: timing)
        return ExerciseRowModel(
            id: "completed-timed-\(timing.id)",
            itemID: timing.id,
            exerciseID: reading?.phaseID ?? exerciseID(forCompletedTiming: timing),
            title: reading?.phaseName ?? timing.label,
            variation: nil,
            subtitle: completedTimedSubtitle(for: timing),
            cue: nil,
            placement: .done,
            status: timing.skipped ? .skipped : .confirmed,
            isOptional: false,
            isConfirmed: !timing.skipped,
            judgment: nil,
            pills: completedTimedPills(for: timing, reading: reading),
            canConfirmTarget: false,
            isStopwatch: false,
            stopwatchSeconds: nil,
            editableSetID: nil,
            swapOptions: [],
            noteEcho: nil,
            baseline: nil,
            tempo: nil,
            timed: nil,
            metrics: []
        )
    }

    private func completedReading(for timing: WorkoutActivityTiming) -> CardioMetricReading? {
        session.cardioLogs
            .flatMap(\.readings)
            .first { $0.phaseName == timing.label }
    }

    private func exerciseID(forCompletedTiming timing: WorkoutActivityTiming) -> String? {
        session.plan?.items.first { item in
            guard case .timed = item.prescription else { return false }
            return item.exerciseName == timing.label
        }?.exerciseID
    }

    private func completedTimedSubtitle(for timing: WorkoutActivityTiming) -> String {
        var parts = ["Timed", timing.durationSeconds.durationText]
        if let scheduled = timing.scheduledDurationSeconds, scheduled > 0, scheduled != timing.durationSeconds {
            parts.append("planned \(scheduled.durationText)")
        }
        if timing.skipped {
            parts.append("skipped")
        }
        return parts.joined(separator: " · ")
    }

    private func completedTimedPills(
        for timing: WorkoutActivityTiming,
        reading: CardioMetricReading?
    ) -> [ExerciseRowModel.PillModel] {
        var pills = [
            ExerciseRowModel.PillModel(
                id: "duration",
                label: "time",
                value: timing.durationSeconds.durationText,
                isPlaceholder: timing.durationSeconds <= 0
            ),
        ]
        if let heartRate = reading?.heartRate {
            pills.append(ExerciseRowModel.PillModel(
                id: "heart-rate",
                label: "bpm",
                value: Format.compact(heartRate),
                isPlaceholder: false
            ))
        }
        if let reading {
            pills.append(contentsOf: [
                ExerciseRowModel.PillModel(
                    id: "cadence",
                    label: ExerciseMetric.cadence.label,
                    value: "\(reading.cadence)",
                    isPlaceholder: reading.cadence <= 0
                ),
                ExerciseRowModel.PillModel(
                    id: "wattage",
                    label: ExerciseMetric.wattage.label,
                    value: "\(reading.wattage)",
                    isPlaceholder: reading.wattage <= 0
                ),
                ExerciseRowModel.PillModel(
                    id: "resistance",
                    label: ExerciseMetric.resistance.label,
                    value: "\(reading.resistance)",
                    isPlaceholder: reading.resistance <= 0
                ),
            ])
        }
        return pills
    }

    private func completedPills(for set: LoggedSet) -> [ExerciseRowModel.PillModel] {
        set.displayPills(unit: unit, decimals: 0)
    }

    private func completedTechniqueSubtitle(for set: LoggedSet) -> String {
        var parts = [set.displayResultText(unit: unit, decimals: 0)]
        parts.append(contentsOf: set.techniqueDetailTexts)
        return parts.joined(separator: " · ")
    }

    private func normalized(_ text: String?) -> String? {
        guard let trimmed = text?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
            return nil
        }
        return trimmed
    }

    private var summaryCard: some View {
        Card(.tile) {
            VStack(alignment: .leading, spacing: 12) {
                CardHeader(
                    title: session.isComplete ? "Complete" : "In Progress",
                    subtitle: session.date.formatted(date: .abbreviated, time: .shortened)
                )
                let hardSetCount = completedLoggedSets.filter(\.contributesToHardSetVolume).count
                let mobilityExerciseCount = completedLoggedSets.filter(\.isTempoEntry).count
                let totalSets = completedLoggedSets.count
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], alignment: .leading, spacing: 12) {
                    MetricCell(label: "Duration", value: session.durationSeconds.durationText)
                    if hardSetCount > 0 {
                        MetricCell(label: "Work Sets", value: "\(hardSetCount)")
                    }
                    if mobilityExerciseCount > 0 {
                        MetricCell(label: "Mobility", value: "\(mobilityExerciseCount)")
                    }
                    if hardSetCount == 0, mobilityExerciseCount == 0, totalSets > 0 {
                        MetricCell(label: "Logged Sets", value: "\(totalSets)")
                    }
                    MetricCell(label: "Steps", value: "\(sortedTimings.count)")
                    if let averageHeartRate = session.averageHeartRate {
                        MetricCell(label: "Avg HR", value: "\(averageHeartRate.formatted(.number.precision(.fractionLength(0...1)))) bpm")
                    }
                    if let peakHeartRate = session.peakHeartRate {
                        MetricCell(label: "Peak HR", value: "\(peakHeartRate.formatted(.number.precision(.fractionLength(0...0)))) bpm")
                    }
                }
                if let sessionNote {
                    Divider()
                    Text(sessionNote)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private var heartRateCard: some View {
        let samples = session.heartRateSamples.sorted { $0.elapsedSeconds < $1.elapsedSeconds }
        return Card(.tile) {
            VStack(alignment: .leading, spacing: 10) {
                CardHeader(title: "Heart Rate", subtitle: "Whole workout")
                Chart(Array(samples.enumerated()), id: \.offset) { indexedSample in
                    let sample = indexedSample.element
                    LineMark(
                        x: .value("Minute", Double(sample.elapsedSeconds) / 60),
                        y: .value("BPM", sample.bpm)
                    )
                    .interpolationMethod(.catmullRom)
                    .foregroundStyle(Theme.cardio)
                }
                .chartYAxis { AxisMarks(position: .leading) }
                .frame(height: 150)
                .accessibilityLabel("Heart rate throughout workout")
            }
        }
    }

    private func deleteWorkout() {
        modelContext.delete(session)
        do {
            try modelContext.save()
            dismiss()
        } catch {
            modelContext.rollback()
            deleteError = error.localizedDescription
        }
    }
}
