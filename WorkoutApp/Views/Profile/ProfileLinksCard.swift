import SwiftUI
import WorkoutCore
import WorkoutFlow

/// Plain nav rows into the two existing utility screens. No third
/// settings/export surface: this only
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
            Button {
                navigate(.exportDetail)
            } label: {
                linkRow(title: "Export", subtitle: "CloudKit backup")
            }
            .buttonStyle(.plain)
        }
        .sheet(isPresented: $showingProgramSettings) {
            ProgramSettingsSheet(programStore: programStore, position: position)
                .presentationDragIndicator(.visible)
        }
    }

    private func linkRow(title: String, subtitle: String) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 1) {
                Text(title).sessionFont(13).foregroundStyle(Theme.ink)
                Text(subtitle).sessionFont(11).foregroundStyle(Theme.faint)
            }
            Spacer()
            Image(systemName: "chevron.right")
                .sessionFont(11, weight: .semibold)
                .foregroundStyle(Theme.faint)
        }
        .padding(.vertical, 3)
        .contentShape(Rectangle())
    }
}
