import SwiftUI
import WorkoutFlow

struct LiveWinBanner: View {
    let win: TrainingAchievement
    let trigger: Int

    var body: some View {
        HStack(spacing: 10) {
            AchievementPulse(trigger: trigger) {
                Image(systemName: win.kind == .firstTime ? "sparkles" : "trophy.fill")
                    .font(.caption.bold())
                    .foregroundStyle(Color(red: 0.05, green: 0.08, blue: 0.06))
                    .frame(width: 30, height: 30)
                    .background(Theme.beat)
                    .clipShape(Circle())
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(win.title.uppercased())
                    .sessionFont(9, weight: .bold)
                    .tracking(0.9)
                    .foregroundStyle(Theme.beat)
                Text(win.detail)
                    .sessionFont(12, weight: .semibold)
                    .foregroundStyle(Theme.ink)
                    .lineLimit(2)
            }
            Spacer(minLength: 0)
        }
        .padding(10)
        .background(Theme.card)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(Theme.beat.opacity(0.45), lineWidth: 1)
        }
        .shadow(color: .black.opacity(0.25), radius: 12, y: 5)
        .padding(.horizontal)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Workout win. \(win.title). \(win.detail)")
    }
}

struct SetCompletionPulse: View {
    let trigger: Int

    var body: some View {
        AchievementPulse(trigger: trigger) {
            Image(systemName: "checkmark")
                .font(.system(size: 15, weight: .heavy))
                .foregroundStyle(Color(red: 0.05, green: 0.08, blue: 0.06))
                .frame(width: 32, height: 32)
                .background(Theme.beat)
                .clipShape(Circle())
                .shadow(color: Theme.beat.opacity(0.35), radius: 10)
                .accessibilityHidden(true)
        }
    }
}
