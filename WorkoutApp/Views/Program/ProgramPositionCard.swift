import SwiftUI
import WorkoutCore

/// "Where am I": "Week 3 of 12" over one segment per week, leading to the
/// calendar. A program that is the same every week has no length to draw and
/// says so instead.
struct ProgramPositionCard: View {
    let position: ProgramClock.Position

    @Environment(\.navigate) private var navigate

    var body: some View {
        if ProgramLibrary.activeProgram()?.hasCycle == true {
            cycle
        } else {
            Card(.tile) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Week \(position.programWeek)")
                        .sessionFont(17, weight: .bold)
                        .foregroundStyle(Theme.ink)
                    Text(ProgramLibrary.steadyText())
                        .sessionFont(14)
                        .foregroundStyle(Theme.dim)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .accessibilityIdentifier("steady-program")
        }
    }

    private var cycle: some View {
        Button {
            navigate(.waveTimeline)
        } label: {
            Card(.tile) {
                HStack(spacing: 4) {
                    Text("Week \(position.weekInCycle) of \(ProgramLibrary.periodization().weeksPerCycle)")
                        .sessionFont(17, weight: .bold)
                        .foregroundStyle(Theme.ink)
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
