import SwiftUI
import WorkoutCore

struct StrengthProgressionCard: View {
    let program: Program

    var body: some View {
        Card(.tile) {
            VStack(alignment: .leading, spacing: 12) {
                CardHeader(
                    title: "How you get stronger",
                    subtitle: program.strengthProgression.name
                )

                Text(program.strengthProgression.summary)
                    .font(.caption)
                    .foregroundStyle(Theme.dim)
                    .fixedSize(horizontal: false, vertical: true)

                VStack(alignment: .leading, spacing: 8) {
                    ForEach(Array(program.strengthProgression.rules.enumerated()), id: \.offset) { index, rule in
                        NumberedRuleRow(number: index + 1, text: rule)
                    }
                }
            }
        }
    }
}

/// The single start-date control for the fixed weekly plan — one anchor
/// shared by every weekday's `ProgramClock` position, stored per program
/// and always the ACTIVE program's (`ProgramLibrary.activePlanID`). Reads/writes straight through `programStore`
/// (no local `@State` mirror) so an edit here is reflected immediately
/// wherever the date is shown — no revision-bump/`onChange` plumbing.
struct ProgramStartDateCard: View {
    let programStore: ProgramProgressStore

    var body: some View {
        Card(.tile) {
            AdaptiveRow(spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Start date")
                        .font(.subheadline)
                        .fontWeight(.semibold)
                    Text("The day week 1 begins")
                        .font(.caption)
                        .foregroundStyle(Theme.dim)
                }
                Spacer(minLength: 0)
                DatePicker(
                    "Start",
                    selection: Binding(
                        get: { programStore.startDate(for: ProgramLibrary.activePlanID(store: programStore)) },
                        set: { newDate in
                            programStore.setStartDate(Calendar.current.startOfDay(for: newDate), for: ProgramLibrary.activePlanID(store: programStore))
                        }
                    ),
                    displayedComponents: .date
                )
                .labelsHidden()
                .tint(Theme.ink)
                .accessibilityLabel("Program start date")
                .accessibilityValue(Self.accessibilityDateFormatter.string(from: programStore.startDate(for: ProgramLibrary.activePlanID(store: programStore))))
            }
        }
    }

    /// `.labelsHidden()` drops the DatePicker's own "Start" label from the
    /// accessibility tree, leaving VoiceOver/UI automation with no name
    /// and no announced value for this control — the explicit
    /// label/value above fixes that; this formatter
    /// backs the value so it reads the same date shown on screen, not a
    /// raw `Date` description.
    private static let accessibilityDateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        return formatter
    }()
}

private struct NumberedRuleRow: View {
    let number: Int
    let text: String

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Text("\(number)")
                .font(.caption2)
                .fontWeight(.bold)
                .foregroundStyle(Theme.frame)
                .frame(width: 20, height: 20)
                .background(Theme.ink)
                .clipShape(Circle())
            Text(text)
                .font(.caption)
                .foregroundStyle(Theme.ink)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
