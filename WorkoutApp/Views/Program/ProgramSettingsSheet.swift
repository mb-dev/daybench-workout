import SwiftUI
import WorkoutCore

/// The ⚙ sheet — Concept C's contract: the start-date editor plus the
/// strength-progression philosophy text, both pulled out of the main
/// scroll (`09-program-children.html` F3). Also names the resolved
/// current position, since the sheet is the one place that still spells
/// out "M1 · W2 · wk 4" in full once the main scroll's cards go terser.
struct ProgramSettingsSheet: View {
    let programStore: ProgramProgressStore
    let position: ProgramClock.Position
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Card(.tile) {
                        HStack {
                            Text("Current position").sessionFont(12).foregroundStyle(Theme.dim)
                            Spacer()
                            Text("M\(position.macrocycle) · W\(position.wave) · wk \(position.weekInCycle)")
                                .sessionMono(12, weight: .semibold)
                                .foregroundStyle(Theme.ink)
                        }
                    }
                    ProgramStartDateCard(programStore: programStore)
                    StrengthProgressionCard(program: ProgramLibrary.current)
                }
                .padding()
            }
            .background(Theme.bg)
            .preferredColorScheme(.dark)
            .navigationTitle("Program Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}
