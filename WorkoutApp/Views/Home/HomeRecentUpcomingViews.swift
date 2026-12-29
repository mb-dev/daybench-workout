import SwiftUI
import WorkoutCore
import WorkoutFlow

struct RecentUpcomingWorkoutsCard: View {
    let sessions: [WorkoutSession]
    let cardioLogs: [CardioSessionLog]
    let upcomingWorkouts: [ScheduledWorkoutOccurrence]
    /// The engine clock's now, so "Tomorrow" means the same everywhere.
    var today: Date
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
                CardHeader(title: "Recent and next")

                VStack(spacing: 8) {
                    if recentItems.isEmpty {
                        Text("No workouts logged yet.")
                            .font(.caption)
                            .foregroundStyle(Theme.dim)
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
                        Text("Next")
                            .sessionFont(13, weight: .semibold)
                            .foregroundStyle(Theme.dim)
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
                .foregroundStyle(session.isComplete ? Theme.beat : Theme.dim)
                .frame(width: 22)
            VStack(alignment: .leading, spacing: 2) {
                Text(session.displayName)
                    .font(.subheadline)
                    .fontWeight(.semibold)
                Text(session.date.formatted(date: .abbreviated, time: .shortened))
                    .font(.caption2)
                    .foregroundStyle(Theme.dim)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 2) {
                Text(session.isComplete ? "Done" : "In progress")
                    .font(.caption)
                    .fontWeight(.semibold)
                    .foregroundStyle(session.isComplete ? Theme.beat : Theme.dim)
                Text(HomeSessionDisplay.compactDetail(for: session))
                    .font(.caption2)
                    .foregroundStyle(Theme.dim)
                    .monospacedDigit()
            }
            Image(systemName: "chevron.right")
                .font(.caption2)
                .foregroundStyle(Theme.faint)
        }
        .padding(.vertical, 4)
    }

    private func recentCardioRow(_ log: CardioSessionLog) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "heart.circle.fill")
                .foregroundStyle(Theme.dim)
                .frame(width: 22)
            VStack(alignment: .leading, spacing: 2) {
                Text(log.displayName)
                    .font(.subheadline)
                    .fontWeight(.semibold)
                Text(log.date.formatted(date: .abbreviated, time: .shortened))
                    .font(.caption2)
                    .foregroundStyle(Theme.dim)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 2) {
                Text("Done")
                    .font(.caption)
                    .fontWeight(.semibold)
                    .foregroundStyle(Theme.beat)
                Text(HomeSessionDisplay.cardioLogDetail(for: log))
                    .font(.caption2)
                    .foregroundStyle(Theme.dim)
                    .monospacedDigit()
            }
            Image(systemName: "chevron.right")
                .font(.caption2)
                .foregroundStyle(Theme.faint)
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
                .foregroundStyle(Theme.frame)
                .frame(width: 24, height: 24)
                .background(index == 0 && dayOff == nil ? Theme.categoryColor(plan.category) : Theme.dim.opacity(0.55))
                .clipShape(Circle())
            VStack(alignment: .leading, spacing: 2) {
                Text(dayOff == nil ? plan.dayName : "No workout")
                    .font(.subheadline)
                    .fontWeight(index == 0 ? .semibold : .regular)
                HStack(spacing: 4) {
                    Text("\(dateLabel(for: occurrence.date)) · \(dayOff ?? workoutDetailText(for: plan))")
                        .font(.caption2)
                        .foregroundStyle(Theme.dim)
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
                .foregroundStyle(Theme.faint)
        }
        .padding(.vertical, 6)
        .padding(.horizontal, 10)
        .background(index == 0 && dayOff == nil ? Theme.categoryColor(plan.category).opacity(0.08) : Color.clear)
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }

    private func dateLabel(for date: Date) -> String {
        let word = TodayOffer.dayWord(date, from: today)
        return word.prefix(1).uppercased() + word.dropFirst()
    }

    private func workoutDetailText(for plan: SessionPlan) -> String {
        let stations = plan.stationLineup
        if !stations.isEmpty {
            return stations
                .compactMap { $0.exerciseID.flatMap { Catalog.exercise(id: $0)?.pattern } }
                .joined(separator: " · ")
        }
        let timedExerciseIDs = plan.timedExerciseIDs
        if !timedExerciseIDs.isEmpty, plan.category == .cardio {
            let totalSeconds = timedExerciseIDs.reduce(0) { total, id in
                total + (Catalog.exercise(id: id)?.durationSeconds ?? 0)
            }
            return [totalSeconds.durationText, plan.cardioNoun].compactMap { $0 }.joined(separator: " ")
        }
        return plan.lineupNames.prefix(2).joined(separator: " · ")
    }
}
