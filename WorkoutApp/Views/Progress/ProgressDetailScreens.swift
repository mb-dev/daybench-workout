import SwiftUI
import WorkoutCore
import WorkoutFlow

/// The Progress tab's "one tap deep" destinations (interaction contract,
/// `06-progress-tab.html`'s CHOSEN note) — every existing chart survives
/// unrewritten inside these, just regrouped behind a headline card
/// instead of stacked in the main scroll.

/// Strength card → the all-pattern e1RM chart, a row per main lift
/// pattern (tap → `PatternDetailView`, unchanged), and a "More" section
/// pushing to the volume-balance/loaded-duration charts — matches
/// `08-progress-children.html` F1's structure (chart, rows, More),
/// rather than stacking every chart inline the way the old tab did.
struct StrengthDetailView: View {
    let loggedSets: [LoggedSet]
    let bodyWeightEntries: [BodyWeightEntry]
    let waveExerciseIDs: Set<String>
    private let unit = WeightUnit.current

    @Environment(\.navigate) private var navigate

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                ScreenHeader(title: "Strength")
                PatternStrengthChart(
                    loggedSets: loggedSets,
                    bodyWeightEntries: bodyWeightEntries,
                    waveExerciseIDs: waveExerciseIDs
                )

                Card(.tile) {
                    SectionLabel(text: "Patterns · tap for detail")
                    ForEach(mainLiftMinis(
                        loggedSets: loggedSets,
                        bodyWeightEntries: bodyWeightEntries,
                        waveExerciseIDs: waveExerciseIDs
                    )) { mini in
                        Button {
                            navigate(.patternDetail(patternID: patternID(for: mini.label), pattern: mini.label))
                        } label: {
                            patternRow(mini)
                        }
                        .buttonStyle(.plain)
                    }
                }

                Card(.tile) {
                    SectionLabel(text: "More")
                    Button {
                        navigate(.volumeBalanceDetail)
                    } label: {
                        moreRow(title: "Volume balance", subtitle: "sets per pattern per week")
                    }
                    .buttonStyle(.plain)
                    Button {
                        navigate(.loadedDurationDetail)
                    } label: {
                        moreRow(title: "Loaded duration", subtitle: "carries + holds")
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding()
        }
        .background(Theme.bg)
        .preferredColorScheme(.dark)
        .navigationTitle("")
    }

    private func patternID(for label: String) -> String {
        switch label {
        case "Hinge": "hinge"
        case "Push": "horizontal-push"
        case "Pull": "vertical-pull"
        case "Squat": "squat"
        default: label.lowercased()
        }
    }

    private func patternRow(_ mini: MainLiftMini) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(mini.label).sessionFont(13, weight: .semibold).foregroundStyle(Theme.ink)
                Text(mini.isStalled ? "\(mini.exerciseName) · stalled ×2" : mini.exerciseName)
                    .sessionFont(10)
                    .foregroundStyle(mini.isStalled ? Theme.matched : Theme.faint)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 0) {
                Text(mini.valueText).sessionMono(13, weight: .bold).foregroundStyle(Theme.ink)
            }
            if let trend = mini.trend {
                Text(trend > 0 ? "▲\(Int(trend))" : (trend < 0 ? "▼\(Int(-trend))" : "→"))
                    .sessionMono(11, weight: .bold)
                    .foregroundStyle(trend > 0 ? Theme.beat : (trend < 0 ? Theme.matched : Theme.faint))
                    .frame(width: 34, alignment: .trailing)
            }
            Image(systemName: "chevron.right").font(.caption2).foregroundStyle(Theme.faint)
        }
        .padding(.vertical, 6)
    }

    private func moreRow(title: String, subtitle: String) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).sessionFont(13, weight: .semibold).foregroundStyle(Theme.ink)
                Text(subtitle).sessionFont(10).foregroundStyle(Theme.faint)
            }
            Spacer()
            Image(systemName: "chevron.right").font(.caption2).foregroundStyle(Theme.faint)
        }
        .padding(.vertical, 6)
    }
}

struct VolumeBalanceDetailView: View {
    let loggedSets: [LoggedSet]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                ScreenHeader(title: "Volume Balance")
                PatternVolumeBalanceChart(loggedSets: loggedSets)
            }
            .padding()
        }
        .background(Theme.bg)
        .preferredColorScheme(.dark)
        .navigationTitle("")
    }
}

struct LoadedDurationDetailView: View {
    let loggedSets: [LoggedSet]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                ScreenHeader(title: "Loaded Duration")
                LoadedDurationChart(loggedSets: loggedSets)
            }
            .padding()
        }
        .background(Theme.bg)
        .preferredColorScheme(.dark)
        .navigationTitle("")
    }
}

/// Aerobic base card → watts@130 trend, weekly Z2 minutes, ride list —
/// the headline, the "Z2 this wk" mini, and the "Rides" mini all land
/// here; the screen just scrolls to whichever section is relevant.
struct CardioDetailView: View {
    let cardioLogs: [CardioSessionLog]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                ScreenHeader(title: "Aerobic Base")
                RunningDistanceCard(logs: cardioLogs)
                CardioAerobicBaseChart(logs: cardioLogs)
                ConditioningMinutesCard(logs: cardioLogs)
                CardioRideChart(logs: cardioLogs)
            }
            .padding()
        }
        .background(Theme.bg)
        .preferredColorScheme(.dark)
        .navigationTitle("")
    }
}

/// Training-rhythm headline / skipped-exercises delta → one merged screen
/// (`08-progress-children.html` F5): a 4-week plan-vs-done grid (done /
/// done-with-skips / missed / today, skips always visible rather than
/// counted as done) plus the skipped-work list below it.
struct ShowingUpDetailView: View {
    let workoutSessions: [WorkoutSession]

    @Environment(\.navigate) private var navigate

    private struct WeekRow: Identifiable {
        var id: Date { weekStart }
        var weekStart: Date
        var days: [ShowingUpDay]
        var doneCount: Int
        var applicableCount: Int
    }

    private var weeks: [WeekRow] {
        let calendar = Calendar.mondayFirst
        let thisWeekStart = Date.now.mondayWeekStart()
        return (0..<4).compactMap { offset -> WeekRow? in
            guard let weekStart = calendar.date(byAdding: .weekOfYear, value: -offset, to: thisWeekStart) else { return nil }
            let days = showingUpDays(for: weekStart, sessions: workoutSessions)
            let doneCount = days.filter { $0.state == .done || $0.state == .skipped }.count
            return WeekRow(weekStart: weekStart, days: days, doneCount: doneCount, applicableCount: applicableDayCount(days))
        }
        .reversed()
    }

    private struct SkippedItem: Identifiable {
        var id: String
        var label: String
        var workoutName: String
        var date: Date
    }

    private var skippedItems: [SkippedItem] {
        workoutSessions
            .sorted { $0.date > $1.date }
            .flatMap { session in
                session.activityTimings.filter(\.skipped).map { timing in
                    SkippedItem(id: timing.id, label: timing.label, workoutName: session.workoutName, date: session.date)
                }
            }
    }

    private var rhythms: [TrainingRhythmSummary] {
        [WorkoutCategory.strength, .mobility, .cardio].map {
            TrainingRhythmEngine.summary(category: $0, asOf: .now, sessions: workoutSessions)
        }.filter { $0.plannedThisWeek > 0 }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                ScreenHeader(title: "Training Rhythm")
                Card(.tile) {
                    SectionLabel(text: "Plan-aware · recovery days never break rhythm")
                    ForEach(rhythms, id: \.category.rawValue) { rhythm in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(rhythm.category.rawValue)
                                    .sessionFont(13, weight: .semibold)
                                    .foregroundStyle(Theme.ink)
                                Text("\(Int((rhythm.rollingFourWeekCompletionRate * 100).rounded()))% over 4 weeks")
                                    .sessionFont(10)
                                    .foregroundStyle(Theme.faint)
                            }
                            Spacer()
                            VStack(alignment: .trailing, spacing: 2) {
                                Text("\(rhythm.completedThisWeek) of \(rhythm.plannedThisWeek)")
                                    .sessionMono(13, weight: .bold)
                                    .foregroundStyle(rhythm.completedPlannedWeek ? Theme.beat : Theme.ink)
                                if let text = rhythm.rhythmText {
                                    Text(text)
                                        .sessionFont(9)
                                        .foregroundStyle(Theme.beat)
                                }
                            }
                        }
                        .padding(.vertical, 5)
                    }
                }
                Card(.tile) {
                    SectionLabel(text: "Activity calendar · tap a dot for the day")
                    ForEach(weeks) { week in
                        HStack(spacing: 8) {
                            Text(week.weekStart.formatted(.dateTime.month(.abbreviated).day()))
                                .sessionMono(10)
                                .foregroundStyle(Theme.faint)
                                .frame(width: 36, alignment: .leading)
                            HStack(spacing: 6) {
                                ForEach(week.days) { day in
                                    if let session = day.sessionsThatDay.first {
                                        Button {
                                            navigate(.workoutSessionDetail(sessionID: session.id))
                                        } label: {
                                            gridDot(day)
                                        }
                                        .buttonStyle(.plain)
                                    } else {
                                        gridDot(day)
                                    }
                                }
                            }
                            Text("\(week.doneCount)/\(week.applicableCount)")
                                .sessionMono(11)
                                .foregroundStyle(Theme.dim)
                                .frame(width: 30, alignment: .trailing)
                        }
                        .padding(.vertical, 3)
                    }
                    HStack(spacing: 10) {
                        legend(color: Theme.beat, text: "done")
                        legend(color: Theme.matched, text: "done w/ skips")
                        legend(color: Theme.missed, text: "missed")
                    }
                    .padding(.top, 6)
                }

                Card(.tile) {
                    SectionLabel(text: "Skipped work · last 4 weeks")
                    if skippedItems.isEmpty {
                        Text("Nothing skipped recently.")
                            .font(.caption)
                            .foregroundStyle(Theme.dim)
                    } else {
                        ForEach(skippedItems) { item in
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(item.label)
                                        .sessionFont(13, weight: .semibold)
                                        .foregroundStyle(Theme.ink)
                                    Text("\(item.date.formatted(date: .abbreviated, time: .omitted)) · \(item.workoutName)")
                                        .sessionFont(10)
                                        .foregroundStyle(Theme.faint)
                                }
                                Spacer()
                                Text("skipped")
                                    .sessionFont(9, weight: .bold)
                                    .tracking(0.4)
                                    .foregroundStyle(Theme.matched)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 2)
                                    .overlay { Capsule().stroke(Theme.matched.opacity(0.45), lineWidth: 1) }
                            }
                            .padding(.vertical, 4)
                        }
                    }
                }
            }
            .padding()
        }
        .background(Theme.bg)
        .preferredColorScheme(.dark)
        .navigationTitle("")
    }

    private func gridDot(_ day: ShowingUpDay) -> some View {
        let color = Theme.color(forDay: day.state)
        let (symbol, filled): (String, Bool) = {
            switch day.state {
            case .done: return ("checkmark", true)
            case .skipped: return ("asterisk", false)
            case .missed: return ("xmark", false)
            case .today: return ("circle.fill", false)
            case .upcoming, .beforeStart: return ("circle", false)
            }
        }()
        return ZStack {
            Circle()
                .strokeBorder(color, lineWidth: 1.5)
                .background(Circle().fill(filled ? color : Color.clear))
                .frame(width: 22, height: 22)
            if day.state != .upcoming, day.state != .beforeStart {
                Image(systemName: symbol)
                    .sessionFont(9, weight: .bold)
                    .foregroundStyle(filled ? Theme.bg : color)
            }
        }
    }

    private func legend(color: Color, text: String) -> some View {
        HStack(spacing: 4) {
            Circle().fill(color).frame(width: 6, height: 6)
            Text(text).sessionFont(10).foregroundStyle(Theme.dim)
        }
    }
}

// MARK: - Admin pill destinations

struct TimingDetailView: View {
    let sessions: [WorkoutSession]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                ScreenHeader(title: "Timing")
                SessionTimingSummary(sessions: sessions)
            }
            .padding()
        }
        .background(Theme.bg)
        .preferredColorScheme(.dark)
        .navigationTitle("")
    }
}

struct ExportDetailView: View {
    let sessions: [WorkoutSession]
    let cardioLogs: [CardioSessionLog]
    let bodyWeightEntries: [BodyWeightEntry]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                ScreenHeader(title: "Export")
                CloudExportCard(sessions: sessions, cardioLogs: cardioLogs, bodyWeightEntries: bodyWeightEntries)
            }
            .padding()
        }
        .background(Theme.bg)
        .preferredColorScheme(.dark)
        .navigationTitle("")
    }
}

struct AllExercisesDetailView: View {
    let loggedSets: [LoggedSet]
    let bodyWeightEntries: [BodyWeightEntry]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                ScreenHeader(title: "Exercises")
                ExerciseListSection(loggedSets: loggedSets, bodyWeightEntries: bodyWeightEntries)
            }
            .padding()
        }
        .background(Theme.bg)
        .preferredColorScheme(.dark)
        .navigationTitle("")
    }
}
