import SwiftUI
import WorkoutCore
import WorkoutFlow

struct WeekActivity: View {
    let sessions: [WorkoutSession]
    let cardioLogs: [CardioSessionLog]
    /// The engine clock's "now", so the strip and the Today card can
    /// never disagree about which week it is.
    let today: Date

    @Environment(\.navigate) private var navigate

    private let dayLabels = ["M", "T", "W", "T", "F", "S", "S"]
    private let columns = Array(repeating: GridItem(.flexible(), spacing: 6), count: 7)

    private var weekDates: [Date] {
        let calendar = Calendar.mondayFirst
        let start = today.mondayWeekStart(using: calendar)
        return (0..<7).compactMap { calendar.date(byAdding: .day, value: $0, to: start) }
    }

    private var sessionsByDay: [Date: [WorkoutSession]] {
        let calendar = Calendar.mondayFirst
        return Dictionary(grouping: sessions.filter(\.isPrimaryProgramSession)) { calendar.startOfDay(for: $0.date) }
    }

    private var cardioLogsByDay: [Date: [CardioSessionLog]] {
        let calendar = Calendar.mondayFirst
        return Dictionary(grouping: cardioLogs) { calendar.startOfDay(for: $0.date) }
    }

    private var weekStart: Date {
        today.mondayWeekStart(using: .mondayFirst)
    }

    private var weekEnd: Date {
        Calendar.mondayFirst.date(byAdding: .day, value: 7, to: weekStart) ?? weekStart.addingTimeInterval(7 * 24 * 60 * 60)
    }

    private var weekConditioningSeconds: Int {
        cardioLogs
            .filter { $0.date >= weekStart && $0.date < weekEnd }
            .reduce(0) { $0 + $1.conditioningDurationSeconds }
    }

    var body: some View {
        Card(.tile) {
            VStack(alignment: .leading, spacing: 10) {
                CardHeader(
                    title: "This Week",
                    subtitle: "\(weekWorkoutCount) workout\(weekWorkoutCount == 1 ? "" : "s") - \(weekConditioningSeconds.minutesText) conditioning"
                )
                LazyVGrid(columns: columns, spacing: 8) {
                    ForEach(Array(zip(dayLabels, weekDates)), id: \.1) { label, date in
                        let dayStart = Calendar.mondayFirst.startOfDay(for: date)
                        let daySessions = sessionsByDay[dayStart] ?? []
                        let dayCardioLogs = cardioLogsByDay[dayStart] ?? []
                        Button {
                            navigate(.workoutDayDetail(date: date))
                        } label: {
                            WeekDayCell(
                                label: label,
                                date: date,
                                isToday: Calendar.current.isDate(date, inSameDayAs: today),
                                workoutCount: daySessions.count + HomeSessionDisplay.standaloneCardioLogs(from: dayCardioLogs).count
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }
                .frame(maxWidth: .infinity)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var weekWorkoutCount: Int {
        weekDates.reduce(0) { total, date in
            let dayStart = Calendar.mondayFirst.startOfDay(for: date)
            let daySessions = sessionsByDay[dayStart] ?? []
            let dayCardioLogs = cardioLogsByDay[dayStart] ?? []
            return total + daySessions.count + HomeSessionDisplay.standaloneCardioLogs(from: dayCardioLogs).count
        }
    }
}

struct WeekDayCell: View {
    let label: String
    let date: Date
    let isToday: Bool
    let workoutCount: Int

    var body: some View {
        VStack(spacing: 5) {
            Text(label)
                .font(.caption2)
                .fontWeight(isToday ? .bold : .regular)
                .foregroundStyle(isToday ? Theme.ink : Color.secondary)
            Circle()
                .fill(workoutCount > 0 ? Theme.ink : Color.secondary.opacity(0.18))
                .frame(width: 30, height: 30)
                .overlay {
                    if workoutCount > 0 {
                        Text("\(workoutCount)")
                            .font(.caption2)
                            .fontWeight(.bold)
                            .foregroundStyle(Theme.frame)
                            .monospacedDigit()
                    }
                }
            Text(date.formatted(.dateTime.day()))
                .font(.caption2)
                .foregroundStyle(.secondary)
                .monospacedDigit()
        }
        .frame(maxWidth: .infinity, minHeight: 68)
        .padding(.vertical, 6)
        .background(isToday ? Theme.ink.opacity(0.08) : Color.clear)
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .contentShape(RoundedRectangle(cornerRadius: 8))
    }
}

struct WorkoutDayDetailView: View {
    let date: Date
    let sessions: [WorkoutSession]
    let cardioLogs: [CardioSessionLog]
    var sessionVM: SessionEngine

    @Environment(\.navigate) private var navigate

    private var sortedSessions: [WorkoutSession] {
        sessions.sorted { $0.date > $1.date }
    }

    private var sortedStandaloneCardioLogs: [CardioSessionLog] {
        HomeSessionDisplay.standaloneCardioLogs(from: cardioLogs).sorted { $0.date > $1.date }
    }

    private var workoutCount: Int {
        sessions.count + sortedStandaloneCardioLogs.count
    }

    private var totalDurationSeconds: Int {
        let sessionSeconds = sessions.reduce(0) { $0 + $1.durationSeconds }
        let standaloneSeconds = sortedStandaloneCardioLogs.reduce(0) { $0 + $1.totalDurationSeconds }
        return sessionSeconds + standaloneSeconds
    }

    private var totalHardSets: Int {
        sessions.reduce(0) { $0 + $1.hardSetCount }
    }

    private var totalMobilityExercises: Int {
        sessions.reduce(0) { $0 + $1.mobilityExerciseCount }
    }

    private var totalConditioningSeconds: Int {
        cardioLogs.reduce(0) { $0 + $1.conditioningDurationSeconds }
    }

    private var averageHeartRate: Double? {
        let values = sessions.compactMap(\.averageHeartRate)
            + sortedStandaloneCardioLogs.compactMap(\.averageHeartRate)
        guard !values.isEmpty else { return nil }
        return values.reduce(0, +) / Double(values.count)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                // One left-aligned title for this pushed screen (the nav
                // title below stays empty so the back chevron survives).
                VStack(alignment: .leading, spacing: 2) {
                    Text(date.formatted(.dateTime.weekday(.wide).month(.abbreviated).day()))
                        .font(.title2)
                        .fontWeight(.bold)
                        .foregroundStyle(Theme.ink)
                    Text("\(workoutCount) workout\(workoutCount == 1 ? "" : "s")")
                        .font(.caption)
                        .foregroundStyle(Theme.dim)
                }

                Card(.tile) {
                    VStack(alignment: .leading, spacing: 12) {
                        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], alignment: .leading, spacing: 12) {
                            MetricCell(label: "Duration", value: totalDurationSeconds.durationText)
                            MetricCell(label: "Conditioning", value: totalConditioningSeconds.minutesText)
                            if totalHardSets > 0 {
                                MetricCell(label: "Hard Sets", value: "\(totalHardSets)")
                            }
                            if totalMobilityExercises > 0 {
                                MetricCell(label: "Mobility", value: "\(totalMobilityExercises)")
                            }
                            if let averageHeartRate {
                                MetricCell(label: "Avg HR", value: "\(averageHeartRate.formatted(.number.precision(.fractionLength(0...0)))) bpm")
                            }
                        }
                    }
                }

                Card(.tile) {
                    VStack(alignment: .leading, spacing: 12) {
                        CardHeader(title: "Workouts")
                        if sortedSessions.isEmpty && sortedStandaloneCardioLogs.isEmpty {
                            Text("No workouts logged.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .frame(maxWidth: .infinity, minHeight: 96, alignment: .center)
                        } else {
                            ForEach(sortedSessions, id: \.id) { session in
                                Button {
                                    navigate(.workoutSessionDetail(sessionID: session.id))
                                } label: {
                                    workoutRow(session)
                                }
                                .buttonStyle(.plain)
                            }
                            ForEach(sortedStandaloneCardioLogs, id: \.id) { log in
                                Button {
                                    navigate(.cardioSessionLogDetail(logID: log.id))
                                } label: {
                                    standaloneCardioRow(log)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
            }
            .padding()
        }
        .background(Theme.bg)
        .preferredColorScheme(.dark)
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func workoutRow(_ session: WorkoutSession) -> some View {
        let category = WorkoutCategory(rawValue: session.workoutCategoryRawValue) ?? .strength
        let isActive = sessionVM.isActiveSessionRow(session)
        return HStack(spacing: 10) {
            Image(systemName: session.isComplete ? "checkmark.circle.fill" : (isActive ? "play.circle.fill" : "circle"))
                .foregroundStyle(session.isComplete ? .green : (isActive ? .blue : .orange))
                .frame(width: 22)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Chip(text: category.rawValue, color: Theme.categoryColor(category))
                    Text(session.date.formatted(date: .omitted, time: .shortened))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                Text(session.workoutName)
                    .font(.subheadline)
                    .fontWeight(.semibold)
                    .lineLimit(1)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 2) {
                Text(session.durationSeconds > 0 ? session.durationSeconds.durationText : "-")
                    .font(.subheadline)
                    .fontWeight(.semibold)
                    .monospacedDigit()
                Text(isActive ? "In Progress" : HomeSessionDisplay.compactDetail(for: session))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            Image(systemName: "chevron.right")
                .font(.caption2)
                .foregroundStyle(.tertiary)
        }
        .padding(.vertical, 8)
    }

    private func standaloneCardioRow(_ log: CardioSessionLog) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "heart.circle.fill")
                .foregroundStyle(.orange)
                .frame(width: 22)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Chip(text: WorkoutCategory.cardio.rawValue, color: Theme.categoryColor(.cardio))
                    Text(log.source.rawValue)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                Text(log.workoutName)
                    .font(.subheadline)
                    .fontWeight(.semibold)
                    .lineLimit(1)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 2) {
                Text(log.totalDurationSeconds.durationText)
                    .font(.subheadline)
                    .fontWeight(.semibold)
                    .monospacedDigit()
                Text(HomeSessionDisplay.cardioLogDetail(for: log))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            Image(systemName: "chevron.right")
                .font(.caption2)
                .foregroundStyle(.tertiary)
        }
        .padding(.vertical, 8)
    }
}

/// Weekly mobility minutes per body region (v3), with the one-tap
/// two-minute hold underneath. Numbers are the log's: only held seconds
/// the athlete recorded count, never the schedule. Goal regions arrive
/// first from `regionDoses` and get the stronger bar.
struct MobilityMinutesCard: View {
    let doses: [RegionDose]
    /// The resolved two-minute hold; `nil` while a session is in flight
    /// (the Session tab owns that state), which hides the button only.
    let breakPlan: SessionPlan?
    /// Display name of the region that hold targets.
    let breakRegionName: String
    var engine: SessionEngine
    @Binding var selectedTab: AppTab

    var body: some View {
        Card(.tile) {
            VStack(alignment: .leading, spacing: 12) {
                CardHeader(title: "Mobility minutes this week", subtitle: "Minutes held, toward each weekly target")
                VStack(spacing: 10) {
                    ForEach(doses) { dose in
                        RegionDoseRow(dose: dose)
                    }
                }
                if let breakPlan {
                    // The same start path as every Home session card:
                    // `WorkoutStartButton` -> `engine.start(plan:)`. The
                    // plan's `movement_break` purpose is what keeps the log
                    // from counting it as a workout.
                    WorkoutStartButton(
                        plan: breakPlan,
                        engine: engine,
                        selectedTab: $selectedTab,
                        title: "Two-minute hold · \(breakRegionName)",
                        isProminent: false
                    )
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct RegionDoseRow: View {
    let dose: RegionDose

    private var barColor: Color {
        if dose.isMet { return Theme.beat }
        return dose.isGoal ? Theme.mobility : Theme.dim
    }

    /// Whole minutes, rounded down so a row never reads as met before it
    /// is; anything logged under a minute shows "<1" rather than 0.
    private var loggedText: String {
        switch dose.secondsLogged {
        case ..<1: "0"
        case 1..<60: "<1"
        default: "\(dose.secondsLogged / 60)"
        }
    }

    private var summary: String { "\(loggedText) / \(dose.targetSeconds / 60) min" }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text(dose.displayName)
                    .sessionFont(13, weight: dose.isGoal ? .semibold : .regular)
                    .foregroundStyle(dose.isGoal ? Theme.ink : Theme.dim)
                if dose.isMet {
                    Image(systemName: "checkmark.circle.fill")
                        .sessionFont(12)
                        .foregroundStyle(Theme.beat)
                }
                Spacer(minLength: 8)
                Text(summary)
                    .sessionMono(12, weight: dose.isGoal ? .semibold : .regular)
                    .foregroundStyle(dose.isMet ? Theme.beat : Theme.dim)
            }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Theme.edge)
                    Capsule()
                        .fill(barColor)
                        .frame(width: geo.size.width * dose.fraction)
                }
            }
            .frame(height: dose.isGoal ? 6 : 4)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(dose.displayName)
        .accessibilityValue("\(summary)\(dose.isMet ? ", target met" : "")")
    }
}
