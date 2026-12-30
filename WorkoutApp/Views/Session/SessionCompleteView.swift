import SwiftUI
import WorkoutCore
import WorkoutFlow

/// "The verdict in five seconds — what you did, what beat the logbook —
/// then get out of the way." Reads the engine's finalized state; the
/// final round's judgments come from the same target service the live
/// rows used (history excludes this session, so the verdict matches
/// what the athlete saw while lifting).
struct SessionCompleteView: View {
    @Bindable var engine: SessionEngine
    @Binding var selectedTab: AppTab
    @State private var noteText: String = ""
    private let unit = WeightUnit.current

    private var summary: SessionEngine.CompletedSessionSummary? { engine.completedSessionSummary }

    private var dayName: String {
        engine.plan?.dayTitle ?? "Workout"
    }

    private var roundCount: Int { summary?.roundCount ?? 0 }
    private var setCount: Int { summary?.setCount ?? 0 }
    private var exerciseCount: Int { summary?.exerciseCount ?? 0 }
    private var progressComparisons: [CompletedExerciseProgress] { engine.completedProgressComparisons }
    private var workoutWins: CompletedWorkoutWins? { engine.completedWorkoutWins }

    /// The latest round with confirmed work — normally the plan's final
    /// round, or the partial round saved through End → Save Workout.
    private var finalRoundItems: [PlannedItem] {
        guard let plan = engine.plan, plan.roundStyle == .stations else { return [] }
        let confirmed = plan.items.filter {
            $0.role == .work && engine.entry(for: $0.id).status == .confirmed
        }
        guard let lastRound = confirmed.map(\.round).max() else { return [] }
        return confirmed.filter { $0.round == lastRound }
    }

    /// Real drills only — the between-round stretch is rest content by
    /// role, excluded by construction.
    private var completedExerciseNames: [String] {
        guard let plan = engine.plan, plan.roundStyle == .circuit else { return [] }
        var seen = Set<String>()
        return plan.items.compactMap { item in
            guard item.role == .work,
                  engine.entry(for: item.id).status == .confirmed,
                  let exerciseID = item.exerciseID,
                  seen.insert(exerciseID).inserted else { return nil }
            return item.exerciseName ?? exerciseID
        }
    }

    private var overallDotColor: Color {
        let judgments = finalRoundItems.compactMap { engine.judgmentIgnoringStatus(for: $0) }
        if judgments.contains(.missed) { return Theme.missed }
        if judgments.contains(.matched) { return Theme.matched }
        return Theme.beat
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 20) {
                hero
                if let workoutWins, !workoutWins.isEmpty {
                    WorkoutWinsCard(wins: workoutWins, animated: true)
                }
                if !progressComparisons.isEmpty {
                    progressCard
                } else if !finalRoundItems.isEmpty || !completedExerciseNames.isEmpty {
                    logbookCard
                }
            }
            .padding()
        }
        // The note field stays OUT of the scroll view. Inside it, iOS froze
        // the app in the keyboard (a text update re-entering while the
        // keyboard was working) until the system killed it, 2026-11-10.
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: 12) {
                noteCard
                CTAButton(title: "Done") {
                    leave()
                    selectedTab = .home
                }
            }
            .padding()
            .background(Theme.bg)
        }
        .background(Theme.bg)
        .onAppear {
            noteText = summary?.note ?? ""
        }
        // Another tab is as good as Done: Home shows today again.
        .onChange(of: selectedTab) { _, tab in
            if tab != .session { leave() }
        }
    }

    private func leave() {
        guard engine.phase == .complete else { return }
        engine.setSessionNote(noteText)
        engine.reset()
    }

    private var hero: some View {
        WorkoutCompletionHero(
            title: "\(dayName) done.",
            durationSeconds: engine.elapsedSeconds,
            roundCount: roundCount,
            setCount: setCount,
            exerciseCount: exerciseCount,
            dotColor: overallDotColor,
            animated: true
        )
    }

    private var progressCard: some View {
        WorkoutProgressCard(comparisons: progressComparisons)
    }

    @ViewBuilder
    private var logbookCard: some View {
        Card {
            VStack(alignment: .leading, spacing: 10) {
                Text("Summary")
                    .sessionFont(13, weight: .semibold)
                    .foregroundStyle(Theme.dim)
                ForEach(finalRoundItems) { item in
                    logbookRow(for: item)
                }
                ForEach(completedExerciseNames, id: \.self) { name in
                    HStack {
                        Text(name)
                            .sessionFont(13, weight: .semibold)
                            .foregroundStyle(Theme.ink)
                        Spacer()
                        Image(systemName: "checkmark")
                            .font(.caption2)
                            .foregroundStyle(Theme.beat)
                    }
                    .padding(.vertical, 4)
                }
            }
        }
    }

    private func logbookRow(for item: PlannedItem) -> some View {
        let judgment = engine.judgmentIgnoringStatus(for: item)
        let edgeColor = Theme.color(for: judgment)
        let statusText: String? = switch judgment {
        case .beat: "beat"
        case .matched: "matched"
        case .missed: "missed"
        case nil: nil
        }
        return HStack(alignment: .top, spacing: 8) {
            RoundedRectangle(cornerRadius: 2)
                .fill(edgeColor)
                .frame(width: 3)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.exerciseName ?? item.exerciseID ?? "Exercise")
                    .sessionFont(13, weight: .semibold)
                    .foregroundStyle(Theme.ink)
                if let statusText {
                    Text(statusText)
                        .sessionFont(12)
                        .foregroundStyle(Theme.faint)
                }
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 2) {
                Text(loggedDisplay(for: item))
                    .sessionMono(13, weight: .bold)
                    .foregroundStyle(judgment == .beat ? Theme.beat : Theme.ink)
                if let deltaText = deltaText(for: item) {
                    Text(deltaText)
                        .sessionFont(12)
                        .foregroundStyle(Theme.faint)
                }
            }
        }
        .padding(.vertical, 6)
    }

    /// "135 × 5" — the final round's entered values.
    private func loggedDisplay(for item: PlannedItem) -> String {
        let entry = engine.entry(for: item.id)
        let exercise = engine.exercise(for: item)
        var parts: [String] = []
        if let primary = engine.targets.primaryLoadField(for: item, exercise: exercise),
           let load = entry.loads[primary.id], load > 0 {
            parts.append("\(Format.weight(load)) \(primary.unit.label)")
        }
        if entry.effort > 0 {
            parts.append(Format.compact(entry.effort))
        }
        return parts.isEmpty ? "—" : parts.joined(separator: " × ")
    }

    /// "was 135×5" — what the logbook held BEFORE this session (history
    /// excludes the active session while it's still finalizing).
    private func deltaText(for item: PlannedItem) -> String? {
        guard let exerciseID = item.exerciseID,
              let last = engine.history.lastExposure(exerciseID: exerciseID) else { return nil }
        let load = last.totalLoad(in: unit)
        guard load > 0 else { return nil }
        return "was \(Format.weight(load)) × \(last.reps)"
    }

    private var noteCard: some View {
        Card {
            VStack(alignment: .leading, spacing: 8) {
                Text("Note")
                    .sessionFont(13, weight: .semibold)
                    .foregroundStyle(Theme.dim)
                TextField("Anything worth remembering? (optional)", text: $noteText, axis: .vertical)
                    .lineLimit(1...4)
                    .sessionFont(13)
                    .foregroundStyle(Theme.ink)
                    .tint(Theme.ink)
            }
        }
    }
}

/// Shared completion identity for the just-finished screen and a
/// completed workout reopened from exercise/session history.
struct WorkoutCompletionHero: View {
    let title: String
    let durationSeconds: Int
    let roundCount: Int
    let setCount: Int
    let exerciseCount: Int
    var date: Date? = nil
    var dotColor: Color = Theme.beat
    var animated = false
    @State private var appeared = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var summaryText: String {
        var parts = [durationSeconds.durationText]
        if roundCount > 0 { parts.append("\(roundCount) round\(roundCount == 1 ? "" : "s")") }
        if setCount > 0 { parts.append("\(setCount) set\(setCount == 1 ? "" : "s")") }
        if exerciseCount > 0 { parts.append("\(exerciseCount) exercise\(exerciseCount == 1 ? "" : "s")") }
        return parts.joined(separator: " · ")
    }

    var body: some View {
        VStack(spacing: 10) {
            AchievementPulse(trigger: appeared, isEnabled: animated, playsOnAppear: false) {
                Image(systemName: "checkmark")
                    .font(.system(size: 22, weight: .heavy))
                    .foregroundStyle(Theme.frame)
                    .frame(width: 44, height: 44)
                    .background(Theme.beat)
                    .clipShape(Circle())
            }
            Text(title)
                .accessibilityIdentifier("session-summary-title")
                .sessionFont(24, weight: .heavy)
                .foregroundStyle(Theme.ink)
                .multilineTextAlignment(.center)
            if let date {
                Text(date.formatted(date: .abbreviated, time: .shortened))
                    .sessionFont(12)
                    .foregroundStyle(Theme.faint)
            }
            Text(summaryText)
                .sessionFont(15)
                .foregroundStyle(Theme.dim)
                .multilineTextAlignment(.center)
            if roundCount > 0 {
                HStack(spacing: 5) {
                    ForEach(0..<roundCount, id: \.self) { _ in
                        Circle()
                            .fill(dotColor)
                            .frame(width: 8, height: 8)
                    }
                }
                .padding(.top, 4)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 12)
        .opacity(animated && !appeared && !reduceMotion ? 0 : 1)
        .offset(y: animated && !appeared && !reduceMotion ? 8 : 0)
        .appMotion(.workoutTransition, value: appeared)
        .onAppear { appeared = true }
    }
}

struct WorkoutProgressCard: View {
    let comparisons: [CompletedExerciseProgress]

    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: 12) {
                Text("Progress")
                    .sessionFont(13, weight: .semibold)
                    .foregroundStyle(Theme.dim)
                ForEach(comparisons) { comparison in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text(comparison.exerciseName).sessionFont(13, weight: .semibold).foregroundStyle(Theme.ink)
                            Spacer()
                            Text(comparison.actualText)
                                .sessionMono(12, weight: .bold)
                                .foregroundStyle(comparison.outcome == .improved ? Theme.beat : Theme.ink)
                        }
                        Text(comparison.progressText)
                            .sessionFont(13, weight: .semibold)
                            .foregroundStyle(comparison.outcome == .improved ? Theme.beat : Theme.dim)
                        if let target = comparison.targetText, let result = comparison.targetResultText {
                            Text("Target \(target) · \(result)").sessionFont(12).foregroundStyle(Theme.faint)
                        }
                        if let previous = comparison.previousText {
                            Text("Previous \(previous)").sessionFont(12).foregroundStyle(Theme.faint)
                        }
                    }
                    .padding(.vertical, 4)
                }
            }
        }
    }
}
