import SwiftUI
import WorkoutCore
import WorkoutFlow

struct StrengthPatternSummaryCard: View {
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
            .sorted {
                if $0.latestDate != $1.latestDate {
                    return $0.latestDate > $1.latestDate
                }
                return $0.pattern < $1.pattern
            }
    }

    var body: some View {
        Card(.tile) {
            VStack(alignment: .leading, spacing: 10) {
                CardHeader(
                    title: "Strength",
                    subtitle: "This week's lifts: estimated max, compared with your best before"
                )

                if summaries.isEmpty {
                    Text("Log a set with weight and it shows up here.")
                        .font(.caption)
                        .foregroundStyle(Theme.dim)
                        .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    ForEach(Array(summaries.prefix(5))) { summary in
                        Button {
                            navigate(.patternDetail(patternID: summary.patternID, pattern: summary.pattern))
                        } label: {
                            patternRow(summary)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    private func patternRow(_ summary: PatternStrengthSummary) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(summary.pattern)
                    .font(.subheadline)
                    .fontWeight(.semibold)
                Text(summary.latestExercise)
                    .font(.caption)
                    .foregroundStyle(Theme.dim)
                    .lineLimit(1)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 2) {
                Text(unit.format(summary.e1rm ?? 0, decimals: 0))
                    .font(.subheadline)
                    .fontWeight(.bold)
                    .monospacedDigit()
                if summary.usesBodyWeight {
                    Text("with body weight")
                        .font(.caption2)
                        .foregroundStyle(Theme.dim)
                }
                if let trend = summary.trend {
                    Text("\(trend >= 0 ? "+" : "")\(unit.format(trend, decimals: 0)) from your best")
                        .font(.caption)
                        .foregroundStyle(trend >= 0 ? Theme.beat : Theme.dim)
                } else {
                    Text("First time")
                        .font(.caption)
                        .foregroundStyle(Theme.dim)
                }
            }
            Image(systemName: "chevron.right")
                .font(.caption2)
                .foregroundStyle(Theme.faint)
        }
        .padding(.vertical, 8)
        .padding(.horizontal, 12)
        .background(Theme.card)
        .overlay { RoundedRectangle(cornerRadius: 8).stroke(Theme.edge, lineWidth: 1) }
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }
}

/// The distinct loaded work exercises the recurring current-wave lineup
/// offers. Occurrence overrides intentionally stay out: swapping one dated
/// workout must not silently replace Home's benchmark track.
func strengthExerciseIDs(in plans: [SessionPlan]) -> Set<String> {
    Set(plans
        .filter { $0.category == .strength }
        .flatMap(\.stationLineup)
        .compactMap(\.exerciseID))
}

/// Resolves the recurring strength lineup for the three-week wave that
/// contains `date`. Strength rotations are stable within a wave, so one
/// resolved week supplies the complete set without letting a dated workout
/// override redefine the benchmark everywhere else.
func currentWaveStrengthExerciseIDs(
    on date: Date = .now,
    store: ProgramProgressStore = .shared
) -> Set<String> {
    let calendar = Calendar.mondayFirst
    let weekStart = date.mondayWeekStart(using: calendar)
    let plans = (0..<7).compactMap { dayOffset -> SessionPlan? in
        guard let day = calendar.date(byAdding: .day, value: dayOffset, to: weekStart) else { return nil }
        return ProgramLibrary.rotationPlan(on: day, calendar: calendar, store: store, coach: nil)
    }
    return strengthExerciseIDs(in: plans)
}

struct CurrentWaveStrengthTrack {
    let patternID: String
    let exerciseID: String
    let samples: [StrengthProgressSample]
}

/// Selects one comparable track per movement pattern. A track must belong
/// to the current wave, and the exercise with the highest historical e1RM
/// represents its pattern. Every consumer then receives only that exact
/// exercise's full history.
func currentWaveStrengthTracks(
    loggedSets: [LoggedSet],
    bodyWeightEntries: [BodyWeightEntry],
    waveExerciseIDs: Set<String>
) -> [CurrentWaveStrengthTrack] {
    let eligibleSets = loggedSets.filter { waveExerciseIDs.contains($0.exerciseID) }
    let samples = strengthProgressSamples(from: eligibleSets, bodyWeightEntries: bodyWeightEntries)
    let samplesByPattern = Dictionary(grouping: samples) { $0.set.patternID }

    return samplesByPattern.compactMap { patternID, patternSamples in
        let samplesByExercise = Dictionary(grouping: patternSamples) { $0.set.exerciseID }
        guard let representative = samplesByExercise.max(by: { lhs, rhs in
            let lhsBest = lhs.value.map(\.estimated1RM).max() ?? 0
            let rhsBest = rhs.value.map(\.estimated1RM).max() ?? 0
            if lhsBest != rhsBest { return lhsBest < rhsBest }
            return lhs.key > rhs.key
        }) else { return nil }
        return CurrentWaveStrengthTrack(
            patternID: patternID,
            exerciseID: representative.key,
            samples: representative.value
        )
    }
}

/// The deliberately narrow pattern summary shared by Home and Progress.
/// The wave supplies eligible
/// exercises, the strongest historically-scored exercise becomes the one
/// representative for its pattern, and only that exact exercise is compared
/// with itself. Accessories can share coverage without manufacturing a raw
/// cross-exercise pound delta (for example, back extension vs RDL).
func currentWaveStrengthSummaries(
    loggedSets: [LoggedSet],
    bodyWeightEntries: [BodyWeightEntry],
    waveExerciseIDs: Set<String>
) -> [PatternStrengthSummary] {
    let calendar = Calendar.current
    let tracks = currentWaveStrengthTracks(
        loggedSets: loggedSets,
        bodyWeightEntries: bodyWeightEntries,
        waveExerciseIDs: waveExerciseIDs
    )

    return tracks.compactMap { track -> PatternStrengthSummary? in
        let exerciseSamples = track.samples
        let byDay = Dictionary(grouping: exerciseSamples) {
            calendar.startOfDay(for: $0.set.date)
        }
        let sortedDays = byDay.keys.sorted(by: >)
        guard let latestDay = sortedDays.first,
              let latestDaySamples = byDay[latestDay],
              let latestEstimate = latestDaySamples.map(\.estimated1RM).max(),
              let latestSample = latestDaySamples.max(by: { $0.set.date < $1.set.date }) else {
            return nil
        }

        let priorBest = sortedDays.dropFirst()
            .compactMap { byDay[$0]?.map(\.estimated1RM).max() }
            .max()

        return PatternStrengthSummary(
            patternID: track.patternID,
            pattern: latestSample.set.pattern,
            exerciseID: track.exerciseID,
            latestExercise: latestSample.set.exerciseName,
            latestDate: latestSample.set.date,
            e1rm: latestEstimate,
            trend: priorBest.map { latestEstimate - $0 },
            usesBodyWeight: exerciseSamples.contains(where: \.usesBodyWeight),
            loadDurationScoreKgSeconds: nil,
            durationSeconds: nil,
            setCount: exerciseSamples.count
        )
    }
}
