import SwiftUI
import Charts
import WorkoutCore
import WorkoutFlow

struct PatternVolumeBalanceChart: View {
    let loggedSets: [LoggedSet]
    private let unit = WeightUnit.current

    private struct WeeklyPatternVolume: Identifiable {
        var id: String { "\(weekStart.timeIntervalSince1970)-\(patternID)" }
        var weekStart: Date
        var patternID: String
        var pattern: String
        var hardSets: Int
        var tonnageKg: Double
    }

    private struct WeekPatternKey: Hashable { var week: Date; var patternID: String }

    private var points: [WeeklyPatternVolume] {
        let grouped = Dictionary(grouping: loggedSets.filter(\.contributesToHardSetVolume)) {
            WeekPatternKey(week: $0.date.mondayWeekStart(), patternID: $0.patternID)
        }
        return grouped.map { key, sets in
            WeeklyPatternVolume(
                weekStart: key.week,
                patternID: key.patternID,
                pattern: sets.max(by: { $0.date < $1.date })?.pattern ?? key.patternID,
                hardSets: sets.count,
                tonnageKg: sets.reduce(0) { $0 + $1.tonnageKg }
            )
        }
        .sorted { $0.weekStart < $1.weekStart }
    }

    private var latestWeekRows: [WeeklyPatternVolume] {
        guard let latestWeek = points.map(\.weekStart).max() else { return [] }
        return points
            .filter { $0.weekStart == latestWeek }
            .sorted { $0.pattern < $1.pattern }
    }

    var body: some View {
        Card(.tile) {
            VStack(alignment: .leading, spacing: 12) {
                CardHeader(
                    title: "Volume",
                    subtitle: "Sets and weight moved, each week"
                )

                if points.isEmpty {
                    Text("Log a few sets to see how your week is spread.")
                        .font(.caption)
                        .foregroundStyle(Theme.dim)
                        .frame(maxWidth: .infinity, minHeight: 120, alignment: .center)
                } else {
                    Chart(points) { point in
                        BarMark(
                            x: .value("Week", point.weekStart, unit: .weekOfYear),
                            y: .value("Hard Sets", point.hardSets)
                        )
                        .foregroundStyle(by: .value("Pattern", point.pattern))
                    }
                    .chartLegend(position: .bottom, alignment: .leading)
                    .chartYAxis { AxisMarks(position: .leading) }
                    .frame(height: 180)

                    Divider()

                    VStack(spacing: 8) {
                        ForEach(latestWeekRows) { point in
                            HStack {
                                Text(point.pattern)
                                    .font(.caption)
                                    .fontWeight(.semibold)
                                Spacer()
                                Text("\(point.hardSets) sets")
                                    .font(.caption)
                                    .monospacedDigit()
                                Text(unit.format(point.tonnageKg, decimals: 0))
                                    .font(.caption)
                                    .foregroundStyle(Theme.dim)
                                    .monospacedDigit()
                            }
                        }
                    }
                }
            }
        }
    }
}

struct LoadedDurationChart: View {
    let loggedSets: [LoggedSet]
    private let unit = WeightUnit.current

    private struct WeeklyLoadedDuration: Identifiable {
        var id: String { "\(weekStart.timeIntervalSince1970)-\(patternID)" }
        var weekStart: Date
        var patternID: String
        var pattern: String
        var bestScoreKgSeconds: Double
    }

    private struct WeekPatternKey: Hashable { var week: Date; var patternID: String }

    private var points: [WeeklyLoadedDuration] {
        let grouped = Dictionary(grouping: loggedSets.filter(\.contributesToLoadedDurationProgress)) {
            WeekPatternKey(week: $0.date.mondayWeekStart(), patternID: $0.patternID)
        }
        return grouped.compactMap { key, sets in
            guard let bestScore = sets.map(\.loadDurationScoreKgSeconds).max() else { return nil }
            return WeeklyLoadedDuration(
                weekStart: key.week,
                patternID: key.patternID,
                pattern: sets.max(by: { $0.date < $1.date })?.pattern ?? key.patternID,
                bestScoreKgSeconds: bestScore
            )
        }
        .sorted { $0.weekStart < $1.weekStart }
    }

    var body: some View {
        Card(.tile) {
            VStack(alignment: .leading, spacing: 8) {
                CardHeader(
                    title: "Carries and holds",
                    subtitle: "The best of each week: weight × seconds"
                )

                if points.isEmpty {
                    Text("Log a carry or a hold with weight to see it here.")
                        .font(.caption)
                        .foregroundStyle(Theme.dim)
                        .frame(maxWidth: .infinity, minHeight: 120, alignment: .center)
                } else {
                    Chart(points) { point in
                        LineMark(
                            x: .value("Week", point.weekStart, unit: .weekOfYear),
                            y: .value("\(unit.label)-sec", unit.fromKg(point.bestScoreKgSeconds))
                        )
                        .foregroundStyle(by: .value("Pattern", point.pattern))
                        .lineStyle(StrokeStyle(lineWidth: 2))

                        PointMark(
                            x: .value("Week", point.weekStart, unit: .weekOfYear),
                            y: .value("\(unit.label)-sec", unit.fromKg(point.bestScoreKgSeconds))
                        )
                        .foregroundStyle(by: .value("Pattern", point.pattern))
                        .symbolSize(25)
                    }
                    .chartLegend(position: .bottom, alignment: .leading)
                    .chartYAxis { AxisMarks(position: .leading) }
                    .frame(height: 180)
                }
            }
        }
    }
}
