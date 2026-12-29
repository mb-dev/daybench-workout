import SwiftUI
import WidgetKit
import WorkoutCore
import WorkoutFlow

/// The one "Today" card — Home and the Session tab's not-started screen
/// render this same card (each used to build its own copy).
struct TodayCard: View {
    let plan: SessionPlan
    var engine: SessionEngine
    @Binding var selectedTab: AppTab
    var completedSessions: [WorkoutSession] = []
    /// Present when the active program offers its strength days by visit
    /// order: lets the athlete swap the offered session for another.
    var visitPicker: VisitPicker? = nil
    @Environment(\.navigate) private var navigate

    var body: some View {
        Card(.tile) {
            Button {
                if let latestSession = completedSessions.first {
                    navigate(.workoutSessionDetail(sessionID: latestSession.id))
                } else {
                    navigate(.upcomingWorkoutDay(date: engine.clock.now()))
                }
            } label: {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(alignment: .top, spacing: 8) {
                        CardHeader(
                            title: "Today · \(plan.dayTitle)",
                            subtitle: subtitle
                        )
                        Spacer(minLength: 8)
                        Image(systemName: "chevron.right")
                            .sessionFont(11, weight: .bold)
                            .foregroundStyle(Theme.dim)
                            .padding(.top, 4)
                    }
                    HStack(spacing: 6) {
                        Chip(text: plan.category.rawValue, color: Theme.categoryColor(plan.category))
                        if isComplete {
                            Chip(text: "Completed", color: .green)
                        }
                        if let dayMeta = plan.dayMeta {
                            Text(dayMeta.uppercased())
                                .sessionFont(10, weight: .bold)
                                .tracking(0.5)
                                .foregroundStyle(Theme.dim)
                        }
                    }
                    if !lineup.isEmpty {
                        Text(lineup)
                            .sessionFont(11)
                            .foregroundStyle(Theme.dim)
                            .lineLimit(2)
                    }
                    if !isComplete {
                        CoachWorkoutInfo(plan: plan)
                        ForEach(coachLines, id: \.self) { line in
                            Text(line)
                                .sessionFont(11)
                                .foregroundStyle(Theme.ink)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    if isComplete {
                        completedStats
                            .padding(.top, 4)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if !isComplete, let visitPicker {
                visitPicker
                    .padding(.top, 4)
            }
            if !isComplete {
                HStack(spacing: 10) {
                    WorkoutStartButton(plan: plan, engine: engine, selectedTab: $selectedTab)
                    WorkoutConfigureLinkButton(plan: plan, date: engine.clock.now())
                }
                .padding(.top, 4)
                CoachWorkoutChoiceButton(date: engine.clock.now(), plan: plan)
            }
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

    private var isComplete: Bool {
        !completedSessions.isEmpty
    }

    private var subtitle: String {
        guard let latest = completedSessions.first else {
            return engine.clock.now().formatted(.dateTime.weekday(.wide).month(.abbreviated).day())
        }
        return "Completed \(latest.date.formatted(date: .omitted, time: .shortened))"
    }

    private var completedDurationSeconds: Int {
        completedSessions.reduce(0) { $0 + $1.durationSeconds }
    }

    private var completedHardSets: Int {
        completedSessions.reduce(0) { $0 + $1.hardSetCount }
    }

    private var completedMobilityExercises: Int {
        completedSessions.reduce(0) { $0 + $1.mobilityExerciseCount }
    }

    private var completedConditioningSeconds: Int {
        completedSessions.flatMap(\.cardioLogs).reduce(0) { $0 + $1.conditioningDurationSeconds }
    }

    @ViewBuilder
    private var completedStats: some View {
        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], alignment: .leading, spacing: 10) {
            MetricCell(label: "Duration", value: completedDurationSeconds.durationText)
            if completedHardSets > 0 {
                MetricCell(label: "Hard Sets", value: "\(completedHardSets)")
            }
            if completedMobilityExercises > 0 {
                MetricCell(label: "Mobility", value: "\(completedMobilityExercises)")
            }
            if completedConditioningSeconds > 0 {
                MetricCell(label: "Conditioning", value: completedConditioningSeconds.minutesText)
            }
            if completedHardSets == 0, completedMobilityExercises == 0, completedConditioningSeconds == 0,
               let session = completedSessions.first {
                MetricCell(label: "Result", value: HomeSessionDisplay.compactDetail(for: session))
            }
        }
    }
}

/// Where a coach workout is, why the coach wrote it, and anything that
/// could not be applied. Empty for the program's own session.
struct CoachWorkoutInfo: View {
    let plan: SessionPlan

    var body: some View {
        if plan.workoutID != nil {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Chip(text: "Coach", color: Theme.matched)
                    if let place = plan.place {
                        Label(place, systemImage: "mappin.and.ellipse")
                            .sessionFont(11, weight: .semibold)
                            .foregroundStyle(Theme.ink)
                    }
                }
                ForEach([plan.why].compactMap { $0 } + (plan.coachNotices ?? []), id: \.self) { line in
                    Text(line)
                        .sessionFont(11)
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
                .sessionFont(12, weight: .semibold)
                .buttonStyle(.plain)
                .foregroundStyle(Theme.dim)
                .underline()
                .frame(maxWidth: .infinity)
                .padding(.vertical, 6)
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
            HStack(spacing: 6) {
                ForEach(offer.choices) { choice in
                    segment(for: choice)
                }
            }
            HStack(spacing: 4) {
                Image(systemName: "star.fill")
                    .sessionFont(9)
                Text(caption)
                    .sessionFont(11)
            }
            .foregroundStyle(Theme.dim)
        }
    }

    private var caption: String {
        guard selectedDayID != offer.offeredDayID else { return "Offered · \(offer.reason.label)" }
        let offered = titles[offer.offeredDayID] ?? offer.offeredDayID
        return "Your pick · offered \(offered) (\(offer.reason.label.lowercased()))"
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
                        .sessionFont(8)
                }
            }
            .foregroundStyle(isSelected ? Theme.ink : Theme.dim)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 7)
            .background(isSelected ? Theme.cardHi : Color.clear, in: RoundedRectangle(cornerRadius: 8))
            .overlay {
                RoundedRectangle(cornerRadius: 8)
                    .stroke(isSelected ? Theme.strength.opacity(0.6) : Theme.edge, lineWidth: 1)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(accessibilityLabel(title: title, choice: choice))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func accessibilityLabel(title: String, choice: VisitChoice) -> String {
        [title, choice.isOffered ? "offered" : nil, choice.isDoneThisWeek ? "done this week" : nil]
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
                CardHeader(title: purposeTitle, subtitle: "Optional support sessions")
                ForEach(sortedPlans, id: \.dayID) { plan in
                    HStack(alignment: .center, spacing: 10) {
                        WorkoutDetailLink(workoutID: plan.dayID) {
                            HStack(alignment: .center, spacing: 10) {
                                Image(systemName: plan.category.programIconName)
                                    .sessionFont(12, weight: .bold)
                                    .foregroundStyle(.white)
                                    .frame(width: 24, height: 24)
                                    .background(Theme.categoryColor(plan.category))
                                    .clipShape(Circle())
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(plan.dayTitle)
                                        .sessionFont(13, weight: .semibold)
                                        .foregroundStyle(Theme.ink)
                                        .lineLimit(1)
                                    if !plan.lineupNames.isEmpty {
                                        Text(plan.lineupNames.joined(separator: " · "))
                                            .sessionFont(11)
                                            .foregroundStyle(Theme.dim)
                                            .lineLimit(2)
                                    }
                                }
                                Spacer(minLength: 8)
                                Image(systemName: "chevron.right")
                                    .sessionFont(11, weight: .bold)
                                    .foregroundStyle(Theme.dim)
                            }
                            .contentShape(Rectangle())
                        }
                        Spacer(minLength: 8)
                        WorkoutStartButton(
                            plan: plan,
                            engine: engine,
                            selectedTab: $selectedTab,
                            title: "Start",
                            isProminent: false
                        )
                        // The name needs the room more than the button does.
                        .frame(width: 104)
                    }
                    .padding(.vertical, 4)
                }
            }
        }
    }

    private var purposeTitle: String {
        purpose
            .split(separator: "_")
            .map { word in
                word.prefix(1).uppercased() + word.dropFirst().lowercased()
            }
            .joined(separator: " ")
    }
}
