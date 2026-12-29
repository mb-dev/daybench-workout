import SwiftUI
import SwiftData
import WorkoutCore
import WorkoutFlow

/// Concept A ("Four Questions") — see `design/exploration/06-progress-tab.html`
/// and its "CHOSEN (owner)" interaction contract. The tab itself renders
/// zero charts: one headline + sparkline per pillar (strength, aerobic
/// base, mobility, training rhythm), everything administrative demoted to a
/// quiet pill row. Every existing chart moved into a one-tap-deep detail
/// screen rather than being rewritten — see `ProgressDetailScreens.swift`.
struct ProgressView: View {
    @Binding var selectedTab: AppTab

    @Query(sort: \LoggedSet.date) private var loggedSets: [LoggedSet]
    @Query(sort: \CardioSessionLog.date) private var cardioLogs: [CardioSessionLog]
    @Query(sort: \WorkoutSession.date, order: .reverse) private var workoutSessions: [WorkoutSession]
    @Query(sort: \BodyWeightEntry.date, order: .reverse) private var bodyWeightEntries: [BodyWeightEntry]

    private var position: ProgramClock.Position { ProgramLibrary.clock().position(on: .now) }

    /// Without the program there is no week to name and no lifts it tracks.
    private var isWaiting: Bool { ProgramLibrary.isWaitingForTraining() }

    var body: some View {
        RoutedTabStack(tab: .progress) {
            VStack(spacing: 0) {
                TabHeader(title: "Progress", subtitle: isWaiting ? "" : position.headerSubtitle)
                ScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        if !isWaiting {
                            StrengthHeadlineCard(loggedSets: loggedSets, bodyWeightEntries: bodyWeightEntries)
                        }
                        AerobicHeadlineCard(cardioLogs: cardioLogs)
                        if !Catalog.benchmarks.isEmpty {
                            MobilityHeadlineCard(
                                loggedSets: loggedSets,
                                bodyWeightEntries: bodyWeightEntries,
                                selectedTab: $selectedTab
                            )
                        }
                        ShowingUpCard(workoutSessions: workoutSessions, selectedTab: $selectedTab)
                        ProgressAdminRow(
                            bodyWeightEntries: bodyWeightEntries,
                            workoutSessions: workoutSessions,
                            loggedSets: loggedSets
                        )
                        .padding(.top, 2)
                    }
                    .padding(12)
                }
            }
            .background(Theme.bg)
            .preferredColorScheme(.dark)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar(.hidden, for: .navigationBar)
            .appRouteDestinations()
        }
    }
}
