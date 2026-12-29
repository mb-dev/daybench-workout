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

    @Environment(\.navigate) private var navigate

    var body: some View {
        Card(.tile) {
            Button {
                showingProgramSettings = true
            } label: {
                linkRow(title: "Program settings", subtitle: "start date · progression rules")
            }
            .buttonStyle(.plain)
            if !SampleData.isActive {
                Button {
                    navigate(.exportDetail)
                } label: {
                    linkRow(title: "Export", subtitle: "to your own computer")
                }
                .buttonStyle(.plain)
            }
            Link(destination: PrivacyPolicyLink.url) {
                linkRow(title: "Privacy policy", subtitle: "what is kept, what is sent, how to stop", icon: "arrow.up.right")
            }
        }
        .sheet(isPresented: $showingProgramSettings) {
            ProgramSettingsSheet(programStore: programStore, position: position)
                .presentationDragIndicator(.visible)
        }
    }

    private func linkRow(title: String, subtitle: String, icon: String = "chevron.right") -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 1) {
                Text(title).sessionFont(13).foregroundStyle(Theme.ink)
                Text(subtitle).sessionFont(11).foregroundStyle(Theme.faint)
            }
            Spacer()
            Image(systemName: icon)
                .sessionFont(11, weight: .semibold)
                .foregroundStyle(Theme.faint)
        }
        .padding(.vertical, 3)
        .contentShape(Rectangle())
    }
}
