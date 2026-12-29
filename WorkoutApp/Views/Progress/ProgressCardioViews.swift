import SwiftUI
import SwiftData
import Charts
import WorkoutCore
import WorkoutFlow

// MARK: - Cardio progression

struct RunningDistanceCard: View {
    let logs: [CardioSessionLog]

    @Environment(\.navigate) private var navigate

    private var runs: [CardioSessionLog] {
        logs.filter { $0.activityKind == .running }.sorted { $0.date > $1.date }
    }

    private var weeklyMiles: [WeekPoint] {
        runs.weeklyPoints(date: \.date) { logs in
            let miles = logs.compactMap(\.distanceMiles).reduce(0, +)
            return miles > 0 ? miles : nil
        }
    }

    private var latestPace: Double? {
        runs.compactMap(\.averagePaceSecondsPerMile).first
    }

    var body: some View {
        Card(.tile) {
            VStack(alignment: .leading, spacing: 12) {
                CardHeader(title: "Running", subtitle: "Actual distance and average pace")
                HStack(spacing: 10) {
                    MetricCell(
                        label: "Latest week",
                        value: weeklyMiles.last.map { "\($0.value.formatted(.number.precision(.fractionLength(1...2)))) mi" } ?? "-"
                    )
                    MetricCell(label: "Latest pace", value: latestPace.map { "\($0.runPaceText)/mi" } ?? "-")
                }
                if weeklyMiles.isEmpty {
                    Text("Complete a run or import one from Apple Health to start a distance trend.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, minHeight: 110, alignment: .center)
                } else {
                    Chart(weeklyMiles) { point in
                        BarMark(
                            x: .value("Week", point.weekStart, unit: .weekOfYear),
                            y: .value("Miles", point.value)
                        )
                        .foregroundStyle(.orange)
                    }
                    .chartYAxis { AxisMarks(position: .leading) }
                    .frame(height: 150)
                }
                ForEach(runs.prefix(3), id: \.id) { run in
                    Button {
                        navigate(.cardioSessionLogDetail(logID: run.id))
                    } label: {
                        HStack {
                            Text(run.date.formatted(date: .abbreviated, time: .omitted))
                            Spacer()
                            Text(run.distanceMiles.map { "\($0.formatted(.number.precision(.fractionLength(1...2)))) mi" } ?? "Add miles")
                                .foregroundStyle(.secondary)
                            Image(systemName: "chevron.right")
                                .font(.caption2)
                                .foregroundStyle(.tertiary)
                        }
                        .font(.caption)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }
}

private extension Double {
    var runPaceText: String {
        let seconds = max(Int(rounded()), 0)
        return "\(seconds / 60):\(String(format: "%02d", seconds % 60))"
    }
}

struct ConditioningMinutesCard: View {
    let logs: [CardioSessionLog]

    @Environment(\.navigate) private var navigate

    private struct SourceRow: Identifiable {
        var id: String { source }
        var source: String
        var seconds: Int
    }

    private let calendar = Calendar.mondayFirst

    private var currentWeekStart: Date {
        Date.now.mondayWeekStart(using: calendar)
    }

    private var currentWeekEnd: Date {
        calendar.date(byAdding: .day, value: 7, to: currentWeekStart) ?? currentWeekStart.addingTimeInterval(7 * 24 * 60 * 60)
    }

    private var currentWeekLogs: [CardioSessionLog] {
        logs.filter { $0.date >= currentWeekStart && $0.date < currentWeekEnd }
    }

    private var currentWeekSeconds: Int {
        currentWeekLogs.reduce(0) { $0 + $1.conditioningDurationSeconds }
    }

    private var sourceRows: [SourceRow] {
        Dictionary(grouping: currentWeekLogs, by: { $0.source.rawValue })
            .map { source, logs in
                SourceRow(
                    source: source,
                    seconds: logs.reduce(0) { $0 + $1.conditioningDurationSeconds }
                )
            }
            .sorted { $0.source < $1.source }
    }

    /// Fixed 8-week window INCLUDING zero weeks (a gap week must render
    /// as an empty bar, which `weeklyPoints`' omit-empty contract can't).
    private var weeklySeconds: [WeekPoint] {
        (0..<8).reversed().compactMap { offset in
            guard let weekStart = calendar.date(byAdding: .weekOfYear, value: -offset, to: currentWeekStart),
                  let weekEnd = calendar.date(byAdding: .day, value: 7, to: weekStart) else {
                return nil
            }
            let seconds = logs
                .filter { $0.date >= weekStart && $0.date < weekEnd }
                .reduce(0) { $0 + $1.conditioningDurationSeconds }
            return WeekPoint(weekStart: weekStart, value: Double(seconds))
        }
    }

    private var recentLogs: [CardioSessionLog] {
        Array(logs.sorted { $0.date > $1.date }.prefix(3))
    }

    var body: some View {
        Card(.tile) {
            VStack(alignment: .leading, spacing: 12) {
                CardHeader(
                    title: "Conditioning Minutes",
                    subtitle: "Weekly cardio time from iPhone and Apple Watch sessions"
                )

                HStack(alignment: .bottom, spacing: 8) {
                    Text(currentWeekSeconds.minutesText)
                        // `.rounded` isn't one of `sessionFont`/`sessionMono`'s
                        // two supported designs — call `Theme.scaledFont`
                        // directly for the same Dynamic Type scaling.
                        .font(Theme.scaledFont(size: 34, weight: .bold, design: .rounded, relativeTo: Theme.relativeStyle(forSize: 34)))
                        .monospacedDigit()
                    Text("this week")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(.bottom, 6)
                    Spacer()
                }

                if weeklySeconds.contains(where: { $0.value > 0 }) {
                    Chart(weeklySeconds) { point in
                        BarMark(
                            x: .value("Week", point.weekStart, unit: .weekOfYear),
                            y: .value("Minutes", point.value / 60)
                        )
                        .foregroundStyle(.orange)
                    }
                    .chartYAxis { AxisMarks(position: .leading) }
                    .frame(height: 150)
                } else {
                    Text("No conditioning minutes logged yet.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, minHeight: 120, alignment: .center)
                }

                if !sourceRows.isEmpty {
                    HStack(spacing: 8) {
                        ForEach(sourceRows) { row in
                            VStack(alignment: .leading, spacing: 2) {
                                Text(row.source)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                Text(row.seconds.minutesText)
                                    .font(.subheadline)
                                    .fontWeight(.semibold)
                                    .monospacedDigit()
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }

                if !recentLogs.isEmpty {
                    Divider()
                    VStack(spacing: 8) {
                        ForEach(recentLogs, id: \.id) { log in
                            Button {
                                navigate(.cardioSessionLogDetail(logID: log.id))
                            } label: {
                                recentLogRow(log)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
    }

    private func recentLogRow(_ log: CardioSessionLog) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(log.workoutName)
                    .font(.subheadline)
                    .fontWeight(.semibold)
                    .lineLimit(1)
                Text("\(log.source.rawValue) · \(log.date.formatted(date: .abbreviated, time: .shortened))")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Text(log.conditioningDurationSeconds.minutesText)
                .font(.subheadline)
                .fontWeight(.semibold)
                .monospacedDigit()
            Image(systemName: "chevron.right")
                .font(.caption2)
                .foregroundStyle(.tertiary)
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
    }
}
struct CardioAerobicBaseChart: View {
    let logs: [CardioSessionLog]
    private let targetHeartRate = 130.0

    private var efficiencyPoints: [WeekPoint] {
        logs.weeklyPoints(date: \.date) { logs in
            logs.compactMap { $0.wattsAtHeartRate(targetHeartRate) }.average
        }
    }

    private var zoneTwoPoints: [WeekPoint] {
        logs.weeklyPoints(date: \.date) { logs in
            let seconds = logs.reduce(0) { $0 + $1.zoneTwoDurationSeconds }
            return seconds > 0 ? Double(seconds) : nil
        }
    }

    private var latestEfficiency: Double? {
        efficiencyPoints.last?.value
    }

    private var latestZoneTwoSeconds: Int {
        Int(zoneTwoPoints.last?.value ?? 0)
    }

    var body: some View {
        Card(.tile) {
            VStack(alignment: .leading, spacing: 12) {
                CardHeader(
                    title: "Aerobic Base",
                    subtitle: "Watts at 130 bpm and Zone 2 time from ride telemetry"
                )

                HStack(spacing: 12) {
                    MetricCell(label: "W @ 130", value: latestEfficiency.map { $0.formatted(.number.precision(.fractionLength(0...0))) } ?? "-")
                    MetricCell(label: "Zone 2", value: latestZoneTwoSeconds.minutesText)
                }

                if efficiencyPoints.isEmpty && zoneTwoPoints.isEmpty {
                    Text("Complete cardio with watch heart-rate samples and ride wattage to track aerobic-base efficiency.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, minHeight: 140, alignment: .center)
                } else {
                    if !efficiencyPoints.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("Watts at 130 bpm")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Chart(efficiencyPoints) { point in
                                LineMark(
                                    x: .value("Week", point.weekStart, unit: .weekOfYear),
                                    y: .value("Watts", point.value)
                                )
                                .interpolationMethod(.catmullRom)
                                PointMark(
                                    x: .value("Week", point.weekStart, unit: .weekOfYear),
                                    y: .value("Watts", point.value)
                                )
                                .symbolSize(25)
                            }
                            .chartYAxis { AxisMarks(position: .leading) }
                            .frame(height: 150)
                        }
                    }

                    if !zoneTwoPoints.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("Zone 2 minutes")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Chart(zoneTwoPoints) { point in
                                BarMark(
                                    x: .value("Week", point.weekStart, unit: .weekOfYear),
                                    y: .value("Minutes", point.value / 60)
                                )
                                .foregroundStyle(.green)
                            }
                            .chartYAxis { AxisMarks(position: .leading) }
                            .frame(height: 140)
                        }
                    }
                }
            }
        }
    }

}

struct CardioRideChart: View {
    let logs: [CardioSessionLog]

    @Environment(\.navigate) private var navigate

    private struct WeeklyMetricPoint: Identifiable {
        var weekStart: Date
        var value: Double
        var metric: String

        var id: String {
            "\(Int(weekStart.timeIntervalSince1970))-\(metric)"
        }
    }

    private var outputLogs: [CardioSessionLog] {
        logs
            .filter { $0.averageResistance != nil || $0.averageWattage != nil }
            .sorted { $0.date > $1.date }
    }

    private var recentOutputLogs: [CardioSessionLog] {
        Array(outputLogs.prefix(4))
    }

    private var points: [WeeklyMetricPoint] {
        let grouped = Dictionary(grouping: logs) { $0.date.mondayWeekStart() }
        return grouped.flatMap { week, logs in
            var result: [WeeklyMetricPoint] = []
            let resistanceValues = logs.compactMap(\.averageResistance)
            let wattValues = logs.compactMap(\.averageWattage)
            if !resistanceValues.isEmpty {
                result.append(
                    WeeklyMetricPoint(
                        weekStart: week,
                        value: resistanceValues.reduce(0, +) / Double(resistanceValues.count),
                        metric: "Resistance"
                    )
                )
            }
            if !wattValues.isEmpty {
                result.append(
                    WeeklyMetricPoint(
                        weekStart: week,
                        value: wattValues.reduce(0, +) / Double(wattValues.count),
                        metric: "Watts"
                    )
                )
            }
            return result
        }
        .sorted { $0.weekStart < $1.weekStart }
    }

    var body: some View {
        Card(.tile) {
            VStack(alignment: .leading, spacing: 8) {
                CardHeader(
                    title: "Ride Output",
                    subtitle: "Weekly average bike resistance and wattage"
                )

                if points.isEmpty {
                    Text("Complete a cardio ride with resistance or wattage readings to start tracking ride output.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, minHeight: 160, alignment: .center)
                } else {
                    Chart(points) { point in
                        LineMark(
                            x: .value("Week", point.weekStart, unit: .weekOfYear),
                            y: .value(point.metric, point.value)
                        )
                        .foregroundStyle(by: .value("Metric", point.metric))
                        .lineStyle(StrokeStyle(lineWidth: 2))

                        PointMark(
                            x: .value("Week", point.weekStart, unit: .weekOfYear),
                            y: .value(point.metric, point.value)
                        )
                        .foregroundStyle(by: .value("Metric", point.metric))
                        .symbolSize(25)
                    }
                    .chartLegend(position: .bottom, alignment: .leading)
                    .chartYAxis { AxisMarks(position: .leading) }
                    .frame(height: 200)

                    if !recentOutputLogs.isEmpty {
                        Divider()
                        VStack(alignment: .leading, spacing: 8) {
                            Text("Source Rides")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            ForEach(recentOutputLogs, id: \.id) { log in
                                Button {
                                    navigate(.cardioSessionLogDetail(logID: log.id))
                                } label: {
                                    rideOutputRow(log)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
            }
        }
    }

    private func rideOutputRow(_ log: CardioSessionLog) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "bolt.heart.fill")
                .foregroundStyle(.orange)
                .frame(width: 22)
            VStack(alignment: .leading, spacing: 2) {
                Text(log.workoutName)
                    .font(.subheadline)
                    .fontWeight(.semibold)
                    .lineLimit(1)
                Text(log.date.formatted(date: .abbreviated, time: .shortened))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 2) {
                if let averageWattage = log.averageWattage {
                    Text("\(averageWattage.formatted(.number.precision(.fractionLength(0...0)))) W")
                        .font(.subheadline)
                        .fontWeight(.semibold)
                        .monospacedDigit()
                }
                if let averageResistance = log.averageResistance {
                    Text("res \(averageResistance.formatted(.number.precision(.fractionLength(0...0))))")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
            }
            Image(systemName: "chevron.right")
                .font(.caption2)
                .foregroundStyle(.tertiary)
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
    }
}
