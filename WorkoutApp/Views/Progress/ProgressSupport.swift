import Charts
import Foundation
import SwiftUI
import WorkoutCore
import WorkoutFlow

struct StrengthProgressSample: Identifiable {
    var id: String { self.set.id }
    var set: LoggedSet
    var estimated1RM: Double
    var usesBodyWeight: Bool
    /// "% of a bodyweight single" (calculating-1rep-max.md milestone) —
    /// `nil` for anything not on the bodyweight-relative continuum.
    var percentOfBodyweightSingle: Double?
}

func strengthProgressSamples(
    from sets: [LoggedSet],
    bodyWeightEntries: [BodyWeightEntry]
) -> [StrengthProgressSample] {
    let bodyWeightLookup = BodyWeightLookup(entries: bodyWeightEntries)
    return sets.compactMap { set in
        let bodyWeight = bodyWeightLookup.weight(for: set.date)
        guard let estimate = set.estimatedProgress1RM(bodyWeight: bodyWeight) else {
            return nil
        }
        return StrengthProgressSample(
            set: set,
            estimated1RM: estimate,
            usesBodyWeight: set.requiresBodyWeightForStrengthProgress,
            percentOfBodyweightSingle: set.percentOfBodyweightSingle(bodyWeight: bodyWeight)
        )
    }
}

/// The "Best in 8 weeks" rolling line (calculating-1rep-max.md) for a series
/// of per-session e1RM samples, already in date order or not — paired
/// 1:1 with `samples` by index so a chart can render dots (raw samples)
/// and a line (this) from the same x-axis dates.
func rollingBestLine(for samples: [StrengthProgressSample]) -> [DatedEstimate] {
    RollingBestEstimate.rollingBest(samples.map { DatedEstimate(date: $0.set.date, value: $0.estimated1RM) })
}

/// One pattern's best e1RM for one week — the shared grouping
/// `PatternStrengthChart` and the Progress tab's headline/sparkline cards
/// both need, factored out so the headline card's "is it working?"
/// number and the one-tap-deep chart can never disagree about what a
/// week's e1RM was.
struct WeeklyPatternPoint: Identifiable {
    var id: String { "\(weekStart.timeIntervalSince1970)-\(patternID)" }
    var weekStart: Date
    var patternID: String
    var pattern: String
    var estimated1RM: Double
}

private struct WeekPatternKey: Hashable { var week: Date; var patternID: String }

func weeklyPatternPoints(
    from sets: [LoggedSet],
    bodyWeightEntries: [BodyWeightEntry]
) -> [WeeklyPatternPoint] {
    let samples = strengthProgressSamples(from: sets, bodyWeightEntries: bodyWeightEntries)
    let grouped = Dictionary(grouping: samples) {
        WeekPatternKey(week: $0.set.date.mondayWeekStart(), patternID: $0.set.patternID)
    }
    return grouped.compactMap { key, samples in
        guard let maxE1RM = samples.map(\.estimated1RM).max() else { return nil }
        let latestName = samples.max(by: { $0.set.date < $1.set.date })?.set.pattern ?? key.patternID
        return WeeklyPatternPoint(weekStart: key.week, patternID: key.patternID, pattern: latestName, estimated1RM: maxE1RM)
    }
    .sorted { $0.weekStart < $1.weekStart }
}

/// THE e1RM chart — raw per-session estimate dots plus the rolling
/// "Best in 8 weeks" verdict line (calculating-1rep-max.md: "two series, one
/// story"). One implementation for the exercise page and the pattern
/// page; the pattern flavor colors dots by exercise and shows a legend.
struct E1RMChart: View {
    let title: String
    let subtitle: String
    let samples: [StrengthProgressSample]
    var colorByExercise: Bool = false
    let emptyText: String
    var milestoneText: String? = nil
    private let unit = WeightUnit.current

    private var rollingBest: [DatedEstimate] { rollingBestLine(for: samples) }

    private var headlineText: String? {
        guard let headline = rollingBest.last?.value else { return nil }
        return "Best in 8 weeks: \(unit.format(headline, decimals: 0))"
    }

    var body: some View {
        Card(.tile) {
            CardHeader(title: title, subtitle: subtitle)
            if samples.isEmpty {
                Text(emptyText)
                    .font(.caption)
                    .foregroundStyle(Theme.dim)
                    .frame(maxWidth: .infinity, minHeight: 120, alignment: .center)
            } else {
                if let headlineText {
                    Text(headlineText)
                        .font(.caption)
                        .fontWeight(.semibold)
                        .foregroundStyle(Theme.dim)
                }
                if let milestoneText {
                    Text(milestoneText)
                        .font(.caption2)
                        .foregroundStyle(Theme.dim)
                }
                Chart {
                    ForEach(samples) { sample in
                        if colorByExercise {
                            PointMark(
                                x: .value("Date", sample.set.date),
                                y: .value("Estimated max (\(unit.label))", unit.fromKg(sample.estimated1RM))
                            )
                            .foregroundStyle(by: .value("Exercise", sample.set.exerciseName))
                        } else {
                            PointMark(
                                x: .value("Date", sample.set.date),
                                y: .value("Estimated max (\(unit.label))", unit.fromKg(sample.estimated1RM))
                            )
                            .foregroundStyle(Theme.dim)
                            .symbolSize(20)
                        }
                    }
                    ForEach(rollingBest, id: \.date) { point in
                        if colorByExercise {
                            LineMark(
                                x: .value("Date", point.date),
                                y: .value("Best in 8 weeks (\(unit.label))", unit.fromKg(point.value))
                            )
                            .foregroundStyle(by: .value("Exercise", "Best in 8 weeks"))
                            .interpolationMethod(.stepEnd)
                            .lineStyle(StrokeStyle(lineWidth: 2))
                        } else {
                            LineMark(
                                x: .value("Date", point.date),
                                y: .value("Best in 8 weeks (\(unit.label))", unit.fromKg(point.value))
                            )
                            .interpolationMethod(.stepEnd)
                            .lineStyle(StrokeStyle(lineWidth: 2))
                        }
                    }
                }
                .chartLegend(position: .bottom, alignment: .leading)
                .chartLegend(colorByExercise ? .visible : .hidden)
                .chartYAxis { AxisMarks(position: .leading) }
                .frame(height: colorByExercise ? 200 : 180)
            }
        }
    }
}

/// One pattern-strength summary. Current-wave consumers construct these
/// from a single representative exercise so every delta remains comparable.
struct PatternStrengthSummary: Identifiable {
    var id: String { patternID }
    var patternID: String
    var pattern: String
    var exerciseID: String
    var latestExercise: String
    var latestDate: Date
    var e1rm: Double?
    var trend: Double?
    var usesBodyWeight: Bool
    var loadDurationScoreKgSeconds: Double?
    var durationSeconds: Int?
    var setCount: Int
}

/// The caption fact line shared by every technique-pass row.
struct TechniquePassDetails: View {
    let pass: LoggedSet

    var body: some View {
        if !pass.techniqueDetailTexts.isEmpty {
            HStack(spacing: 8) {
                ForEach(pass.techniqueDetailTexts, id: \.self) { text in
                    Text(text)
                }
            }
            .font(.caption2)
            .foregroundStyle(Theme.dim)
            .monospacedDigit()
        }
    }
}
