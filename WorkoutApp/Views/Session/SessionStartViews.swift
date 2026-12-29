import SwiftData
import SwiftUI
import WorkoutCore
import WorkoutFlow

/// The Session tab while no workout runs: the same answer about today as
/// Home, and nothing else.
struct NotStartedView: View {
    var engine: SessionEngine
    @Binding var selectedTab: AppTab
    @Query(sort: \WorkoutSession.date, order: .reverse) private var sessions: [WorkoutSession]

    private var isWaiting: Bool { ProgramLibrary.isWaitingForTraining(store: engine.programStore) }

    var body: some View {
        VStack(spacing: 0) {
            TabHeader(title: "Session", subtitle: "")
            ScrollView {
                VStack(spacing: 20) {
                    if isWaiting {
                        TrainingPendingCard()
                    } else {
                        TodaySection(
                            reading: TodayReading(sessions: sessions, engine: engine),
                            engine: engine,
                            selectedTab: $selectedTab
                        )
                    }
                }
                .padding(12)
            }
        }
        .background(Theme.bg)
    }
}
