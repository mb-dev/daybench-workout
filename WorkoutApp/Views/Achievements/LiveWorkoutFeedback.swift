import SwiftUI
import WorkoutFlow

/// What a set was worth, on the row that logged it: "First time", "More
/// reps". Shown for a moment, never over the controls.
struct LiveWinLine: View {
    let win: TrainingAchievement

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: win.kind == .firstTime ? "sparkles" : "trophy.fill")
                .sessionFont(13, weight: .bold)
            Text(win.title)
                .sessionFont(13, weight: .bold)
            if let gain {
                Text(gain)
                    .sessionFont(13)
                    .foregroundStyle(Theme.ink)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .foregroundStyle(Theme.beat)
        .accessibilityElement(children: .combine)
    }

    /// The line stands in the exercise's own row, so its name is left out.
    private var gain: String? {
        let parts = win.detail.components(separatedBy: " · ").dropFirst()
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}

struct SetCompletionPulse: View {
    let trigger: Int

    var body: some View {
        AchievementPulse(trigger: trigger) {
            Image(systemName: "checkmark")
                .font(.system(size: 15, weight: .heavy))
                .foregroundStyle(Theme.frame)
                .frame(width: 32, height: 32)
                .background(Theme.beat)
                .clipShape(Circle())
                .shadow(color: Theme.beat.opacity(0.35), radius: 10)
                .accessibilityHidden(true)
        }
    }
}
