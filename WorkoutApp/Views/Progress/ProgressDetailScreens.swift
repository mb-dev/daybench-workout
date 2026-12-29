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
                    SectionLabel(text: "Lifts")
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
                        moreRow(title: "Volume balance", subtitle: "Sets per kind of lift, each week")
                    }
                    .buttonStyle(.plain)
                    Button {
                        navigate(.loadedDurationDetail)
                    } label: {
                        moreRow(title: "Carries and holds", subtitle: "Weight and time")
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding()
        }
        .screenBar("Strength")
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
                Text(mini.isStalled ? "\(mini.exerciseName) · no progress in 2 workouts" : mini.exerciseName)
                    .sessionFont(10)
                    .foregroundStyle(mini.isStalled ? Theme.matched : Theme.faint)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 0) {
                Text("\(mini.valueText) \(unit.label)").sessionMono(13, weight: .bold).foregroundStyle(Theme.ink)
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
                ScreenHeader(title: "Volume balance")
                PatternVolumeBalanceChart(loggedSets: loggedSets)
            }
            .padding()
        }
        .screenBar("Volume balance")
    }
}

struct LoadedDurationDetailView: View {
    let loggedSets: [LoggedSet]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                ScreenHeader(title: "Carries and holds")
                LoadedDurationChart(loggedSets: loggedSets)
            }
            .padding()
        }
        .screenBar("Carries and holds")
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
                ScreenHeader(title: "Easy cardio")
                RunningDistanceCard(logs: cardioLogs)
                CardioAerobicBaseChart(logs: cardioLogs)
                ConditioningMinutesCard(logs: cardioLogs)
                CardioRideChart(logs: cardioLogs)
            }
            .padding()
        }
        .screenBar("Easy cardio")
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
        let start = weeks.first?.weekStart ?? .distantPast
        return workoutSessions
            .filter { $0.date >= start }
            .sorted { $0.date > $1.date }
            .flatMap { session in
                session.skippedExerciseNames.map { name in
                    SkippedItem(id: "\(session.id)-\(name)", label: name, workoutName: session.displayName, date: session.date)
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
                ScreenHeader(title: "Workouts done")
                Card(.tile) {
                    SectionLabel(text: "This week · rest days never count against you")
                    ForEach(rhythms, id: \.category.rawValue) { rhythm in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(rhythm.category.rawValue)
                                    .sessionFont(13, weight: .semibold)
                                    .foregroundStyle(Theme.ink)
                                if let percent = rhythm.fourWeekPercent {
                                    Text("\(percent)% over 4 weeks")
                                        .sessionFont(12)
                                        .foregroundStyle(Theme.faint)
                                }
                            }
                            Spacer()
                            VStack(alignment: .trailing, spacing: 2) {
                                Text("\(rhythm.completedThisWeek) of \(rhythm.plannedThisWeek)")
                                    .sessionMono(13, weight: .bold)
                                    .foregroundStyle(rhythm.completedPlannedWeek ? Theme.beat : Theme.ink)
                                if let text = rhythm.rhythmText {
                                    Text(text)
                                        .sessionFont(11)
                                        .foregroundStyle(Theme.beat)
                                }
                            }
                        }
                        .padding(.vertical, 5)
                    }
                }
                Card(.tile) {
                    SectionLabel(text: "Last 4 weeks")
                    ForEach(weeks) { week in
                        HStack(spacing: 8) {
                            Text(week.weekStart.formatted(.dateTime.month(.abbreviated).day()))
                                .sessionMono(10)
                                .foregroundStyle(Theme.faint)
                                .frame(minWidth: 44, alignment: .leading)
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
                            Text("\(week.doneCount) of \(week.applicableCount)")
                                .sessionMono(11)
                                .foregroundStyle(Theme.dim)
                                .frame(minWidth: 44, alignment: .trailing)
                        }
                        .padding(.vertical, 3)
                    }
                    HStack(spacing: 10) {
                        legend(color: Theme.beat, text: "done")
                        legend(color: Theme.matched, text: "done, some skipped")
                        legend(color: Theme.missed, text: "missed")
                    }
                    .padding(.top, 6)
                }

                Card(.tile) {
                    SectionLabel(text: "Skipped exercises · last 4 weeks")
                    if skippedItems.isEmpty {
                        Text("Nothing skipped.")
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
                                    .sessionFont(11, weight: .bold)
                                    .tracking(0.4)
                                    .foregroundStyle(Theme.dim)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 2)
                                    .overlay { Capsule().stroke(Theme.edge, lineWidth: 1) }
                            }
                            .padding(.vertical, 4)
                        }
                    }
                }
            }
            .padding()
        }
        .screenBar("Workouts done")
    }

    private func gridDot(_ day: ShowingUpDay) -> some View {
        let color = Theme.color(forDay: day.state)
        let (symbol, filled): (String, Bool) = {
            switch day.state {
            case .done: return ("checkmark", true)
            case .skipped: return ("asterisk", false)
            case .missed: return ("xmark", false)
            case .today: return ("circle.fill", false)
            case .upcoming, .beforeStart, .rest: return ("circle", false)
            }
        }()
        return ZStack {
            Circle()
                .strokeBorder(color, lineWidth: 1.5)
                .background(Circle().fill(filled ? color : Color.clear))
                .frame(width: 22, height: 22)
            if ![.upcoming, .beforeStart, .rest].contains(day.state) {
                Image(systemName: symbol)
                    .sessionFont(11, weight: .bold)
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
        .screenBar("Timing")
    }
}

struct ExportDetailView: View {
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                ScreenHeader(title: "Computer and coach")
                Card(.tile) {
                    ComputerSection()
                }
            }
            .padding()
        }
        .screenBar("Computer and coach")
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
        .screenBar("Exercises")
    }
}
