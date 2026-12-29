import SwiftUI
import WorkoutCore
import WorkoutFlow

/// One presentation for the just-completed reveal and reopened history.
/// Only the reveal timing differs; all facts come from `CompletedWorkoutWins`.
struct WorkoutWinsCard: View {
    let wins: CompletedWorkoutWins
    var animated = false
    @State private var revealedCount = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var rows: [WinRow] {
        var result: [WinRow] = []
        result.append(contentsOf: wins.improvedMovements.map { movement in
            WinRow(
                icon: "arrow.up.right",
                title: "\(movement.exerciseName) improved",
                detail: movement.progressText
            )
        })
        if wins.targets.prescribed > 0 {
            result.append(WinRow(
                icon: wins.targets.completedEveryTarget ? "scope" : "target",
                title: "\(wins.targets.achieved) of \(wins.targets.prescribed) targets achieved",
                detail: wins.targets.completedEveryTarget ? "Every prescribed target" : "Prescribed when this workout started"
            ))
        }
        result.append(contentsOf: wins.highlights.map {
            WinRow(icon: icon(for: $0.kind), title: $0.title, detail: $0.detail)
        })
        if let rhythm = wins.rhythm, rhythm.plannedThisWeek > 0 {
            let percent = Int((rhythm.rollingFourWeekCompletionRate * 100).rounded())
            result.append(WinRow(
                icon: "waveform.path.ecg",
                title: rhythm.rhythmText ?? "Training rhythm",
                detail: "\(rhythm.headline) · \(percent)% over 4 weeks"
            ))
        }
        return result
    }

    var body: some View {
        Card(.tile) {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("WORKOUT WINS")
                        .accessibilityIdentifier("workout-wins-title")
                        .sessionFont(10, weight: .semibold)
                        .tracking(1.2)
                        .foregroundStyle(Theme.faint)
                    Spacer()
                    AchievementFlourish(
                        symbol: "trophy.fill",
                        tint: Theme.beat,
                        trigger: revealedCount == rows.count,
                        isEnabled: animated
                    )
                }
                ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                    AchievementPulse(
                        trigger: index < revealedCount,
                        isEnabled: animated,
                        playsOnAppear: false
                    ) {
                        HStack(alignment: .top, spacing: 10) {
                            Image(systemName: row.icon)
                                .font(.caption.bold())
                                .foregroundStyle(Theme.beat)
                                .frame(width: 22, height: 22)
                                .background(Theme.beat.opacity(0.12))
                                .clipShape(Circle())
                            VStack(alignment: .leading, spacing: 2) {
                                Text(row.title)
                                    .sessionFont(13, weight: .semibold)
                                    .foregroundStyle(Theme.ink)
                                Text(row.detail)
                                    .sessionFont(10)
                                    .foregroundStyle(Theme.faint)
                            }
                        }
                    }
                    .opacity(index < revealedCount ? 1 : 0)
                    .offset(y: index < revealedCount ? 0 : 5)
                    .accessibilityElement(children: .combine)
                }
            }
        }
        .task(id: rows.count) {
            guard !rows.isEmpty else {
                revealedCount = 0
                return
            }
            guard animated && !reduceMotion else {
                revealedCount = rows.count
                return
            }
            revealedCount = 0
            try? await Task.sleep(for: .milliseconds(260))
            for count in 1...rows.count {
                guard !Task.isCancelled else { return }
                try? await Task.sleep(for: .milliseconds(140))
                withAnimation(AppMotion.animation(.stateChange)) {
                    revealedCount = count
                }
            }
        }
    }

    private func icon(for kind: TrainingAchievementKind) -> String {
        switch kind {
        case .lessAssistance, .leastAssistance: "arrow.down.right"
        case .moreReps, .repRangeRecord: "repeat"
        case .durationRecord, .mobilityRecord: "timer"
        case .sessionDensity: "gauge.with.dots.needle.67percent"
        case .allTargets: "scope"
        case .firstTime: "sparkles"
        case .heavierLoad, .heaviestLoad, .estimatedStrength: "trophy.fill"
        }
    }
}

private struct WinRow: Identifiable {
    var id: String { "\(icon)|\(title)|\(detail)" }
    var icon: String
    var title: String
    var detail: String
}
