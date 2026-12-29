import SwiftUI
import Charts
import WorkoutCore
import WorkoutFlow

// MARK: - Exercise list

/// Every exercise in the catalog, not just the ones already logged — logged
/// exercises sort to the top by recency, unlogged ones follow alphabetically
/// so the full list is always browsable, not just history.
struct ExerciseListSection: View {
    let loggedSets: [LoggedSet]
    let bodyWeightEntries: [BodyWeightEntry]

    private struct ExerciseSummary: Identifiable {
        var id: String { exerciseID }
        var exerciseID: String
        var name: String
        var category: WorkoutCategory
        var patternID: String
        var pattern: String
        var logsAsSet: Bool
        var lastDate: Date?
    }

    private var exercises: [ExerciseSummary] {
        var byExerciseID: [String: ExerciseSummary] = [:]
        for entry in Catalog.exercises {
            byExerciseID[entry.id] = ExerciseSummary(
                exerciseID: entry.id,
                name: entry.name,
                category: entry.category,
                patternID: entry.patternID,
                pattern: entry.pattern,
                logsAsSet: entry.logsAsSet,
                lastDate: nil
            )
        }
        for set in loggedSets {
            if let existing = byExerciseID[set.exerciseID], let last = existing.lastDate, last > set.date { continue }
            let existing = byExerciseID[set.exerciseID]
            byExerciseID[set.exerciseID] = ExerciseSummary(
                exerciseID: set.exerciseID,
                name: set.exerciseName,
                category: existing?.category ?? .strength,
                patternID: set.patternID,
                pattern: set.pattern,
                logsAsSet: true,
                lastDate: set.date
            )
        }
        return byExerciseID.values.sorted { lhs, rhs in
            switch (lhs.lastDate, rhs.lastDate) {
            case let (l?, r?): return l > r
            case (nil, nil):   return lhs.name < rhs.name
            case (nil, _):     return false
            case (_, nil):     return true
            }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Exercises").font(.headline)

            ForEach(exercises) { ex in
                ExerciseDetailLink(
                    exerciseID: ex.exerciseID,
                    exerciseName: ex.name,
                    pattern: ex.pattern,
                    usesLoggedSets: ex.logsAsSet
                ) {
                    HStack {
                        Chip(text: ex.category.rawValue, color: Theme.categoryColor(ex.category))
                        VStack(alignment: .leading, spacing: 2) {
                            Text(ex.name).font(.subheadline).fontWeight(.semibold).foregroundStyle(.primary)
                            Text(ex.lastDate == nil ? "\(ex.pattern) - Not logged yet" : ex.pattern)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
                    }
                    .padding(.vertical, 8)
                    .padding(.horizontal, 12)
                    .background(Theme.card)
                    .overlay { RoundedRectangle(cornerRadius: 10).stroke(Theme.edge, lineWidth: 1) }
                    .clipShape(RoundedRectangle(cornerRadius: 10))
                    .opacity(ex.lastDate == nil ? 0.6 : 1)
                }
                .buttonStyle(.plain)
            }
        }
    }
}

// MARK: - Exercise history detail

struct ExerciseHistoryView: View {
    let exerciseID: String
    let exerciseName: String
    let pattern: String
    let usesLoggedSets: Bool
    let loggedSets: [LoggedSet]
    let bodyWeightEntries: [BodyWeightEntry]
    private let unit = WeightUnit.current
    private var exercise: Exercise {
        Catalog.exercise(
            id: exerciseID,
            fallbackName: exerciseName,
            fallbackPattern: pattern,
            fallbackLogsAsSet: usesLoggedSets
        )
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                // One left-aligned title for this pushed screen (the
                // centered `navigationTitle` below stays empty so the
                // back chevron survives) and the name
                // `ExerciseInfoCard`'s own header used to repeat.
                Text(exercise.name)
                    .font(.title2)
                    .fontWeight(.bold)
                    .foregroundStyle(Theme.ink)
                ExerciseInfoCard(exercise: exercise)
                if exercise.category == .strength, exercise.logsAsSet {
                    ExerciseGoalCard(exercise: exercise, loggedSets: loggedSets)
                }
                if !personalRecords.isEmpty {
                    ExercisePersonalRecordsCard(records: personalRecords)
                }

                if exercise.logsAsSet {
                    if shouldShowLoadProgress {
                        weightChart
                    }
                    if !loadedDurationSets.isEmpty {
                        loadedDurationChart
                    }
                    if !durationSets.isEmpty {
                        holdDurationChart
                    }
                    weightHistoryList
                    if !sortedEntries.isEmpty {
                        mobilityOutcomeChart
                        mobilityDurationChart
                        mobilityRepsChart
                        mobilityHistoryList
                    }
                } else {
                    mobilityOutcomeChart
                    mobilityDurationChart
                    mobilityRepsChart
                    mobilityHistoryList
                }
            }
            .padding()
        }
        .background(Theme.bg)
        .preferredColorScheme(.dark)
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var sortedSets: [LoggedSet] { loggedSets.sorted { $0.date < $1.date } }
    private var personalRecords: ExercisePersonalRecordBook {
        ExercisePersonalRecordEngine.records(
            sets: loggedSets,
            bodyWeightEntries: bodyWeightEntries,
            unit: unit
        )
    }
    private var progressSamples: [StrengthProgressSample] {
        strengthProgressSamples(from: sortedSets, bodyWeightEntries: bodyWeightEntries)
    }
    private var loadedDurationSets: [LoggedSet] {
        sortedSets.filter(\.contributesToLoadedDurationProgress)
    }
    private var durationSets: [LoggedSet] {
        sortedSets.filter { $0.isDurationBased && $0.reps > 0 }
    }
    private var shouldShowStrengthProgressCard: Bool {
        sortedSets.isEmpty || sortedSets.contains(where: \.isRepetitionBased)
    }
    private var shouldShowLoadProgress: Bool {
        exercise.category == .strength && (!progressSamples.isEmpty || shouldShowStrengthProgressCard)
    }
    private var sortedEntries: [LoggedSet] { loggedSets.filter(\.isTempoEntry).sorted { $0.date < $1.date } }
    private var mobilityMeasurementEntries: [LoggedSet] {
        sortedEntries.filter { $0.measurementValue != nil }
    }
    private var mobilityDurationEntries: [LoggedSet] {
        sortedEntries.filter { $0.averageRecordedDuration != nil }
    }

    private var weightChart: some View {
        E1RMChart(
            title: "Estimated 1RM",
            subtitle: exercise.pattern,
            samples: progressSamples,
            emptyText: emptyStrengthProgressText,
            milestoneText: milestoneText
        )
    }

    /// "% of a bodyweight single" milestone — shown once this exercise's
    /// most recent sample is on the bodyweight-relative continuum at all
    /// (the milestone means nothing for a plain loaded lift).
    private var milestoneText: String? {
        guard let latest = progressSamples.last, let percent = latest.percentOfBodyweightSingle else { return nil }
        if percent >= 1.0 {
            return "at or past a bodyweight single (\(Int((percent * 100).rounded()))%)"
        }
        return "\(Int((percent * 100).rounded()))% of a bodyweight single"
    }

    private var emptyStrengthProgressText: String {
        if sortedSets.isEmpty {
            return "No sets logged yet."
        }
        if sortedSets.contains(where: \.requiresBodyWeightForStrengthProgress) {
            return "No e1RM points yet. Add body weight for chin-ups or dips."
        }
        return "No e1RM points yet. Add external load or use the history below for this movement."
    }

    private var loadedDurationChart: some View {
        Card(.tile) {
            VStack(alignment: .leading, spacing: 8) {
                CardHeader(title: "Load Duration", subtitle: "\(exercise.pattern) — \(unit.label)-sec")
                Chart(loadedDurationSets, id: \.id) { set in
                    LineMark(
                        x: .value("Date", set.date),
                        y: .value("\(unit.label)-sec", unit.fromKg(set.loadDurationScoreKgSeconds))
                    )
                    .interpolationMethod(.catmullRom)
                    PointMark(
                        x: .value("Date", set.date),
                        y: .value("\(unit.label)-sec", unit.fromKg(set.loadDurationScoreKgSeconds))
                    )
                }
                .chartYAxis { AxisMarks(position: .leading) }
                .frame(height: 180)
            }
        }
    }

    private var holdDurationChart: some View {
        Card(.tile) {
            VStack(alignment: .leading, spacing: 8) {
                CardHeader(title: "Hold Duration", subtitle: "\(exercise.pattern) — seconds")
                Chart(durationSets, id: \.id) { set in
                    LineMark(
                        x: .value("Date", set.date),
                        y: .value("Seconds", set.reps)
                    )
                    .interpolationMethod(.catmullRom)
                    PointMark(
                        x: .value("Date", set.date),
                        y: .value("Seconds", set.reps)
                    )
                }
                .chartYAxis { AxisMarks(position: .leading) }
                .frame(height: 160)
            }
        }
    }

    /// Same session-grouped containment as the pattern page's history
    /// (`SetHistoryCard`) — a bare per-set row reads as though
    /// every set were its own separate workout. `orphaned` sets (no
    /// round/session) still render as bare rows via `setHistoryRow`.
    private var groupedSetHistory: (groups: [LoggedSetSessionGroup], orphaned: [LoggedSet]) {
        groupLoggedSetsBySession(sortedSets)
    }

    private var groupedEntryHistory: (groups: [LoggedSetSessionGroup], orphaned: [LoggedSet]) {
        groupLoggedSetsBySession(sortedEntries)
    }

    private var weightHistoryList: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("History").font(.headline)
            if sortedSets.isEmpty {
                Text("No history logged yet.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 64, alignment: .center)
            } else {
                ForEach(groupedSetHistory.groups) { group in
                    SetHistoryCard(group: group, unit: unit)
                }
                ForEach(groupedSetHistory.orphaned, id: \.id) { set in
                    setHistoryRow(set, showsDisclosure: false)
                }
            }
        }
    }

    private var mobilityHistoryList: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("History").font(.headline)
            if sortedEntries.isEmpty {
                Text("No mobility entries logged yet.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 64, alignment: .center)
            } else {
                ForEach(groupedEntryHistory.groups) { group in
                    SetHistoryCard(group: group, unit: unit)
                }
                ForEach(groupedEntryHistory.orphaned, id: \.id) { entry in
                    mobilityHistoryRow(entry, showsDisclosure: false)
                }
            }
        }
    }

    private func setHistoryRow(_ set: LoggedSet, showsDisclosure: Bool) -> some View {
        HStack {
            Text(set.date.formatted(date: .abbreviated, time: .omitted))
                .font(.caption)
                .foregroundStyle(.secondary)
            Spacer()
            VStack(alignment: .trailing, spacing: 2) {
                Text(set.displayResultText(unit: unit, decimals: 0))
                    .font(.subheadline)
                    .fontWeight(.semibold)
                    .foregroundStyle(.primary)
                    .monospacedDigit()
                if let split = set.splitLoadDisplay() {
                    Text(split)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            if showsDisclosure {
                Image(systemName: "chevron.right")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
        }
        .padding(.vertical, 8)
        .padding(.horizontal, 12)
        .background(Theme.card)
        .overlay { RoundedRectangle(cornerRadius: 10).stroke(Theme.edge, lineWidth: 1) }
        .clipShape(RoundedRectangle(cornerRadius: 10))
    }

    private func mobilityHistoryRow(_ entry: LoggedSet, showsDisclosure: Bool) -> some View {
        HStack(alignment: .top, spacing: 8) {
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    HStack(spacing: 6) {
                        Text(entry.date.formatted(date: .abbreviated, time: .omitted))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        if let sideChip = entry.techniqueSideChip {
                            Chip(text: sideChip, color: Theme.mobility)
                        }
                    }
                    Spacer()
                    Text(entry.displayResultText(unit: unit, decimals: 0))
                        .font(.subheadline)
                        .fontWeight(.semibold)
                        .foregroundStyle(.primary)
                        .monospacedDigit()
                }
                TechniquePassDetails(pass: entry)
                if let note = entry.note, !note.isEmpty {
                    Text("“\(note)”")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .italic()
                }
            }
            if showsDisclosure {
                Image(systemName: "chevron.right")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .padding(.top, 4)
            }
        }
        .padding(.vertical, 8)
        .padding(.horizontal, 12)
        .background(Theme.card)
        .overlay { RoundedRectangle(cornerRadius: 10).stroke(Theme.edge, lineWidth: 1) }
        .clipShape(RoundedRectangle(cornerRadius: 10))
    }

    @ViewBuilder
    private var mobilityOutcomeChart: some View {
        if let first = mobilityMeasurementEntries.first,
           let label = first.measurementLabel,
           let unit = first.measurementUnit {
            Card(.tile) {
                VStack(alignment: .leading, spacing: 8) {
                    CardHeader(title: label, subtitle: "\(exercise.pattern) — \(unit)")
                    Chart(mobilityMeasurementEntries, id: \.id) { entry in
                        if let value = entry.measurementValue {
                            LineMark(
                                x: .value("Date", entry.date),
                                y: .value(label, value)
                            )
                            .foregroundStyle(by: .value("Side", entry.sideLabel))
                            .interpolationMethod(.catmullRom)
                            PointMark(
                                x: .value("Date", entry.date),
                                y: .value(label, value)
                            )
                            .foregroundStyle(by: .value("Side", entry.sideLabel))
                        }
                    }
                    .chartYAxis { AxisMarks(position: .leading) }
                    .frame(height: 180)
                }
            }
        }
    }

    @ViewBuilder
    private var mobilityDurationChart: some View {
        if !mobilityDurationEntries.isEmpty {
            Card(.tile) {
                VStack(alignment: .leading, spacing: 8) {
                    CardHeader(title: "Recorded Holds", subtitle: "\(exercise.pattern) — average adjustable phase seconds")
                    Chart(mobilityDurationEntries, id: \.id) { entry in
                        if let duration = entry.averageRecordedDuration {
                            LineMark(
                                x: .value("Date", entry.date),
                                y: .value("Seconds", duration)
                            )
                            .foregroundStyle(by: .value("Side", entry.sideLabel))
                            .interpolationMethod(.catmullRom)
                            PointMark(
                                x: .value("Date", entry.date),
                                y: .value("Seconds", duration)
                            )
                            .foregroundStyle(by: .value("Side", entry.sideLabel))
                        }
                    }
                    .chartYAxis { AxisMarks(position: .leading) }
                    .frame(height: 180)
                }
            }
        }
    }

    private var mobilityRepsChart: some View {
        Card(.tile) {
            VStack(alignment: .leading, spacing: 8) {
                CardHeader(title: "Reps Completed", subtitle: exercise.pattern)
                if sortedEntries.isEmpty {
                    Text("No sets logged yet.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    Chart(sortedEntries, id: \.id) { entry in
                        BarMark(
                            x: .value("Date", entry.date, unit: .day),
                            y: .value("Reps", Int(entry.reps))
                        )
                        .foregroundStyle(by: .value("Side", entry.sideLabel))
                    }
                    .chartYAxis { AxisMarks(position: .leading) }
                    .frame(height: 160)
                }
            }
        }
    }

}

#Preview {
    @Previewable @State var tab = AppTab.progress
    ProgressView(selectedTab: $tab)
        .modelContainer(makePreviewContainer())
}
