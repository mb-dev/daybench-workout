import SwiftUI
import SwiftData
import WorkoutCore
import WorkoutFlow

/// The athlete's own data, reached via the person icon in Home's header
/// (`HomeView`). Bodyweight's ONE home, the gyms, and links
/// out to the two existing utility screens (Program settings, Export) —
/// no screen invents a third path to either.
struct ProfileView: View {
    @Query(sort: \BodyWeightEntry.date, order: .reverse) private var bodyWeightEntries: [BodyWeightEntry]
    @Environment(\.modelContext) private var modelContext
    @State private var athleteProfile = AthleteProfileStore.shared
    @State private var healthCardioSyncEnabled = HealthKitCardioImporter.isSyncEnabled
    let programStore: ProgramProgressStore
    let position: ProgramClock.Position

    init(programStore: ProgramProgressStore = .shared, position: ProgramClock.Position) {
        self.programStore = programStore
        self.position = position
    }

    private var startDate: Date { programStore.startDate(for: ProgramLibrary.activePlanID(store: programStore)) }

    var body: some View {
        VStack(spacing: 0) {
            TabHeader(
                title: "Profile",
                subtitle: "Training since \(startDate.formatted(.dateTime.month(.abbreviated).day()))"
            )
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if SampleData.isActive {
                        Card(.tile) {
                            CardHeader(
                                title: "Sample data",
                                subtitle: "Apple Health, GitHub and your computer are off while you look around."
                            )
                        }
                    } else {
                        athleteCard
                    }
                    if let next = AthleteStore.shared.upcoming(on: .now),
                       let program = ContentRegistry.shared.snapshot.program(id: next.program) {
                        Card(.tile) {
                            CardHeader(
                                title: "Next program",
                                subtitle: "\(program.name) · starts \(next.start.formatted(.dateTime.weekday().month().day()))"
                            )
                        }
                    }
                    ProfileBodyWeightCard(entries: bodyWeightEntries, programStartDate: startDate)
                    ProfileGymsCard()
                    if !SampleData.isActive {
                        ProfileDefinitionsCard()
                        GitHubConnectCard()
                    }
                    ProfileLinksCard(programStore: programStore, position: position)
                    Text("For general fitness, not medical advice. Check with a doctor before you start, and stop if something hurts.")
                        .sessionFont(11)
                        .foregroundStyle(Theme.dim)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 4)
                }
                .padding(12)
            }
        }
        .background(Theme.bg)
        .preferredColorScheme(.dark)
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(Theme.bg, for: .navigationBar)
        .toolbarBackground(.visible, for: .navigationBar)
    }

    private var athleteCard: some View {
        Card(.tile) {
            VStack(alignment: .leading, spacing: 10) {
                CardHeader(title: "Athlete", subtitle: "This install's profile")
                if let login = athleteProfile.githubLogin {
                    HStack(spacing: 10) {
                        Image(systemName: "person.crop.circle")
                            .foregroundStyle(.orange)
                        Text("GitHub · \(login)")
                            .sessionFont(13, weight: .semibold)
                            .foregroundStyle(Theme.ink)
                    }
                }
                Toggle("Import runs and stairs from Apple Health", isOn: $healthCardioSyncEnabled)
                    .font(.caption)
                    .onChange(of: healthCardioSyncEnabled) { _, enabled in
                        HealthKitCardioImporter.isSyncEnabled = enabled
                        if enabled {
                            Task { await HealthKitCardioImporter.shared.sync(modelContext: modelContext) }
                        }
                    }
                PrivacyPolicyLink()
            }
        }
    }
}

#Preview {
    NavigationStack {
        ProfileView(
            programStore: .shared,
            position: ProgramLibrary.clock().position(on: .now)
        )
    }
    .modelContainer(makePreviewContainer())
}
