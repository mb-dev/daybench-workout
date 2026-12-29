import SwiftUI
import WorkoutCore

/// "Where am I" — Concept C's position card (`07-program-tab.html`): a
/// terse "Week N of 12 · Wave W · Macrocycle M" line plus a 12-segment
/// dot strip, tapping through to the wave-timeline detail (Concept A
/// reborn as a pushed screen, per `09-program-children.html` F1).
struct ProgramPositionCard: View {
    let position: ProgramClock.Position

    @Environment(\.navigate) private var navigate

    var body: some View {
        Button {
            navigate(.waveTimeline)
        } label: {
            Card(.tile) {
                HStack(spacing: 4) {
                    Text("Week \(position.weekInCycle)").sessionMono(15, weight: .bold).foregroundStyle(Theme.ink)
                    Text("of \(ProgramLibrary.periodization().weeksPerCycle) · Wave \(position.wave) · Macrocycle \(position.macrocycle)")
                        .sessionFont(12)
                        .foregroundStyle(Theme.dim)
                    Spacer()
                    Image(systemName: "chevron.right").font(.caption2).foregroundStyle(Theme.faint)
                }
                HStack(spacing: 3) {
                    ForEach(1...ProgramLibrary.periodization().weeksPerCycle, id: \.self) { week in
                        RoundedRectangle(cornerRadius: 3)
                            .fill(dotColor(forWeek: week))
                            .frame(height: 6)
                    }
                }
                .padding(.top, 4)
            }
        }
        .buttonStyle(.plain)
    }

    private func dotColor(forWeek week: Int) -> Color {
        if week == position.weekInCycle { return Theme.ink }
        if week < position.weekInCycle { return Theme.beat }
        return Theme.edge
    }
}
