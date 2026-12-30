import SwiftUI
import WidgetKit
import WorkoutCore
import WorkoutFlow

/// Today's workout with its Start button, the same card on Home and on the
/// Session tab.
struct TodayCard: View {
    let plan: SessionPlan
    var engine: SessionEngine
    @Binding var selectedTab: AppTab
    /// The program's first workout, offered on a day its plan rests.
    var isFirstWorkout = false
    /// Present when the active program offers its strength days by visit
    /// order: lets the athlete swap the offered session for another.
    var visitPicker: VisitPicker? = nil
    @Environment(\.navigate) private var navigate

    var body: some View {
        Card(.tile) {
            Button {
                navigate(isFirstWorkout ? .workoutDetail(workoutID: plan.dayID) : .upcomingWorkoutDay(date: engine.clock.now()))
            } label: {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(alignment: .top, spacing: 8) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(isFirstWorkout ? "Your first workout: \(plan.dayTitle)" : "Today: \(plan.dayTitle)")
                                .sessionFont(17, weight: .semibold)
                                .foregroundStyle(Theme.ink)
                                .multilineTextAlignment(.leading)
                            Text(isFirstWorkout
                                ? "You can start it today."
                                : engine.clock.now().formatted(.dateTime.weekday(.wide).month(.abbreviated).day()))
                                .sessionFont(13)
                                .foregroundStyle(Theme.dim)
                        }
                        Spacer(minLength: 8)
                        Image(systemName: "chevron.right")
                            .sessionFont(11, weight: .bold)
                            .foregroundStyle(Theme.dim)
                            .padding(.top, 4)
                            .accessibilityHidden(true)
                    }
                    WrapRow {
                        Chip(text: plan.category.rawValue, color: Theme.categoryColor(plan.category))
                        if let dayMeta = plan.dayMeta {
                            Text(dayMeta)
                                .sessionFont(12, weight: .semibold)
                                .foregroundStyle(Theme.dim)
                        }
                    }
                    if !lineup.isEmpty {
                        Text(lineup)
                            .sessionFont(13)
                            .foregroundStyle(Theme.dim)
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    CoachWorkoutInfo(plan: plan)
                    ForEach(coachLines, id: \.self) { line in
                        Text(line)
                            .sessionFont(13)
                            .foregroundStyle(Theme.ink)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if let visitPicker {
                visitPicker
                    .padding(.top, 4)
            }
            AdaptiveRow(spacing: 10) {
                WorkoutStartButton(plan: plan, engine: engine, selectedTab: $selectedTab, title: "Start \(plan.dayTitle)")
                if !isFirstWorkout {
                    WorkoutConfigureLinkButton(plan: plan, date: engine.clock.now())
                }
            }
            .padding(.top, 4)
            CoachWorkoutChoiceButton(date: engine.clock.now(), plan: plan)
        }
    }

    /// What today actually holds, by the day's own shape — station
    /// lineup for a strength day, blocks for a ride, drills for a
    /// mobility circuit.
    private var lineup: String {
        plan.lineupNames.joined(separator: " · ")
    }

    /// The coach's week note, then today's note, each on its own line.
    private var coachLines: [String] {
        [plan.coachNotes?.week, plan.coachNotes?.day]
            .compactMap { $0 }
            .map { "Coach: \($0)" }
    }
}

/// Where a coach workout is, why the coach wrote it, and anything that
/// could not be applied. Empty for the program's own session.
struct CoachWorkoutInfo: View {
    let plan: SessionPlan

    var body: some View {
        if plan.workoutID != nil {
            VStack(alignment: .leading, spacing: 4) {
                WrapRow {
                    Chip(text: "Coach", color: Theme.dim)
                    if let place = plan.place {
                        Label(place, systemImage: "mappin.and.ellipse")
                            .sessionFont(13, weight: .semibold)
                            .foregroundStyle(Theme.ink)
                    }
                }
                ForEach([plan.why].compactMap { $0 } + (plan.coachNotices ?? []), id: \.self) { line in
                    Text(line)
                        .sessionFont(13)
                        .foregroundStyle(Theme.ink)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }
}

/// One tap between the coach's workout for a date and the program's own
/// session, either way. Shows nothing on dates the coach left alone.
struct CoachWorkoutChoiceButton: View {
    let date: Date
    /// What the surface shows now; `nil` where it shows no session.
    let plan: SessionPlan?
    private let store = CoachWorkoutStore.shared

    var body: some View {
        if let workout = store.storedWorkout(on: date) {
            let usesProgram = store.usesProgramVersion(of: workout.id)
            if usesProgram || plan?.workoutID == workout.id {
                Button(usesProgram ? "Use the coach's workout" : "Use the program's version") {
                    store.setUsesProgramVersion(!usesProgram, of: workout.id)
                    WidgetCenter.shared.reloadTimelines(ofKind: "HomeWidget")
                }
                .buttonStyle(.app(.quiet))
                .accessibilityIdentifier("coach-workout-choice")
            }
        }
    }
}

/// The visit-order pick list on the Today card: one segment per session
/// (priority, then the bonuses), the rule's offer marked, sessions already
/// performed this week checked off, and the offer's reason in plain words.
/// Selection is the caller's per-day UI state; nothing here persists.
struct VisitPicker: View {
    let offer: VisitOffer
    /// Day ID → short title ("Priority", "Bonus C").
    let titles: [String: String]
    let selectedDayID: String
    let onSelect: (String) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            AdaptiveRow(spacing: 6) {
                ForEach(offer.choices) { choice in
                    segment(for: choice)
                }
            }
            HStack(spacing: 4) {
                Image(systemName: "star.fill")
                    .sessionFont(11)
                Text(caption)
                    .sessionFont(13)
            }
            .foregroundStyle(Theme.dim)
        }
    }

    private var caption: String {
        guard selectedDayID != offer.offeredDayID else { return "Suggested: \(offer.reason.label)" }
        let offered = titles[offer.offeredDayID] ?? offer.offeredDayID
        return "Your pick. Suggested: \(offered) (\(offer.reason.label.lowercased()))"
    }

    private func segment(for choice: VisitChoice) -> some View {
        let isSelected = choice.dayID == selectedDayID
        let title = titles[choice.dayID] ?? choice.dayID
        return Button {
            onSelect(choice.dayID)
        } label: {
            HStack(spacing: 4) {
                if choice.isDoneThisWeek {
                    Image(systemName: "checkmark.circle.fill")
                        .sessionFont(11)
                        .foregroundStyle(Theme.beat)
                }
                Text(title)
                    .sessionFont(12, weight: .semibold)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                if choice.isOffered {
                    Image(systemName: "star.fill")
                        .sessionFont(11)
                }
            }
            .foregroundStyle(isSelected ? Theme.ink : Theme.dim)
            .frame(maxWidth: .infinity, minHeight: 44)
            .background(isSelected ? Theme.cardHi : Color.clear, in: RoundedRectangle(cornerRadius: 8))
            .overlay {
                RoundedRectangle(cornerRadius: 8)
                    .stroke(isSelected ? Theme.ink : Theme.outline, lineWidth: 1)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(accessibilityLabel(title: title, choice: choice))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func accessibilityLabel(title: String, choice: VisitChoice) -> String {
        [title, choice.isOffered ? "suggested" : nil, choice.isDoneThisWeek ? "done this week" : nil]
            .compactMap { $0 }
            .joined(separator: ", ")
    }
}

extension TodayPlans {
    /// The optional sections Home and the Session tab list generically.
    /// The v3 two-minute break is not one of them: it is resolved from the
    /// log and offered only by `MobilityMinutesCard`, so listing its
    /// unresolved day too would be a second entry for one break.
    var listedOptionalByPurpose: [String: [SessionPlan]] {
        optionalByPurpose
            .mapValues { $0.filter { $0.dayID != ProgramLibrary.movementBreakDayID() } }
            .filter { !$0.value.isEmpty }
    }
}

struct OptionalPurposePlansSection: View {
    let purpose: String
    let plans: [SessionPlan]
    var engine: SessionEngine
    @Binding var selectedTab: AppTab

    private var sortedPlans: [SessionPlan] {
        plans.sorted { $0.dayName < $1.dayName }
    }

    var body: some View {
        Card(.tile) {
            VStack(alignment: .leading, spacing: 12) {
                // One plan with the section's own name says it once.
                if sortedPlans.map(\.dayTitle) == [purposeTitle] {
                    CardHeader(title: "Extra", subtitle: "When you have a few minutes")
                } else {
                    CardHeader(title: purposeTitle, subtitle: "Extra, when you have a few minutes")
                }
                ForEach(sortedPlans, id: \.dayID) { plan in
                    AdaptiveRow(spacing: 10) {
                        WorkoutDetailLink(workoutID: plan.dayID) {
                            HStack(alignment: .center, spacing: 10) {
                                Image(systemName: plan.category.programIconName)
                                    .font(.system(size: 12, weight: .bold))
                                    .foregroundStyle(Theme.frame)
                                    .frame(width: 24, height: 24)
                                    .background(Theme.categoryColor(plan.category))
                                    .clipShape(Circle())
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(plan.dayTitle)
                                        .sessionFont(14, weight: .semibold)
                                        .foregroundStyle(Theme.ink)
                                    if !plan.lineupNames.isEmpty, plan.lineupNames != [plan.dayTitle] {
                                        Text(plan.lineupNames.joined(separator: " · "))
                                            .sessionFont(12)
                                            .foregroundStyle(Theme.dim)
                                            .multilineTextAlignment(.leading)
                                    }
                                }
                                Spacer(minLength: 8)
                                Image(systemName: "chevron.right")
                                    .sessionFont(11, weight: .bold)
                                    .foregroundStyle(Theme.dim)
                            }
                            .contentShape(Rectangle())
                        }
                        WorkoutStartButton(
                            plan: plan,
                            engine: engine,
                            selectedTab: $selectedTab,
                            title: "Start",
                            rank: .second,
                            isCompact: true
                        )
                        // The name needs the room more than the button does.
                        .frame(minWidth: 88)
                        .fixedSize()
                    }
                    .padding(.vertical, 4)
                }
            }
        }
    }

    private var purposeTitle: String {
        if purpose == "tempo_drill" { return "Slow squats" }
        return Self.words(of: purpose)
    }

    private static func words(of purpose: String) -> String {
        purpose
            .split(separator: "_")
            .map { word in
                word.prefix(1).uppercased() + word.dropFirst().lowercased()
            }
            .joined(separator: " ")
    }
}
