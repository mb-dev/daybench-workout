import SwiftUI
import WorkoutCore
import WorkoutFlow

// Concept A ("Four Questions") from `design/exploration/06-progress-tab.html`
// — the tab itself renders zero charts, just one headline + sparkline
// per pillar plus the plan-aware training-rhythm card; every existing chart survives
// one tap deep (`StrengthDetailView`/`CardioDetailView`/
// `ExerciseHistoryView` via `ExerciseDetailLink`). Dark, per the mockup,
// via `Theme` — promoted from a session-screen-only token set to
// the shared theme every tab this rebuild touches renders against.

// MARK: - Strength

struct StrengthHeadlineCard: View {
    let loggedSets: [LoggedSet]
    let bodyWeightEntries: [BodyWeightEntry]
    private let unit = WeightUnit.current

    private var waveExerciseIDs: Set<String> {
        currentWaveStrengthExerciseIDs()
    }

    private var waveTracks: [CurrentWaveStrengthTrack] {
        currentWaveStrengthTracks(
            loggedSets: loggedSets,
            bodyWeightEntries: bodyWeightEntries,
            waveExerciseIDs: waveExerciseIDs
        )
    }

    private var squatPoints: [WeeklyPatternPoint] {
        let representativeSets = waveTracks.flatMap(\.samples).map(\.set)
        return weeklyPatternPoints(from: representativeSets, bodyWeightEntries: bodyWeightEntries)
            .filter { $0.patternID == "squat" }
    }

    private var squatSummary: PatternStrengthSummary? {
        currentWaveStrengthSummaries(
            loggedSets: loggedSets,
            bodyWeightEntries: bodyWeightEntries,
            waveExerciseIDs: waveExerciseIDs
        ).first { $0.patternID == "squat" }
    }

    private var minis: [MainLiftMini] {
        mainLiftMinis(
            loggedSets: loggedSets,
            bodyWeightEntries: bodyWeightEntries,
            waveExerciseIDs: waveExerciseIDs
        )
    }

    @Environment(\.navigate) private var navigate

    var body: some View {
        Button {
            navigate(.strengthDetail)
        } label: {
            Card(.tile) {
                SectionLabel(text: "Strength · getting stronger?", color: Theme.strength)
                if let squatSummary, let estimate = squatSummary.e1rm {
                    HeadlineRow(
                        value: unit.fromKg(estimate).formatted(.number.precision(.fractionLength(0...0))),
                        unit: "\(unit.label) squat e1RM",
                        delta: squatSummary.trend.map(unit.fromKg),
                        deltaSuffix: "vs prior best"
                    )
                    Sparkline(values: squatPoints.suffix(9).map(\.estimated1RM), tint: Theme.strength)
                } else {
                    emptyState("Log a loaded lift, or add body weight for chin-up/dip scoring.")
                }
                if !minis.isEmpty {
                    StatTileRow(minis: minis.map { ($0.label, $0.valueText, $0.trend) })
                }
            }
        }
        .buttonStyle(.plain)
    }

    private func emptyState(_ text: String) -> some View {
        Text(text)
            .font(.caption)
            .foregroundStyle(Theme.dim)
            .frame(maxWidth: .infinity, minHeight: 60, alignment: .leading)
    }
}

/// One of the mockup's four mini stats (Hinge/Push/Pull/Squat) — value
/// text comes straight from `LoggedSet.resultDisplay`, so a bodyweight-
/// relative slot (chin-up/dip assistance) reads "bw−20" automatically,
/// the same text history rows already show, rather than a raw e1RM this
/// view would have to special-case.
struct MainLiftMini: Identifiable {
    var id: String { label }
    var label: String
    var exerciseName: String
    var valueText: String
    var trend: Double?
    /// No logbook beat in 2 sessions — the "stalled ×N" marker
    /// (`06-progress-tab.html` F1: "Horizontal Push · DB Bench · stalled
    /// ×2") is where stall visibility lives now that the Program tab's
    /// Changes Ahead card dropped its inline stall banner/early-rotate
    /// button (rev 4: "manual action remains the session row swap menu").
    var isStalled: Bool
}

func mainLiftMinis(
    loggedSets: [LoggedSet],
    bodyWeightEntries: [BodyWeightEntry],
    waveExerciseIDs: Set<String>
) -> [MainLiftMini] {
    let unit = WeightUnit.current
    let patterns: [(id: String, label: String)] = [
        (id: "hinge", label: "Hinge"),
        (id: "horizontal-push", label: "Push"),
        (id: "vertical-pull", label: "Pull"),
        (id: "squat", label: "Squat"),
    ]
    let summariesByPattern = Dictionary(uniqueKeysWithValues: currentWaveStrengthSummaries(
        loggedSets: loggedSets,
        bodyWeightEntries: bodyWeightEntries,
        waveExerciseIDs: waveExerciseIDs
    ).map { ($0.patternID, $0) })

    return patterns.compactMap { entry in
        guard let summary = summariesByPattern[entry.id], let estimate = summary.e1rm else { return nil }
        let valueText = unit.fromKg(estimate).formatted(.number.precision(.fractionLength(0...0)))
        let isStalled = EarlyRotationSuggestion.isStalled(exerciseID: summary.exerciseID, in: loggedSets)
        return MainLiftMini(
            label: entry.label,
            exerciseName: summary.latestExercise,
            valueText: valueText,
            trend: summary.trend.map(unit.fromKg),
            isStalled: isStalled
        )
    }
}

// MARK: - Aerobic base

struct AerobicHeadlineCard: View {
    let cardioLogs: [CardioSessionLog]
    private let targetHeartRate = 130.0
    private var weeklyEfficiency: [WeekPoint] {
        cardioLogs.weeklyPoints(date: \.date) { logs in
            logs.compactMap { $0.wattsAtHeartRate(targetHeartRate) }.average
        }
    }

    private var weeklyRunMiles: [WeekPoint] {
        cardioLogs
            .filter { $0.activityKind == .running && $0.distanceMiles != nil }
            .weeklyPoints(date: \.date) { logs in
                let miles = logs.compactMap(\.distanceMiles).reduce(0, +)
                return miles > 0 ? miles : nil
            }
    }

    private var currentWeekLogs: [CardioSessionLog] {
        let start = Date.now.mondayWeekStart()
        let end = Calendar.mondayFirst.date(byAdding: .day, value: 7, to: start) ?? start
        return cardioLogs.filter { $0.date >= start && $0.date < end }
    }

    private var z2MinutesThisWeek: Int {
        currentWeekLogs.reduce(0) { $0 + $1.zoneTwoDurationSeconds } / 60
    }

    private var sessionsThisWeek: Int {
        Set(currentWeekLogs.map { Calendar.mondayFirst.startOfDay(for: $0.date) }).count
    }

    private var runMilesThisWeek: Double {
        currentWeekLogs.filter { $0.activityKind == .running }.compactMap(\.distanceMiles).reduce(0, +)
    }

    @Environment(\.navigate) private var navigate

    var body: some View {
        Button {
            navigate(.cardioDetail)
        } label: {
            Card(.tile) {
                SectionLabel(text: "Aerobic base · engine growing?", color: Theme.cardio)
                if let latest = weeklyRunMiles.last {
                    let previous = weeklyRunMiles.count > 1 ? weeklyRunMiles[weeklyRunMiles.count - 2].value : nil
                    HeadlineRow(
                        value: latest.value.formatted(.number.precision(.fractionLength(1...2))),
                        unit: "run miles this week",
                        delta: previous.map { latest.value - $0 },
                        deltaSuffix: "vs prior week"
                    )
                    Sparkline(values: weeklyRunMiles.suffix(9).map(\.value), tint: Theme.cardio)
                } else if let latest = weeklyEfficiency.last {
                    let previous = weeklyEfficiency.count > 1 ? weeklyEfficiency[weeklyEfficiency.count - 2].value : nil
                    HeadlineRow(
                        value: latest.value.formatted(.number.precision(.fractionLength(0...0))),
                        unit: "watts @ 130 bpm",
                        delta: previous.map { latest.value - $0 },
                        deltaSuffix: "vs last Sunday"
                    )
                    Sparkline(values: weeklyEfficiency.suffix(9).map(\.value), tint: Theme.cardio)
                } else {
                    Text("Complete cardio to track minutes, run distance, heart rate, and pace.")
                        .font(.caption)
                        .foregroundStyle(Theme.dim)
                        .frame(maxWidth: .infinity, minHeight: 60, alignment: .leading)
                }
                StatTileRow(minis: [
                    ("Z2 this wk", "\(z2MinutesThisWeek) min", nil),
                    ("Run miles", runMilesThisWeek > 0 ? runMilesThisWeek.formatted(.number.precision(.fractionLength(1...2))) : "—", nil),
                    ("Sessions", "\(sessionsThisWeek)", nil),
                ])
            }
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Mobility

struct MobilityHeadlineCard: View {
    let loggedSets: [LoggedSet]
    let bodyWeightEntries: [BodyWeightEntry]
    @Binding var selectedTab: AppTab

    private struct BenchmarkValue {
        var latest: LoggedSet
        var trend: Double?
    }

    private func value(for exerciseID: String) -> BenchmarkValue? {
        let entries = loggedSets
            .filter { $0.exerciseID == exerciseID && $0.measurementValue != nil }
            .sorted { $0.date > $1.date }
        guard let latest = entries.first, let latestValue = latest.measurementValue else { return nil }
        let previous = entries.dropFirst().first?.measurementValue
        return BenchmarkValue(latest: latest, trend: previous.map { latestValue - $0 })
    }

    private var nextTestWeekDate: Date? {
        let position = ProgramLibrary.clock().position(on: .now)
        let weeksAway = ProgramLibrary.periodization().weeksPerCycle - position.weekInCycle
        return Calendar.mondayFirst.date(byAdding: .weekOfYear, value: weeksAway, to: Date.now.mondayWeekStart())
    }

    var body: some View {
        Card(.tile) {
            SectionLabel(text: "Mobility · ranges opening?", color: Theme.mobility)
            HStack(spacing: 6) {
                ForEach(Catalog.benchmarks, id: \.exercise.id) { benchmark in
                    if let value = value(for: benchmark.exercise.id) {
                        ExerciseDetailLink(
                            exerciseID: benchmark.exercise.id,
                            exerciseName: value.latest.exerciseName,
                            pattern: value.latest.pattern,
                            usesLoggedSets: false
                        ) {
                            StatTile(
                                label: benchmark.label,
                                value: "\(value.latest.measurementValue!.formatted(.number.precision(.fractionLength(0...1)))) \(value.latest.measurementUnit ?? "")",
                                trend: value.trend
                            )
                        }
                        .buttonStyle(.plain)
                    } else {
                        StatTile(label: benchmark.label, value: "—", trend: nil)
                    }
                }
            }
            if let nextTestWeekDate, !ProgramLibrary.isWaitingForTraining() {
                Button {
                    selectedTab = .program
                } label: {
                    Text("Next official measure: test week · \(nextTestWeekDate.formatted(.dateTime.month(.abbreviated).day()))")
                        .font(.caption2)
                        .foregroundStyle(Theme.dim)
                }
                .buttonStyle(.plain)
                .padding(.top, 4)
            }
        }
    }
}

// MARK: - Training rhythm

struct ShowingUpCard: View {
    let workoutSessions: [WorkoutSession]
    @Binding var selectedTab: AppTab

    private var weekStart: Date { Date.now.mondayWeekStart() }

    private var days: [ShowingUpDay] { showingUpDays(for: weekStart, sessions: workoutSessions) }

    private var rhythms: [TrainingRhythmSummary] {
        WorkoutCategory.allTrainingCategories.map {
            TrainingRhythmEngine.summary(category: $0, asOf: .now, sessions: workoutSessions)
        }.filter { $0.plannedThisWeek > 0 }
    }
    private var skippedActivityCount: Int {
        days.reduce(0) { $0 + $1.sessionsThatDay.reduce(0) { count, session in count + session.activityTimings.filter(\.skipped).count } }
    }

    @Environment(\.navigate) private var navigate

    var body: some View {
        Card(.tile) {
            SectionLabel(text: "Training rhythm", color: Theme.dim)
            Button {
                navigate(.showingUpDetail)
            } label: {
                VStack(alignment: .leading, spacing: 7) {
                    ForEach(rhythms, id: \.category.rawValue) { rhythm in
                        HStack {
                            Text(rhythm.category.rawValue)
                                .sessionFont(11, weight: .semibold)
                                .foregroundStyle(Theme.ink)
                            Spacer()
                            Text("\(rhythm.completedThisWeek)/\(rhythm.plannedThisWeek)")
                                .sessionMono(12, weight: .bold)
                                .foregroundStyle(rhythm.completedPlannedWeek ? Theme.beat : Theme.dim)
                            if rhythm.successfulWeekStreak > 0 {
                                Text("· \(rhythm.successfulWeekStreak) wk")
                                    .sessionFont(10)
                                    .foregroundStyle(Theme.faint)
                            }
                        }
                    }
                }
            }
            .buttonStyle(.plain)
            if skippedActivityCount > 0 {
                Button {
                    navigate(.showingUpDetail)
                } label: {
                    Text("\(skippedActivityCount) exercise\(skippedActivityCount == 1 ? "" : "s") skipped")
                        .font(.caption)
                        .foregroundStyle(Theme.dim)
                }
                .buttonStyle(.plain)
            }
            HStack(spacing: 6) {
                ForEach(days) { day in
                    if let session = day.sessionsThatDay.first {
                        Button {
                            navigate(.workoutSessionDetail(sessionID: session.id))
                        } label: {
                            WeekDotView(day: day)
                        }
                        .buttonStyle(.plain)
                    } else {
                        WeekDotView(day: day)
                    }
                }
            }
        }
    }
}

private extension WorkoutCategory {
    static let allTrainingCategories: [WorkoutCategory] = [.strength, .mobility, .cardio]
}

// `ShowingUpDayState`/`ShowingUpDay`/`showingUpDays`/`applicableDayCount`
// moved to `WorkoutFlow/ShowingUpAdherence.swift` so the
// `WorkoutWidgets` home-screen widget can compute the identical
// plan-vs-done judgment the Progress tab uses, from the same
// `WorkoutSession` rows, with no separate copy to drift.

private struct WeekDotView: View {
    let day: ShowingUpDay

    private var symbol: String {
        switch day.state {
        case .done: "checkmark"
        case .skipped: "arrow.triangle.2.circlepath"
        case .missed: "xmark"
        case .today, .upcoming, .beforeStart: "circle.fill"
        }
    }

    private var color: Color {
        Theme.color(forDay: day.state)
    }

    private var isFilled: Bool { day.state == .done }

    var body: some View {
        VStack(spacing: 3) {
            ZStack {
                Circle()
                    .strokeBorder(color, lineWidth: 1.5)
                    .background(Circle().fill(isFilled ? color : Color.clear))
                    .frame(width: 26, height: 26)
                if day.state == .today || day.state == .upcoming || day.state == .beforeStart {
                    Circle().fill(color.opacity(day.state == .today ? 1 : 0)).frame(width: 4, height: 4)
                } else {
                    Image(systemName: symbol)
                        .sessionFont(10, weight: .bold)
                        .foregroundStyle(isFilled ? Theme.bg : color)
                }
            }
            Text(day.date.formatted(.dateTime.weekday(.narrow)))
                .sessionFont(9)
                .foregroundStyle(Theme.faint)
                .textCase(.uppercase)
        }
        .frame(maxWidth: .infinity)
    }
}

// MARK: - Admin row

struct ProgressAdminRow: View {
    let bodyWeightEntries: [BodyWeightEntry]
    let workoutSessions: [WorkoutSession]
    let loggedSets: [LoggedSet]

    @Environment(\.navigate) private var navigate

    var body: some View {
        HStack(spacing: 8) {
            Button {
                navigate(.profile)
            } label: {
                adminPill(bodyWeightEntries.last.map { "Body weight \($0.weight.display(in: .current, decimals: 0))" } ?? "Body weight")
            }
            Button {
                navigate(.timingDetail)
            } label: {
                adminPill("Timing")
            }
            if !SampleData.isActive {
                Button {
                    navigate(.exportDetail)
                } label: {
                    adminPill("Export")
                }
            }
            Button {
                navigate(.allExercisesDetail)
            } label: {
                adminPill("All exercises")
            }
        }
        .buttonStyle(.plain)
    }

    private func adminPill(_ text: String) -> some View {
        Text(text)
            .sessionFont(11)
            .foregroundStyle(Theme.faint)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .overlay { Capsule().stroke(Theme.edge, lineWidth: 1) }
            .fixedSize()
    }
}
