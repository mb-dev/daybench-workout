import SwiftUI
import WorkoutCore
import WorkoutFlow

/// Stands where today's session would be while the athlete's training has
/// not reached the phone. Nothing is planned meanwhile, and history stays.
struct TrainingPendingCard: View {
    private let sync = DefinitionSync.shared
    private let pairing = LaptopPairing.shared

    @State private var choosesProgram = false

    private var isPaired: Bool { pairing.server != nil && !pairing.needsPairing }

    var body: some View {
        Card(.tile) {
            VStack(alignment: .leading, spacing: 10) {
                if isPaired {
                    CardHeader(title: "Getting your training from \(pairing.computer ?? "your computer")")
                    if sync.isChecking {
                        HStack(spacing: 8) {
                            SwiftUI.ProgressView()
                            Text("Checking…")
                                .sessionFont(12)
                                .foregroundStyle(Theme.dim)
                        }
                    } else {
                        if let summary = sync.lastResult?.summary {
                            note(summary)
                        }
                        Button("Retry") {
                            Task { await sync.check() }
                        }
                        .buttonStyle(.bordered)
                        .tint(Theme.ink)
                        .accessibilityIdentifier("training-retry")
                    }
                } else {
                    CardHeader(title: "Connect your computer")
                    note("Your program is not in the app. It is kept on your computer now: make a pairing link there and open it on this phone.")
                    Button("Choose another program") {
                        choosesProgram = true
                    }
                    .buttonStyle(.bordered)
                    .tint(Theme.ink)
                    .accessibilityIdentifier("training-choose-program")
                }
                note("Your history and logged sets are all here.")
            }
        }
        .accessibilityIdentifier("training-pending")
        .sheet(isPresented: $choosesProgram) {
            ProgramPickerView { pickedID in
                choosesProgram = false
                AthleteStore.shared.setAwaitingTraining(false)
                ProgramProgressStore.shared.activePlanID = pickedID
            }
        }
    }

    private func note(_ text: String) -> some View {
        Text(text)
            .sessionFont(12)
            .foregroundStyle(Theme.dim)
            .fixedSize(horizontal: false, vertical: true)
    }
}
