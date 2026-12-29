import SwiftUI
import WorkoutCore
import WorkoutFlow

/// Every day resolves per-date through `ProgramLibrary`, not from a
/// browsable library. This tab shows today's primary workout and any
/// optional support templates the active program offers for the same
/// date.
struct NotStartedView: View {
    private struct OptionalPurposeSectionModel: Identifiable {
        var purpose: String
        var plans: [SessionPlan]

        var id: String { purpose }
    }

    var engine: SessionEngine
    @Binding var selectedTab: AppTab
    private let calendar = Calendar.mondayFirst

    private var today: Date { engine.clock.now() }

    private var todayPlans: TodayPlans {
        ProgramLibrary.todayPlans(on: today, calendar: calendar, store: engine.programStore, overrides: .shared)
    }

    private var optionalPurposeSections: [OptionalPurposeSectionModel] {
        todayPlans.listedOptionalByPurpose
            .map { OptionalPurposeSectionModel(purpose: $0.key, plans: $0.value) }
            .sorted { $0.purpose < $1.purpose }
    }

    var body: some View {
        if ProgramLibrary.isWaitingForTraining(store: engine.programStore) {
            VStack(spacing: 0) {
                TabHeader(title: "Session", subtitle: "")
                ScrollView {
                    TrainingPendingCard().padding()
                }
            }
            .background(Theme.bg)
        } else {
            sessions
        }
    }

    private var sessions: some View {
        VStack(spacing: 0) {
            TabHeader(title: "Session", subtitle: todayPlans.primary.name)
            ScrollView {
                VStack(spacing: 20) {
                    TodayCard(plan: todayPlans.primary, engine: engine, selectedTab: $selectedTab)
                    ForEach(optionalPurposeSections) { section in
                        OptionalPurposePlansSection(
                            purpose: section.purpose,
                            plans: section.plans,
                            engine: engine,
                            selectedTab: $selectedTab
                        )
                    }
                }
                .padding()
            }
        }
        .background(Theme.bg)
    }
}
