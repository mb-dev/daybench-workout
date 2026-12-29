import SwiftUI
import SwiftData
import WorkoutCore
import WorkoutFlow

/// "This week" — Concept C's second card (`07-program-tab.html`): one row
/// per calendar day. Completed days push to real day history; unlogged days
/// push to the planned workout detail.
/// The ✓ mark comes from a real, completed `WorkoutSession` on that date
/// — never inferred from the schedule alone, per the standing
/// history/adherence rule. Replaces `WeeklySchedule`/"Planned Week".
struct ThisWeekCard: View {
    var sessionVM: SessionEngine
    @Binding var selectedTab: AppTab
    let workoutSessions: [WorkoutSession]
    var referenceDate: Date = .now
    var overrideStore: WorkoutOccurrenceOverrideStore = .shared

    @Environment(\.navigate) private var navigate

    private var weekStart: Date { referenceDate.mondayWeekStart(using: .mondayFirst) }

    private var scheduleItems: [(date: Date, plan: SessionPlan)] {
        (0..<7).compactMap { offset in
            guard let date = Calendar.mondayFirst.date(byAdding: .day, value: offset, to: weekStart) else { return nil }
            // Resolved through the same store the marker reads, so a
            // row's exercises and its customized-day marker can never
            // disagree about whether the day is configured.
            return (date, ProgramLibrary.plan(on: date, calendar: .mondayFirst, overrides: overrideStore))
        }
    }

    /// A scheduled row is done when a workout of its category was
    /// logged that day — whichever session of that kind actually ran.
    private func hasCompletedWorkout(on date: Date, category: WorkoutCategory) -> Bool {
        TrainingLog(sessions: workoutSessions).trained(on: date, category: category)
    }

    var body: some View {
        Card(.tile) {
            SectionLabel(text: "This week")
            ForEach(scheduleItems, id: \.date) { item in
                let isComplete = hasCompletedWorkout(on: item.date, category: item.plan.category)
                let dayOff = isComplete ? nil : ProgramLibrary.dayOffReason(on: item.date, store: sessionVM.programStore)
                Button {
                    if isComplete {
                        navigate(.workoutDayDetail(date: item.date))
                    } else {
                        navigate(.upcomingWorkoutDay(date: item.date))
                    }
                } label: {
                    dayRow(item: item, isToday: Calendar.mondayFirst.isDate(item.date, inSameDayAs: referenceDate), isComplete: isComplete, dayOff: dayOff)
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func dayRow(item: (date: Date, plan: SessionPlan), isToday: Bool, isComplete: Bool, dayOff: String?) -> some View {
        AdaptiveRow(spacing: 10, stackedSpacing: 2) {
            Text(shortLabel(for: item.date))
                .sessionMono(11)
                .foregroundStyle(Theme.faint)
                .frame(minWidth: 34, alignment: .leading)
            VStack(alignment: .leading, spacing: 1) {
                Text(dayOff == nil ? item.plan.dayName : "No workout")
                    .sessionFont(13, weight: .semibold)
                    .foregroundStyle(dayOff == nil ? Theme.ink : Theme.dim)
                    .lineLimit(1)
                Text(dayOff ?? subtitle(for: item.plan))
                    .sessionFont(12)
                    .foregroundStyle(Theme.faint)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if dayOff == nil, overrideStore.occurrence(for: item.date) != nil {
                Image(systemName: "slider.horizontal.3")
                    .font(.system(size: 10))
                    .foregroundStyle(Theme.dim)
            }
            if isComplete {
                Image(systemName: "checkmark")
                    .sessionFont(13, weight: .bold)
                    .foregroundStyle(Theme.beat)
                    .accessibilityLabel("Done")
            }
        }
        .padding(.vertical, 6)
        .padding(.horizontal, isToday ? 6 : 0)
        .background(isToday ? Theme.cardHi.opacity(0.6) : Color.clear)
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }

    private func shortLabel(for date: Date) -> String {
        let weekday = Calendar.mondayFirst.component(.weekday, from: date)
        let symbols = Calendar.current.shortWeekdaySymbols
        return symbols.indices.contains(weekday - 1) ? String(symbols[weekday - 1].prefix(3)) : "?"
    }

    private func subtitle(for plan: SessionPlan) -> String {
        plan.lineupNames.joined(separator: " · ")
    }
}
