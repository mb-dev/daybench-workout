import SwiftUI
import Charts
import WorkoutCore
import WorkoutFlow

struct PatternStrengthChart: View {
    let loggedSets: [LoggedSet]
    let bodyWeightEntries: [BodyWeightEntry]
    let waveExerciseIDs: Set<String>
    private let unit = WeightUnit.current

    private struct WeeklyPoint: Identifiable {
        var id: String { "\(weekStart.timeIntervalSince1970)-\(patternID)" }
        var weekStart: Date
        var estimated1RM: Double
        var patternID: String
        var pattern: String
    }

    private struct WeekPatternKey: Hashable { var week: Date; var patternID: String }

    private var points: [WeeklyPoint] {
        let samples = currentWaveStrengthTracks(
            loggedSets: loggedSets,
            bodyWeightEntries: bodyWeightEntries,
            waveExerciseIDs: waveExerciseIDs
        ).flatMap(\.samples)
        let grouped = Dictionary(grouping: samples) {
            WeekPatternKey(week: $0.set.date.mondayWeekStart(), patternID: $0.set.patternID)
        }
        return grouped.compactMap { key, samples in
            guard let maxE1RM = samples.map(\.estimated1RM).max() else { return nil }
            let latestPatternName = samples.max(by: { $0.set.date < $1.set.date })?.set.pattern ?? key.patternID
            return WeeklyPoint(weekStart: key.week, estimated1RM: maxE1RM, patternID: key.patternID, pattern: latestPatternName)
        }
    }

    var body: some View {
        Card(.tile) {
            VStack(alignment: .leading, spacing: 8) {
                CardHeader(
                    title: "Pattern Strength",
                    subtitle: "Current-wave exercises · each tracked against itself"
                )

                if points.isEmpty {
                    Text("Log a loaded lift, or add body weight for chin-up/dip scoring.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, minHeight: 180, alignment: .center)
                } else {
                    Chart(points) { entry in
                        LineMark(
                            x: .value("Date", entry.weekStart, unit: .weekOfYear),
                            y: .value("e1RM (\(unit.label))", unit.fromKg(entry.estimated1RM))
                        )
                        .foregroundStyle(by: .value("Pattern", entry.pattern))
                        .lineStyle(StrokeStyle(lineWidth: 2))
                        .interpolationMethod(.catmullRom)

                        PointMark(
                            x: .value("Date", entry.weekStart, unit: .weekOfYear),
                            y: .value("e1RM (\(unit.label))", unit.fromKg(entry.estimated1RM))
                        )
                        .foregroundStyle(by: .value("Pattern", entry.pattern))
                        .symbolSize(25)
                    }
                    .chartLegend(position: .bottom, alignment: .leading)
                    .chartYAxis { AxisMarks(position: .leading) }
                    .chartXAxis {
                        AxisMarks(values: .stride(by: .month)) { _ in
                            AxisGridLine()
                            AxisTick()
                            AxisValueLabel(format: .dateTime.month(.abbreviated))
                        }
                    }
                    .frame(height: 220)
                }
            }
        }
    }
}

struct PatternBreakdown: View {
    let loggedSets: [LoggedSet]
    let bodyWeightEntries: [BodyWeightEntry]
    let waveExerciseIDs: Set<String>
    private let unit = WeightUnit.current

    @Environment(\.navigate) private var navigate

    private var summaries: [PatternStrengthSummary] {
        currentWaveStrengthSummaries(
            loggedSets: loggedSets,
            bodyWeightEntries: bodyWeightEntries,
            waveExerciseIDs: waveExerciseIDs
        )
            .sorted { $0.pattern < $1.pattern }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("By Pattern").font(.headline)

            if summaries.isEmpty {
                Text("Log work, assisted, or failure sets to see pattern progress here.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(summaries) { s in
                    Button {
                        navigate(.patternDetail(patternID: s.patternID, pattern: s.pattern))
                    } label: {
                        patternRow(s)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func patternRow(_ summary: PatternStrengthSummary) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(summary.pattern).font(.subheadline).fontWeight(.semibold)
                Text(summary.latestExercise).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 2) {
                if let e1rm = summary.e1rm {
                    Text(unit.format(e1rm, decimals: 0)).font(.subheadline).fontWeight(.bold).monospacedDigit()
                    if summary.usesBodyWeight {
                        Text("relative e1RM")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    } else {
                        Text("e1RM")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    if let trend = summary.trend {
                        Text("\(trend >= 0 ? "+" : "")\(unit.format(trend, decimals: 0))")
                            .font(.caption)
                            .foregroundStyle(trend >= 0 ? .green : .red)
                    }
                } else if let loadDurationScoreKgSeconds = summary.loadDurationScoreKgSeconds {
                    Text(loadDurationDisplay(loadDurationScoreKgSeconds)).font(.subheadline).fontWeight(.bold).monospacedDigit()
                    Text("load x duration")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                } else if let durationSeconds = summary.durationSeconds {
                    Text("\(durationSeconds) sec")
                        .font(.subheadline)
                        .fontWeight(.bold)
                        .monospacedDigit()
                    Text("duration")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                } else {
                    Text("\(summary.setCount) set\(summary.setCount == 1 ? "" : "s")")
                        .font(.subheadline)
                        .fontWeight(.bold)
                        .monospacedDigit()
                }
            }
            Image(systemName: "chevron.right")
                .font(.caption2)
                .foregroundStyle(.tertiary)
        }
        .padding(.vertical, 8)
        .padding(.horizontal, 12)
        .background(Theme.card)
        .overlay { RoundedRectangle(cornerRadius: 10).stroke(Theme.edge, lineWidth: 1) }
        .clipShape(RoundedRectangle(cornerRadius: 10))
    }

    private func loadDurationDisplay(_ scoreKgSeconds: Double) -> String {
        "\(unit.format(scoreKgSeconds, decimals: 0))-sec"
    }
}

struct PatternDetailView: View {
    let patternID: String
    let pattern: String
    let loggedSets: [LoggedSet]
    let bodyWeightEntries: [BodyWeightEntry]
    let waveExerciseIDs: Set<String>
    private let unit = WeightUnit.current

    struct ExerciseSummary: Identifiable {
        var id: String { exerciseID }
        var exerciseID: String
        var exerciseName: String
        var latestSet: LoggedSet
        var bestSet: LoggedSet
        var bestEstimate: Double?
        var bestUsesBodyWeight: Bool
        var bestLoadDurationScoreKgSeconds: Double?
        var bestDurationSeconds: Int?
        var setCount: Int
    }

    private var sortedSets: [LoggedSet] {
        loggedSets.sorted { $0.date < $1.date }
    }

    private var currentWaveTrack: CurrentWaveStrengthTrack? {
        currentWaveStrengthTracks(
            loggedSets: loggedSets,
            bodyWeightEntries: bodyWeightEntries,
            waveExerciseIDs: waveExerciseIDs
        ).first { $0.patternID == patternID }
    }

    private var progressSamples: [StrengthProgressSample] {
        currentWaveTrack?.samples.sorted { $0.set.date < $1.set.date } ?? []
    }

    private var currentWaveExerciseName: String? {
        progressSamples.max(by: { $0.set.date < $1.set.date })?.set.exerciseName
    }

    private var loadedDurationSets: [LoggedSet] {
        sortedSets.filter(\.contributesToLoadedDurationProgress)
    }

    private var durationSets: [LoggedSet] {
        sortedSets.filter { $0.isDurationBased && $0.reps > 0 }
    }

    private var shouldShowStrengthChart: Bool {
        sortedSets.isEmpty || !progressSamples.isEmpty || sortedSets.contains(where: \.isRepetitionBased)
    }

    private var exerciseSummaries: [ExerciseSummary] {
        Dictionary(grouping: loggedSets, by: \.exerciseID).compactMap { exerciseID, sets in
            guard let latest = sets.max(by: { $0.date < $1.date }) else { return nil }
            let bestSample = strengthProgressSamples(from: sets, bodyWeightEntries: bodyWeightEntries)
                .max(by: { $0.estimated1RM < $1.estimated1RM })
            let bestLoadDuration = sets
                .filter(\.contributesToLoadedDurationProgress)
                .map(\.loadDurationScoreKgSeconds)
                .max()
            let bestDuration = sets
                .filter { $0.isDurationBased && $0.reps > 0 }
                .map(\.reps)
                .max()
            let best = bestSample?.set ?? latest
            return ExerciseSummary(
                exerciseID: exerciseID,
                exerciseName: latest.exerciseName,
                latestSet: latest,
                bestSet: best,
                bestEstimate: bestSample?.estimated1RM,
                bestUsesBodyWeight: bestSample?.usesBodyWeight ?? false,
                bestLoadDurationScoreKgSeconds: bestLoadDuration,
                bestDurationSeconds: bestDuration,
                setCount: sets.count
            )
        }
        .sorted { $0.exerciseName < $1.exerciseName }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                ScreenHeader(title: pattern)
                if shouldShowStrengthChart {
                    chartCard
                }
                if !loadedDurationSets.isEmpty {
                    loadedDurationCard
                }
                if !durationSets.isEmpty {
                    durationCard
                }
                exerciseSection
                historySection
            }
            .padding()
        }
        .background(Theme.bg)
        .preferredColorScheme(.dark)
        .navigationTitle("")
    }

    private var chartCard: some View {
        E1RMChart(
            title: "Pattern Strength",
            subtitle: currentWaveExerciseName.map { "Current wave · \($0)" } ?? "Current-wave benchmark",
            samples: progressSamples,
            colorByExercise: false,
            emptyText: "No strength history yet for this wave's representative exercise."
        )
    }

    private var loadedDurationCard: some View {
        Card(.tile) {
            VStack(alignment: .leading, spacing: 8) {
                CardHeader(title: "Load Duration", subtitle: "\(pattern) - \(unit.label)-sec")
                Chart(loadedDurationSets, id: \.id) { set in
                    LineMark(
                        x: .value("Date", set.date),
                        y: .value("\(unit.label)-sec", unit.fromKg(set.loadDurationScoreKgSeconds))
                    )
                    .foregroundStyle(by: .value("Exercise", set.exerciseName))
                    .interpolationMethod(.catmullRom)

                    PointMark(
                        x: .value("Date", set.date),
                        y: .value("\(unit.label)-sec", unit.fromKg(set.loadDurationScoreKgSeconds))
                    )
                    .foregroundStyle(by: .value("Exercise", set.exerciseName))
                }
                .chartLegend(position: .bottom, alignment: .leading)
                .chartYAxis { AxisMarks(position: .leading) }
                .frame(height: 180)
            }
        }
    }

    private var durationCard: some View {
        Card(.tile) {
            VStack(alignment: .leading, spacing: 8) {
                CardHeader(title: "Hold Duration", subtitle: "\(pattern) - seconds")
                Chart(durationSets, id: \.id) { set in
                    LineMark(
                        x: .value("Date", set.date),
                        y: .value("Seconds", set.reps)
                    )
                    .foregroundStyle(by: .value("Exercise", set.exerciseName))
                    .interpolationMethod(.catmullRom)

                    PointMark(
                        x: .value("Date", set.date),
                        y: .value("Seconds", set.reps)
                    )
                    .foregroundStyle(by: .value("Exercise", set.exerciseName))
                }
                .chartLegend(position: .bottom, alignment: .leading)
                .chartYAxis { AxisMarks(position: .leading) }
                .frame(height: 160)
            }
        }
    }

    private var exerciseSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Exercises")
                .font(.headline)
            if exerciseSummaries.isEmpty {
                Text("No sets logged yet.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(exerciseSummaries) { summary in
                    ExerciseDetailLink(
                        exerciseID: summary.exerciseID,
                        exerciseName: summary.exerciseName,
                        pattern: pattern,
                        usesLoggedSets: true
                    ) {
                        PatternExerciseSummaryRow(summary: summary)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    /// Grouped by workout session (one card per session, one quiet row
    /// per set inside labeled by round) — a bare per-set row reads as
    /// though every set were its own separate workout. `orphaned` (a set
    /// whose round somehow lost its session) still renders as a bare
    /// row instead of being silently dropped.
    private var groupedHistory: (groups: [LoggedSetSessionGroup], orphaned: [LoggedSet]) {
        groupLoggedSetsBySession(sortedSets)
    }

    private var historySection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("History")
                .font(.headline)
            if sortedSets.isEmpty {
                Text("No sets logged yet.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(groupedHistory.groups) { group in
                    SetHistoryCard(group: group, unit: unit)
                }
                ForEach(groupedHistory.orphaned, id: \.id) { set in
                    patternHistoryRow(set, showsDisclosure: false)
                }
            }
        }
    }

    private func patternHistoryRow(_ set: LoggedSet, showsDisclosure: Bool) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(set.exerciseName)
                    .font(.subheadline)
                    .fontWeight(.semibold)
                    .foregroundStyle(.primary)
                Text(set.date.formatted(date: .abbreviated, time: .shortened))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Text(set.resultDisplay(unit: unit, decimals: 0))
                .font(.subheadline)
                .fontWeight(.semibold)
                .foregroundStyle(.primary)
                .monospacedDigit()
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
}

private struct PatternExerciseSummaryRow: View {
    let summary: PatternDetailView.ExerciseSummary
    private let unit = WeightUnit.current

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(summary.exerciseName)
                    .font(.subheadline)
                    .fontWeight(.semibold)
                Text("\(summary.setCount) set\(summary.setCount == 1 ? "" : "s")")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 2) {
                Text(summary.latestSet.resultDisplay(unit: unit, decimals: 0))
                    .font(.subheadline)
                    .fontWeight(.semibold)
                    .monospacedDigit()
                if let bestEstimate = summary.bestEstimate {
                    Text("Best \(unit.format(bestEstimate, decimals: 0)) \(summary.bestUsesBodyWeight ? "relative " : "")e1RM")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                } else if let bestLoadDurationScoreKgSeconds = summary.bestLoadDurationScoreKgSeconds {
                    Text("Best \(loadDurationDisplay(bestLoadDurationScoreKgSeconds))")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                } else if let bestDurationSeconds = summary.bestDurationSeconds {
                    Text("Best \(bestDurationSeconds) sec")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            Image(systemName: "chevron.right")
                .font(.caption2)
                .foregroundStyle(.tertiary)
        }
        .padding(.vertical, 8)
        .padding(.horizontal, 12)
        .background(Theme.card)
        .overlay { RoundedRectangle(cornerRadius: 10).stroke(Theme.edge, lineWidth: 1) }
        .clipShape(RoundedRectangle(cornerRadius: 10))
    }

    private func loadDurationDisplay(_ scoreKgSeconds: Double) -> String {
        "\(unit.format(scoreKgSeconds, decimals: 0))-sec"
    }
}
