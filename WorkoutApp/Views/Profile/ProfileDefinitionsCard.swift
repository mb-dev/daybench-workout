import SwiftUI
import WorkoutCore
import WorkoutFlow

/// Which edition of the program is running and whether the laptop has a
/// newer one. Definitions are pulled from the laptop automatically (see
/// `DefinitionSync`); this card shows the outcome of the last check and
/// lets the athlete run one now. Read-only otherwise: the app never edits
/// definitions.
struct ProfileDefinitionsCard: View {
    private let sync = DefinitionSync.shared

    private var programLine: String {
        guard let program = ProgramLibrary.activeProgram() else { return "Program not on this phone yet" }
        return "\(program.name) · version \(program.version)"
    }

    private var statusLine: String {
        guard let result = sync.lastResult, let at = sync.lastCheckAt else { return "Not checked yet." }
        return "\(at.formatted(date: .abbreviated, time: .shortened)): \(result.summary)"
    }

    var body: some View {
        Card(.tile) {
            VStack(alignment: .leading, spacing: 10) {
                CardHeader(title: "Program version", subtitle: "\(programLine) · from \(sync.activeOriginDescription.lowercased())")
                Text(statusLine)
                    .sessionFont(11)
                    .foregroundStyle(Theme.faint)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("definitions-status")
                Button {
                    Task { await sync.check() }
                } label: {
                    if sync.isChecking {
                        SwiftUI.ProgressView()
                    } else {
                        Text("Check laptop for updates")
                    }
                }
                .buttonStyle(.bordered)
                .disabled(sync.isChecking)
            }
        }
    }
}
