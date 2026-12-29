import SwiftUI
import WorkoutCore
import WorkoutFlow

/// Which program is running, where it came from, and whether the computer
/// has a newer one. Definitions are pulled from it automatically (see
/// `DefinitionSync`); this card shows the outcome of the last check and
/// lets the athlete run one now. Read-only otherwise: the app never edits
/// definitions.
struct ProfileDefinitionsCard: View {
    private let sync = DefinitionSync.shared

    private var program: ProgramDefinition? { ProgramLibrary.activeProgram() }

    private var statusLine: String {
        guard let result = sync.lastResult, let at = sync.lastCheckAt else { return "Not checked yet." }
        return "\(at.formatted(date: .abbreviated, time: .shortened)): \(result.summary)"
    }

    var body: some View {
        Card(.tile) {
            VStack(alignment: .leading, spacing: 10) {
                CardHeader(title: program?.name ?? "Your program is not on this phone yet", subtitle: program == nil ? nil : sync.activeOriginDescription)
                Text(statusLine)
                    .sessionFont(13)
                    .foregroundStyle(Theme.dim)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("definitions-status")
                Button {
                    Task { await sync.check() }
                } label: {
                    if sync.isChecking {
                        SwiftUI.ProgressView()
                    } else {
                        Text("Check for a new program")
                    }
                }
                .buttonStyle(.app(.second))
                .disabled(sync.isChecking)
            }
        }
    }
}
