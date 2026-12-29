import Foundation
import SwiftData
import WorkoutCore

/// The logbook behind "Look around with sample data": two weeks of made-up
/// training on the ready-made program, in memory only (see `SampleData`).
@MainActor
public enum SampleTraining {
    public static func begin(now: Date = .now) -> ModelContainer {
        SampleData.begin()
        // The ready-made program, whatever a computer has sent before.
        ContentRegistry.shared.reset()
        let container = makeInMemoryModelContainer()
        let programStore = ProgramProgressStore.shared
        programStore.activePlanID = ProgramLibrary.planID
        DesignFixtures.seedReadmeHistoryFixture(
            modelContext: container.mainContext,
            programStore: programStore,
            today: now,
            includingToday: false
        )
        return container
    }

    /// Back to the person's own settings and definitions. The caller drops
    /// the container, and with it the made-up history.
    public static func end() {
        SampleData.end()
        ContentRegistry.shared.reset()
        ContentActivation.restoreActiveVersion()
    }
}

/// Who has to be asked what to train on.
@MainActor
public enum FirstRun {
    /// An install that has history but no recorded choice of program goes on
    /// with what it last trained on, so only a new one sees the first screen.
    public static func keepProgram(context: ModelContext, programStore: ProgramProgressStore = .shared) {
        guard programStore.activePlanID == nil else { return }
        let sessions = (try? context.fetch(
            FetchDescriptor<WorkoutSession>(sortBy: [SortDescriptor(\.date, order: .reverse)])
        )) ?? []
        let hasOther = ((try? context.fetchCount(FetchDescriptor<CardioSessionLog>())) ?? 0) > 0
            || ((try? context.fetchCount(FetchDescriptor<BodyWeightEntry>())) ?? 0) > 0
        guard !sessions.isEmpty || hasOther else { return }
        programStore.activePlanID = sessions.lazy.compactMap(\.programID).first ?? ProgramLibrary.planID
    }

    /// Programs that did not come with the app: here, the ones a computer sent.
    public static func addedPrograms(registry: ContentRegistry = .shared) -> [ProgramDefinition] {
        let shipped = Set(BundledContent.snapshot().programs.map(\.id))
        return registry.snapshot.programs.filter { !shipped.contains($0.id) }.sorted { $0.name < $1.name }
    }
}
