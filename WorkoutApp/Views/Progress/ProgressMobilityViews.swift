import SwiftUI
import Charts
import WorkoutCore
import WorkoutFlow

struct MobilitySetsChart: View {
    let entries: [LoggedSet]

    private struct LatestMeasurement: Identifiable {
        var id: String { exerciseID + "-" + sideLabel }
        var exerciseID: String
        var exerciseName: String
        var sideLabel: String
        var value: Double
        var unit: String
    }

    private struct SideCount: Identifiable {
        var id: String { side }
        var side: String
        var count: Int
    }

    private var weeklyCounts: [WeekPoint] {
        entries.weeklyPoints(date: \.date) { Double($0.count) }
    }

    private var weeklyDurations: [WeekPoint] {
        entries.weeklyPoints(date: \.date) { entries in
            entries.compactMap(\.averageRecordedDuration).average
        }
    }

    private var latestMeasurements: [LatestMeasurement] {
        let measuredEntries = entries
            .filter { $0.measurementValue != nil }
            .sorted { $0.date > $1.date }
        var seen = Set<String>()
        var result: [LatestMeasurement] = []
        for entry in measuredEntries {
            let key = entry.exerciseID + "-" + entry.sideLabel
            guard !seen.contains(key),
                  let value = entry.measurementValue,
                  let unit = entry.measurementUnit else { continue }
            seen.insert(key)
            result.append(
                LatestMeasurement(
                    exerciseID: entry.exerciseID,
                    exerciseName: entry.exerciseName,
                    sideLabel: entry.sideLabel,
                    value: value,
                    unit: unit
                )
            )
        }
        return Array(result.prefix(4))
    }

    private var sideCounts: [SideCount] {
        ExerciseSide.allCases.compactMap { side in
            let count = entries.filter { $0.side == side }.count
            guard count > 0 else { return nil }
            return SideCount(side: side.displayName, count: count)
        }
    }

    var body: some View {
        Card(.tile) {
            VStack(alignment: .leading, spacing: 14) {
                CardHeader(
                    title: "Mobility Progress",
                    subtitle: "Weekly sets, measured outcomes, adjustable holds, and side balance"
                )

                if weeklyCounts.isEmpty {
                    Text("Complete a mobility drill to start tracking consistency and capability.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, minHeight: 120, alignment: .center)
                } else {
                    Text("Sets per week")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Chart(weeklyCounts) { point in
                        BarMark(
                            x: .value("Week", point.weekStart, unit: .weekOfYear),
                            y: .value("Sets", point.value)
                        )
                        .foregroundStyle(.green)
                    }
                    .chartYAxis { AxisMarks(position: .leading) }
                    .frame(height: 160)
                }

                if !weeklyDurations.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Avg adjustable hold")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Chart(weeklyDurations) { point in
                            LineMark(
                                x: .value("Week", point.weekStart, unit: .weekOfYear),
                                y: .value("Seconds", point.value)
                            )
                            .interpolationMethod(.catmullRom)
                            PointMark(
                                x: .value("Week", point.weekStart, unit: .weekOfYear),
                                y: .value("Seconds", point.value)
                            )
                        }
                        .chartYAxis { AxisMarks(position: .leading) }
                        .frame(height: 140)
                    }
                }

                if !latestMeasurements.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Latest measured outcomes")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        ForEach(latestMeasurements) { measurement in
                            HStack(spacing: 8) {
                                Chip(text: measurement.sideLabel, color: Theme.mobility)
                                Text(measurement.exerciseName)
                                    .font(.caption)
                                    .lineLimit(1)
                                Spacer()
                                Text("\(measurement.value.formatted(.number.precision(.fractionLength(0...1)))) \(measurement.unit)")
                                    .font(.caption)
                                    .fontWeight(.semibold)
                                    .monospacedDigit()
                            }
                        }
                    }
                }

                if !sideCounts.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Side-specific entries")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Chart(sideCounts) { point in
                            BarMark(
                                x: .value("Side", point.side),
                                y: .value("Entries", point.count)
                            )
                            .foregroundStyle(.green)
                        }
                        .chartYAxis { AxisMarks(position: .leading) }
                        .frame(height: 120)
                    }
                }
            }
        }
    }
}

struct ExerciseBreakdown: View {
    let entries: [LoggedSet]
    let loggedSets: [LoggedSet]
    let bodyWeightEntries: [BodyWeightEntry]

    private struct ExerciseSummary: Identifiable {
        var id: String { exerciseID }
        var exerciseID: String
        var exerciseName: String
        var pattern: String
        var logsAsSet: Bool
        var entryCount: Int
        var latestEntry: LoggedSet
        var averageRecordedDuration: Double?
        var latestMeasurementText: String?
        var sideText: String?
    }

    private var summaries: [ExerciseSummary] {
        Dictionary(grouping: entries, by: \.exerciseID)
            .compactMap { exerciseID, entries -> ExerciseSummary? in
                guard let latest = entries.max(by: { $0.date < $1.date }) else { return nil }
                let durations = entries.compactMap(\.averageRecordedDuration)
                let latestMeasured = entries
                    .filter { $0.measurementValue != nil }
                    .max(by: { $0.date < $1.date })
                let sides = Set(entries.compactMap(\.side).map(\.displayName)).sorted()
                let catalogExercise = Catalog.exercise(
                    id: exerciseID,
                    fallbackName: latest.exerciseName,
                    fallbackPattern: latest.pattern,
                    fallbackLogsAsSet: false
                )
                return ExerciseSummary(
                    exerciseID: exerciseID,
                    exerciseName: latest.exerciseName,
                    pattern: latest.pattern,
                    logsAsSet: loggedSets.contains(where: { $0.exerciseID == exerciseID }) || catalogExercise.logsAsSet,
                    entryCount: entries.count,
                    latestEntry: latest,
                    averageRecordedDuration: durations.isEmpty ? nil : durations.reduce(0, +) / Double(durations.count),
                    latestMeasurementText: latestMeasured?.measurementDisplay,
                    sideText: sides.isEmpty ? nil : sides.joined(separator: " / ")
                )
            }
            .sorted { lhs, rhs in
                if lhs.latestEntry.date == rhs.latestEntry.date {
                    return lhs.exerciseName < rhs.exerciseName
                }
                return lhs.latestEntry.date > rhs.latestEntry.date
            }
    }

    var body: some View {
        Card(.tile) {
            VStack(alignment: .leading, spacing: 12) {
                CardHeader(title: "Mobility", subtitle: "Tap an exercise for outcomes, holds, sides, and notes")

                if summaries.isEmpty {
                    Text("No mobility exercises logged yet.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, minHeight: 80, alignment: .center)
                } else {
                    ForEach(summaries) { summary in
                        ExerciseDetailLink(
                            exerciseID: summary.exerciseID,
                            exerciseName: summary.exerciseName,
                            pattern: summary.pattern,
                            usesLoggedSets: summary.logsAsSet
                        ) {
                            drillRow(summary)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    private func drillRow(_ summary: ExerciseSummary) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "figure.flexibility")
                .font(.caption)
                .fontWeight(.bold)
                .foregroundStyle(.white)
                .frame(width: 28, height: 28)
                .background(Theme.categoryColor(.mobility))
                .clipShape(Circle())

            VStack(alignment: .leading, spacing: 3) {
                Text(summary.exerciseName)
                    .font(.subheadline)
                    .fontWeight(.semibold)
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                Text(detailText(for: summary))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }

            Spacer()

            VStack(alignment: .trailing, spacing: 2) {
                Text("\(summary.entryCount)")
                    .font(.subheadline)
                    .fontWeight(.semibold)
                    .monospacedDigit()
                Text(summary.entryCount == 1 ? "entry" : "entries")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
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

    private func detailText(for summary: ExerciseSummary) -> String {
        var parts = [summary.pattern]
        if let latestMeasurementText = summary.latestMeasurementText {
            parts.append("Latest \(latestMeasurementText)")
        }
        if let averageRecordedDuration = summary.averageRecordedDuration {
            // Over a minute the tenths stop mattering: "1m 30s".
            let hold = averageRecordedDuration >= 60
                ? Int(averageRecordedDuration.rounded()).holdText
                : averageRecordedDuration.formatted(.number.precision(.fractionLength(0...1))) + "s"
            parts.append("Avg hold \(hold)")
        }
        if let sideText = summary.sideText {
            parts.append(sideText)
        }
        parts.append(summary.latestEntry.date.formatted(date: .abbreviated, time: .omitted))
        return parts.joined(separator: " - ")
    }
}
