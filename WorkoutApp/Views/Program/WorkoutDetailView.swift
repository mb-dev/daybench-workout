import SwiftUI
import WorkoutCore
import WorkoutFlow

struct WorkoutDetailView: View {
    /// The dated occurrence's resolved plan — the same value Start
    /// serves, so this screen can never disagree with what starting does.
    let plan: SessionPlan
    var sessionVM: SessionEngine
    @Binding var selectedTab: AppTab
    /// The dated occurrence this detail shows, when reached from a
    /// dated surface (an upcoming-day row). Nil when reached by id (a
    /// pillar chip's "current pick") — those keep today's start flow.
    /// A dated future day drops Start (nothing to start until the day
    /// arrives) and its Configure saves that date's override.
    var date: Date?
    @Environment(\.dismiss) private var dismiss

    private var isToday: Bool {
        guard let date else { return true }
        return Calendar.mondayFirst.isDate(date, inSameDayAs: sessionVM.clock.now())
    }

    /// What Start runs. The schedule is a goal, not a lock: any day can
    /// be started today, and a day reached through another date is
    /// re-resolved as it runs TODAY (today's wave, this week's plan,
    /// today's saved picks), never as the future date would have it.
    private var startablePlan: SessionPlan {
        guard !isToday else { return plan }
        // A coach workout can be started early, as itself.
        if let id = plan.workoutID, let workout = CoachWorkoutStore.shared.workout(id: id),
           let early = ProgramLibrary.plan(for: workout, on: sessionVM.clock.now(), store: sessionVM.programStore, overrides: .shared) {
            return early
        }
        return ProgramLibrary.plan(
            dayID: plan.dayID,
            on: sessionVM.clock.now(),
            store: sessionVM.programStore,
            overrides: .shared
        ) ?? plan
    }

    /// Configuring an id-reached day means its next dated occurrence
    /// (today, when the detail IS today's workout).
    private var configureDate: Date {
        date
            ?? ProgramLibrary.nextOccurrence(of: plan.dayID, onOrAfter: sessionVM.clock.now())
            ?? sessionVM.clock.now()
    }

    private var stationMovements: [WorkoutMovementSummary] {
        plan.stationLineup.enumerated().compactMap { index, item in
            WorkoutMovementSummary(
                index: index, item: item, guidance: plan.guidanceText(for: item),
                // The catalog's notes place a move in the program's waves.
                showsAuthorNote: !plan.isCoachReplacement
            )
        }
    }

    private var restStretch: Exercise? {
        plan.restStretchID.flatMap { Catalog.exercise(id: $0) }
    }

    /// Real mobility/tempo content only — the between-round stretch gets
    /// its own section.
    private var tempoMovements: [WorkoutMovementSummary] {
        plan.circuitDrillIDs
            .compactMap { Catalog.exercise(id: $0) }
            .map { WorkoutMovementSummary(exercise: $0) }
    }

    private var giantSetSubtitle: String {
        let workRounds = plan.workRounds.count
        guard workRounds > 0 else { return "Tap a movement for history and progress" }
        return "\(workRounds) round\(workRounds == 1 ? "" : "s")"
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                ScreenHeader(title: plan.name)
                header
                cardioSection
                movementSection(title: "Giant Set", subtitle: giantSetSubtitle, movements: stationMovements)
                restWorkSection
                movementSection(title: "Tempo Exercises", subtitle: "Mobility and tempo work in this workout", movements: tempoMovements)
                startControls
            }
            .padding()
        }
        .background(Theme.bg)
        .preferredColorScheme(.dark)
        .navigationTitle("")
    }

    @ViewBuilder
    private var restWorkSection: some View {
        if let restStretch {
            VStack(alignment: .leading, spacing: 10) {
                CardHeader(title: "Rest Work", subtitle: "Between-round limbering stretch")
                ExerciseDetailLink(
                    exerciseID: restStretch.id,
                    exerciseName: restStretch.name,
                    pattern: restStretch.pattern,
                    usesLoggedSets: restStretch.tracksWeight
                ) {
                    WorkoutMovementRow(movement: WorkoutMovementSummary(exercise: restStretch))
                }
                .buttonStyle(.plain)
                if let howTo = restStretch.localizedHowTo() {
                    Text(howTo)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private var header: some View {
        Card(.tile) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    Chip(text: plan.category.rawValue, color: Theme.categoryColor(plan.category))
                    if let date, !isToday {
                        Text(date.formatted(.dateTime.weekday(.wide).month(.abbreviated).day()))
                            .sessionFont(13, weight: .semibold)
                            .foregroundStyle(Theme.dim)
                    }
                }
                CoachWorkoutInfo(plan: plan)
                if !plan.lineupNames.isEmpty {
                    Text(plan.lineupNames.joined(separator: " · "))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    @ViewBuilder
    private var cardioSection: some View {
        let exercises = plan.timedExerciseIDs.compactMap(Catalog.exercise(id:))
        if !exercises.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                CardHeader(title: "Cardio Plan", subtitle: "Scheduled exercises")
                ForEach(exercises) { exercise in
                    TimedExercisePlanRow(exercise: exercise)
                }
            }
        }
    }

    @ViewBuilder
    private func movementSection(title: String, subtitle: String, movements: [WorkoutMovementSummary]) -> some View {
        if !movements.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                CardHeader(title: title, subtitle: subtitle)
                ForEach(movements) { movement in
                    ExerciseDetailLink(
                        exerciseID: movement.exerciseID,
                        exerciseName: movement.name,
                        pattern: movement.pattern,
                        usesLoggedSets: movement.logsAsSet
                    ) {
                        WorkoutMovementRow(movement: movement)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    /// A later day of this week can trade places with today.
    private var swapDate: Date? {
        // Swapping moves the program's days; a coach workout keeps its date.
        guard let date, !isToday, plan.workoutID == nil,
              date > sessionVM.clock.now(),
              ProgramLibrary.canSwapScheduledDays(date, sessionVM.clock.now())
        else { return nil }
        return date
    }

    private var startControls: some View {
        VStack(spacing: 10) {
            WorkoutStartButton(
                plan: startablePlan,
                engine: sessionVM,
                selectedTab: $selectedTab
            )
            if let swapDate {
                CTAButton(title: "Swap with today", icon: "arrow.left.arrow.right", isProminent: false) {
                    ProgramLibrary.swapScheduledDays(sessionVM.clock.now(), swapDate, store: sessionVM.programStore)
                    dismiss()
                }
                .accessibilityIdentifier("swap-with-today")
                Text("Today's session moves to \(swapDate.formatted(.dateTime.weekday(.wide))). Nothing is skipped.")
                    .sessionFont(11)
                    .foregroundStyle(Theme.dim)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            WorkoutConfigureLinkButton(plan: plan, date: configureDate)
            CoachWorkoutChoiceButton(date: date ?? sessionVM.clock.now(), plan: plan)
        }
    }
}

private struct WorkoutMovementSummary: Identifiable {
    var id: String
    var badge: String
    var exerciseID: String
    var name: String
    var pattern: String
    var detail: String?
    var category: WorkoutCategory
    var logsAsSet: Bool

    init?(index: Int, item: PlannedItem, guidance: String?, showsAuthorNote: Bool) {
        guard let exerciseID = item.exerciseID else { return nil }
        let exercise = Catalog.exercise(id: exerciseID)
        let details = [
            item.coachChanged.map { "Coach · \($0)" },
            guidance.map { "Target \($0)" },
            showsAuthorNote ? exercise?.localizedAuthorNote() : nil,
        ].compactMap { $0 }

        self.id = "slot-\(index)-\(exerciseID)"
        self.badge = "A\(index + 1)"
        self.exerciseID = exerciseID
        self.name = exercise?.name ?? item.exerciseName ?? exerciseID
        self.pattern = exercise?.pattern ?? ""
        self.detail = details.joined(separator: " · ")
        self.category = exercise?.category ?? .strength
        self.logsAsSet = true
    }

    init(exercise: Exercise) {
        self.id = "tempo-\(exercise.id)"
        self.badge = exercise.tracksWeight ? "T" : "M"
        self.exerciseID = exercise.id
        self.name = exercise.name
        self.pattern = exercise.pattern
        self.detail = exercise.localizedCue()
        self.category = exercise.category
        self.logsAsSet = exercise.tracksWeight || exercise.logsAsSet
    }

    var subtitle: String {
        [pattern, detail].compactMap { value in
            guard let value, !value.isEmpty else { return nil }
            return value
        }.joined(separator: " · ")
    }
}

private struct WorkoutMovementRow: View {
    let movement: WorkoutMovementSummary

    var body: some View {
        HStack(spacing: 10) {
            Text(movement.badge)
                .font(.caption)
                .fontWeight(.bold)
                .foregroundStyle(.white)
                .frame(width: 28, height: 28)
                .background(Theme.categoryColor(movement.category))
                .clipShape(Circle())
            VStack(alignment: .leading, spacing: 2) {
                Text(movement.name)
                    .font(.subheadline)
                    .fontWeight(.semibold)
                    .foregroundStyle(.primary)
                Text(movement.subtitle)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            Spacer()
            Image(systemName: "chevron.right")
                .font(.caption2)
                .foregroundStyle(.tertiary)
        }
        .padding(.vertical, 8)
        .padding(.horizontal, 12)
        .background(Theme.card)
        .overlay { RoundedRectangle(cornerRadius: 10).stroke(Theme.edge, lineWidth: 1) }
        .clipShape(RoundedRectangle(cornerRadius: 10))
    }
}

private struct TimedExercisePlanRow: View {
    let exercise: Exercise

    var body: some View {
        HStack(spacing: 10) {
            Chip(text: (exercise.durationSeconds ?? 0).mmss, color: Theme.dim)
            VStack(alignment: .leading, spacing: 2) {
                Text(exercise.name)
                    .font(.subheadline)
                    .fontWeight(.semibold)
                Text(targetText)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            Spacer()
        }
        .padding(.vertical, 8)
        .padding(.horizontal, 12)
        .background(Theme.card)
        .overlay { RoundedRectangle(cornerRadius: 10).stroke(Theme.edge, lineWidth: 1) }
        .clipShape(RoundedRectangle(cornerRadius: 10))
    }

    private var targetText: String {
        exercise.target?.summary ?? "Open target"
    }
}
