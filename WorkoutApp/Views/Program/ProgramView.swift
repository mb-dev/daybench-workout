import SwiftUI
import SwiftData
import WorkoutCore
import WorkoutFlow

/// Concept C ("Changes Ahead") — see `design/exploration/07-program-tab.html`
/// and its "CHOSEN (owner)" interaction contract: position card, this
/// week, one merged "changes ahead" event list. Killed from the old tab:
/// the overview/pillar card (Home covers it), the standalone rotation
/// table (absorbed into the event list + wave detail), the standalone
/// test-week card (now an event), "Planned Week" (replaced by
/// `ThisWeekCard`), and the progression-philosophy card (moved behind ⚙).
struct ProgramView: View {
    var sessionVM: SessionEngine
    @Binding var selectedTab: AppTab
    @Query(sort: \WorkoutSession.date, order: .reverse) private var workoutSessions: [WorkoutSession]
    @State private var showingSettings = false

    private let programStore = ProgramProgressStore.shared
    private var today: Date { sessionVM.clock.now() }
    private var clockPosition: ProgramClock.Position { ProgramLibrary.clock(store: programStore).position(on: today) }

    private var isWaiting: Bool { ProgramLibrary.isWaitingForTraining(store: programStore) }

    var body: some View {
        RoutedTabStack(tab: .program) {
            VStack(spacing: 0) {
                HStack(alignment: .top) {
                    TabHeader(title: "Program", subtitle: isWaiting ? "" : clockPosition.headerSubtitle)
                    Button {
                        showingSettings = true
                    } label: {
                        Image(systemName: "gearshape")
                            .sessionFont(15)
                            .foregroundStyle(Theme.faint)
                            .frame(width: 30, height: 30)
                            .overlay { Circle().stroke(Theme.edge, lineWidth: 1) }
                    }
                    .padding(.top, 10)
                    .padding(.trailing, 16)
                }
                ScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        if isWaiting {
                            TrainingPendingCard()
                        } else {
                            ProgramPositionCard(position: clockPosition)
                            ThisWeekCard(sessionVM: sessionVM, selectedTab: $selectedTab, workoutSessions: workoutSessions, referenceDate: today)
                            ChangesAheadCard(position: clockPosition, programStore: programStore, referenceDate: today)
                        }
                    }
                    .padding(12)
                }
            }
            .background(Theme.bg)
            .preferredColorScheme(.dark)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar(.hidden, for: .navigationBar)
            .sheet(isPresented: $showingSettings) {
                ProgramSettingsSheet(programStore: programStore, position: clockPosition)
                    .presentationDragIndicator(.visible)
            }
            .appRouteDestinations()
        }
    }
}

#Preview {
    @Previewable @State var tab = AppTab.program
    ProgramView(sessionVM: SessionEngine(), selectedTab: $tab)
}
