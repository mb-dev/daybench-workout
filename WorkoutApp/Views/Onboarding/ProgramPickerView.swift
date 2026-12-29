import SwiftUI
import WorkoutCore

/// First-run program choice — the only onboarding there is. Appears
/// exactly when no program is active (fresh installs). Picking a
/// program is the whole job: start date anchors to today on first read,
/// so day one lands on week 1.
struct ProgramPickerView: View {
    let onPicked: (String) -> Void

    private var programs: [ProgramDefinition] {
        ContentRegistry.shared.snapshot.programs.sorted { $0.name < $1.name }
    }

    var body: some View {
        ZStack {
            Theme.bg.ignoresSafeArea()
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Pick your program")
                        .sessionFont(24, weight: .bold)
                        .foregroundStyle(Theme.ink)
                    Text("Choose the program to run. To run your own, connect your computer afterwards.")
                        .sessionFont(13)
                        .foregroundStyle(Theme.faint)
                }
                .padding(.top, 32)

                ForEach(programs) { program in
                    Button {
                        onPicked(program.id)
                    } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(program.name)
                                .sessionFont(16, weight: .semibold)
                                .foregroundStyle(Theme.ink)
                            if let subtitle = program.subtitle {
                                Text(subtitle)
                                    .sessionFont(12)
                                    .foregroundStyle(Theme.faint)
                                    .multilineTextAlignment(.leading)
                            }
                            Text(scheduleSummary(for: program))
                                .sessionFont(11)
                                .foregroundStyle(Theme.dim)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(14)
                        .background(Theme.card)
                        .overlay { RoundedRectangle(cornerRadius: 12).stroke(Theme.edge, lineWidth: 1) }
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("pick-program-\(program.id)")
                }

                Spacer()
            }
            .padding(.horizontal, 20)
        }
        .preferredColorScheme(.dark)
    }

    /// "3 training days a week", counted from the weekday map itself.
    private func scheduleSummary(for program: ProgramDefinition) -> String {
        let scheduled = program.weekdayDayIDs.values.filter { assignment in
            assignment.contains { dayID in
                guard let day = program.day(id: dayID) else { return false }
                return !day.items.isEmpty && !day.name.localizedCaseInsensitiveContains("rest")
            }
        }
        return "\(scheduled.count) training days a week"
    }
}
