import SwiftUI
import WorkoutCore
import WorkoutFlow

/// The first screen, for a person with no program yet: train on a ready-made
/// program, bring one from a computer, or look around first.
struct WelcomeView: View {
    /// A pairing link opened from outside while this screen is up.
    @Binding var openedLink: URL?
    let onPicked: (String) -> Void
    let onLookAround: () -> Void

    private enum Step: Hashable {
        case pickProgram, connect
    }

    @State private var path: [Step] = []
    @State private var isPreparingSample = false

    private var readyMade: ProgramDefinition? {
        ContentRegistry.shared.snapshot.program(id: ProgramLibrary.planID)
    }

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                VStack(alignment: .leading, spacing: 28) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Daybench")
                            .sessionFont(32, weight: .bold)
                            .foregroundStyle(Theme.ink)
                        Text("Train from a program, set by set.")
                            .sessionFont(15)
                            .foregroundStyle(Theme.dim)
                    }
                    .padding(.top, 48)

                    choice(
                        "Start a ready-made program",
                        note: "Push, pull, legs, three days a week. No account or computer needed.",
                        rank: .main,
                        identifier: "welcome-start",
                        action: startReadyMade
                    )
                    choice(
                        "Connect my computer",
                        note: "Train on a program of your own, kept on your computer. Needs a Mac and some setup.",
                        identifier: "welcome-connect"
                    ) { path = [.connect] }
                    choice(
                        "Look around with sample data",
                        note: "Made-up workouts to try every screen. Nothing is saved or sent.",
                        identifier: "welcome-sample",
                        action: lookAround
                    )
                    .disabled(isPreparingSample)

                    VStack(alignment: .leading, spacing: 8) {
                        Text("For general fitness, not medical advice. Check with a doctor before you start.")
                            .sessionFont(13)
                            .foregroundStyle(Theme.dim)
                        PrivacyPolicyLink()
                    }
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 24)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollBounceBehavior(.basedOnSize)
            .background(Theme.bg)
            .toolbarVisibility(.hidden, for: .navigationBar)
            .navigationDestination(for: Step.self) { step in
                switch step {
                case .pickProgram:
                    ProgramPickerView(onPicked: onPicked)
                case .connect:
                    ConnectComputerView(openedLink: $openedLink, onPicked: onPicked, onReadyMade: startReadyMade)
                }
            }
        }
        .tint(Theme.ink)
        .preferredColorScheme(.dark)
        .onChange(of: openedLink, initial: true) { _, link in
            if link != nil, path != [.connect] { path = [.connect] }
        }
    }

    private func choice(
        _ title: String,
        note: String,
        rank: ButtonRank = .second,
        identifier: String,
        action: @escaping () -> Void
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            CTAButton(title: title, rank: rank, action: action)
                .accessibilityIdentifier(identifier)
            Text(note)
                .sessionFont(13)
                .foregroundStyle(Theme.dim)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    /// The one that comes with the app; a list only where there is a choice.
    private func startReadyMade() {
        if let readyMade, FirstRun.addedPrograms().isEmpty {
            onPicked(readyMade.id)
        } else {
            path.append(.pickProgram)
        }
    }

    private func lookAround() {
        isPreparingSample = true
        // Lets the button show it was pressed before the history is made.
        Task { @MainActor in
            await Task.yield()
            onLookAround()
        }
    }
}

#Preview {
    WelcomeView(openedLink: .constant(nil), onPicked: { _ in }, onLookAround: {})
}
