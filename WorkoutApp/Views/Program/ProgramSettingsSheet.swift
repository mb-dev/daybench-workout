import SwiftUI
import WorkoutCore

/// The ⚙ sheet: the day week 1 begins, and how the program makes you
/// stronger.
struct ProgramSettingsSheet: View {
    let programStore: ProgramProgressStore
    let today: Date
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Card(.tile) {
                        AdaptiveRow {
                            Text("Now").sessionFont(14).foregroundStyle(Theme.dim)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            Text(ProgramLibrary.weekText(on: today, store: programStore))
                                .sessionFont(14, weight: .semibold)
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
            .navigationTitle("Program settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}
