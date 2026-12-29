import SwiftUI
import WorkoutCore
import WorkoutFlow

/// Plain nav rows into the two existing utility screens, and the privacy
/// policy. No third settings/export surface: this only
/// links to `ProgramSettingsSheet` (already presented from Program's ⚙)
/// and `ExportDetailView` (already reached from Progress's admin row).
struct ProfileLinksCard: View {
    let programStore: ProgramProgressStore
    let position: ProgramClock.Position
    @State private var showingProgramSettings = false

    @State private var alerts = WorkoutNotificationCoordinator.shared
    @Environment(\.navigate) private var navigate

    var body: some View {
        Card(.tile) {
            Button {
                showingProgramSettings = true
            } label: {
                linkRow(title: "Program settings", subtitle: "Start date")
            }
            .buttonStyle(.plain)
            if !SampleData.isActive {
                Button {
                    navigate(.exportDetail)
                } label: {
                    linkRow(title: "Computer and coach", subtitle: "Send your log, get your program")
                }
                .buttonStyle(.plain)
            }
            if alerts.isDeclined {
                Button {
                    alerts.answerRestAlerts(true)
                } label: {
                    linkRow(title: "Rest alerts", subtitle: "Off. Tap to be told when a rest is over")
                }
                .buttonStyle(.plain)
            }
            Link(destination: PrivacyPolicyLink.url) {
                linkRow(title: "Privacy policy", subtitle: "What is kept, what is sent, how to stop", icon: "arrow.up.right")
            }
        }
        .sheet(isPresented: $showingProgramSettings) {
            ProgramSettingsSheet(programStore: programStore, today: .now)
                .presentationDragIndicator(.visible)
        }
    }

    private func linkRow(title: String, subtitle: String, icon: String = "chevron.right") -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 1) {
                Text(title).sessionFont(15).foregroundStyle(Theme.ink)
                Text(subtitle).sessionFont(13).foregroundStyle(Theme.dim)
            }
            Spacer()
            Image(systemName: icon)
                .sessionFont(11, weight: .semibold)
                .foregroundStyle(Theme.faint)
        }
        .frame(minHeight: 44)
        .contentShape(Rectangle())
    }
}
