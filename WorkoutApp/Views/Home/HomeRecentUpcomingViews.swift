import SwiftUI
import WorkoutCore
import WorkoutFlow

struct RecentUpcomingWorkoutsCard: View {
    let sessions: [WorkoutSession]
    let cardioLogs: [CardioSessionLog]
    let upcomingWorkouts: [ScheduledWorkoutOccurrence]
    var sessionVM: SessionEngine
    var overrideStore: WorkoutOccurrenceOverrideStore = .shared

    @Environment(\.navigate) private var navigate

    private enum RecentWorkoutItem: Identifiable {
        case session(WorkoutSession)
        case standaloneCardio(CardioSessionLog)

        var id: String {
            switch self {
            case .session(let session):
                "session-\(session.id)"
            case .standaloneCardio(let log):
                "cardio-\(log.id)"
            }
        }

        var date: Date {
            switch self {
            case .session(let session):
                session.date
            case .standaloneCardio(let log):
                log.date
            }
        }
    }

    private var recentItems: [RecentWorkoutItem] {
        let sessionItems = sessions.map(RecentWorkoutItem.session)
        let standaloneCardioItems = HomeSessionDisplay
            .standaloneCardioLogs(from: cardioLogs)
            .map(RecentWorkoutItem.standaloneCardio)
        return Array((sessionItems + standaloneCardioItems).sorted { $0.date > $1.date }.prefix(3))
    }

    var body: some View {
        Card(.tile) {
            VStack(alignment: .leading, spacing: 12) {
                CardHeader(title: "Recent & Upcoming", subtitle: "Latest sessions and scheduled program")

                VStack(spacing: 8) {
                    if recentItems.isEmpty {
                        Text("No workouts logged yet.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    } else {
                        ForEach(recentItems) { item in
                            recentItemLink(item)
                        }
                    }
                }

                if !upcomingWorkouts.isEmpty {
                    Divider()

                    VStack(alignment: .leading, spacing: 8) {
                        Text("Upcoming Workouts")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .textCase(.uppercase)
                        ForEach(Array(upcomingWorkouts.enumerated()), id: \.element.id) { index, occurrence in
                            Button {
                                navigate(.upcomingWorkoutDay(date: occurrence.date))
                            } label: {
                                upcomingRow(occurrence, index: index)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func recentItemLink(_ item: RecentWorkoutItem) -> some View {
        switch item {
        case .session(let session):
            Button {
                navigate(.workoutSessionDetail(sessionID: session.id))
            } label: {
                recentRow(session)
            }
            .buttonStyle(.plain)
        case .standaloneCardio(let log):
            Button {
                navigate(.cardioSessionLogDetail(logID: log.id))
            } label: {
                recentCardioRow(log)
            }
            .buttonStyle(.plain)
        }
    }

    private func recentRow(_ session: WorkoutSession) -> some View {
        let isActive = sessionVM.isActiveSessionRow(session)
        return HStack(spacing: 10) {
            Image(systemName: session.isComplete ? "checkmark.circle.fill" : (isActive ? "play.circle.fill" : "circle"))
                .foregroundStyle(session.isComplete ? .green : (isActive ? .blue : .orange))
                .frame(width: 22)
            VStack(alignment: .leading, spacing: 2) {
                Text(session.workoutName)
                    .font(.subheadline)
                    .fontWeight(.semibold)
                    .lineLimit(1)
                Text(session.date.formatted(date: .abbreviated, time: .shortened))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 2) {
                Text(session.isComplete ? "Complete" : "In Progress")
                    .font(.caption)
                    .fontWeight(.semibold)
                    .foregroundStyle(session.isComplete ? .green : (isActive ? .blue : .orange))
                Text(HomeSessionDisplay.compactDetail(for: session))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            Image(systemName: "chevron.right")
                .font(.caption2)
                .foregroundStyle(.tertiary)
        }
        .padding(.vertical, 4)
    }

    private func recentCardioRow(_ log: CardioSessionLog) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "heart.circle.fill")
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
                Text("Complete")
                    .font(.caption)
                    .fontWeight(.semibold)
                    .foregroundStyle(.green)
                Text(HomeSessionDisplay.cardioLogDetail(for: log))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            Image(systemName: "chevron.right")
                .font(.caption2)
                .foregroundStyle(.tertiary)
        }
        .padding(.vertical, 4)
    }

    private func upcomingRow(_ occurrence: ScheduledWorkoutOccurrence, index: Int) -> some View {
        let plan = occurrence.plan
        let dayOff = occurrence.dayOffReason
        return HStack(spacing: 10) {
            Image(systemName: dayOff == nil ? plan.category.programIconName : "moon.zzz.fill")
                .font(.caption)
                .fontWeight(.bold)
                .foregroundStyle(.white)
                .frame(width: 24, height: 24)
                .background(index == 0 && dayOff == nil ? Theme.categoryColor(plan.category) : Color.secondary.opacity(0.55))
                .clipShape(Circle())
            VStack(alignment: .leading, spacing: 2) {
                Text(dayOff == nil ? plan.name : "No workout")
                    .font(.subheadline)
                    .fontWeight(index == 0 ? .semibold : .regular)
                HStack(spacing: 4) {
                    Text("\(dateLabel(for: occurrence.date)) - \(dayOff ?? workoutDetailText(for: plan))")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    if dayOff == nil, overrideStore.occurrence(for: occurrence.date) != nil {
                        Image(systemName: "slider.horizontal.3")
                            .font(.caption2)
                            .foregroundStyle(Theme.dim)
                    }
                }
            }
            Spacer()
            Image(systemName: "chevron.right")
                .font(.caption2)
                .foregroundStyle(.tertiary)
        }
        .padding(.vertical, 6)
        .padding(.horizontal, 10)
        .background(index == 0 && dayOff == nil ? Theme.categoryColor(plan.category).opacity(0.08) : Color.clear)
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }

    private func dateLabel(for date: Date) -> String {
        let calendar = Calendar.mondayFirst
        if calendar.isDateInToday(date) {
            return "Today"
        }
        if let tomorrow = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: .now)),
           calendar.isDate(date, inSameDayAs: tomorrow) {
            return "Tomorrow"
        }
        return date.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())
    }

    private func workoutDetailText(for plan: SessionPlan) -> String {
        let stations = plan.stationLineup
        if !stations.isEmpty {
            return stations
                .compactMap { $0.exerciseID.flatMap { Catalog.exercise(id: $0)?.pattern } }
                .joined(separator: " - ")
        }
        let timedExerciseIDs = plan.timedExerciseIDs
        if !timedExerciseIDs.isEmpty, plan.category == .cardio {
            let totalSeconds = timedExerciseIDs.reduce(0) { total, id in
                total + (Catalog.exercise(id: id)?.durationSeconds ?? 0)
            }
            return [totalSeconds.durationText, plan.cardioNoun].compactMap { $0 }.joined(separator: " ")
        }
        return plan.lineupNames.prefix(2).joined(separator: " - ")
    }
}
