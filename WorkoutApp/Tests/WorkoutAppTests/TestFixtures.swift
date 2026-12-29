import SwiftData
import XCTest
import WorkoutCore
import WorkoutFlow
@testable import WorkoutApp

/// Shared test-only fixtures. `strengthPlan` is a four-station,
/// two-round `SessionPlan` built from real Monday catalog content —
/// session/persistence mechanics tests need *a* concrete strength plan
/// with real exercises but don't care which wave is "due", so this
/// sidesteps `ProgramClock` entirely rather than pinning an arbitrary
/// position.
enum TestFixture {
    static let stationIDs = [
        "front-squat",
        "incline-dumbbell-press",
        "one-arm-db-row",
        "suitcase-hold-carry",
    ]

    static var strengthPlan: SessionPlan {
        var items: [PlannedItem] = []
        for round in 1...2 {
            for exerciseID in stationIDs {
                let exercise = Catalog.exercise(id: exerciseID)!
                items.append(PlannedItem(
                    id: "test-r\(round)-\(exerciseID)",
                    round: round,
                    role: .work,
                    slotID: "test-\(exerciseID)",
                    exerciseID: exerciseID,
                    exerciseName: exercise.name,
                    prescription: .effort(reps: 4...6, note: nil),
                    swapPool: exerciseID == "front-squat"
                        ? ["front-squat", "barbell-back-squat", "heavy-split-squat"]
                        : [exerciseID]
                ))
            }
            if round < 2 {
                items.append(PlannedItem(
                    id: "test-r\(round)-stretch",
                    round: round,
                    role: .restStretch,
                    exerciseID: "practice-rest-chest",
                    exerciseName: "Wall Pec Stretch",
                    prescription: .tempo
                ))
            }
        }
        return SessionPlan(
            dayID: "test-strength-workout",
            dayName: "Test Strength Workout",
            category: .strength,
            wave: 1,
            isTestWeek: false,
            roundStyle: .stations,
            items: items
        )
    }

    /// One tempo item as a whole mobility session.
    static func tempoPlan(exercise: Exercise, isTestWeek: Bool = false) -> SessionPlan {
        SessionPlan(
            dayID: "test-tempo-workout",
            dayName: "Test Tempo Workout",
            category: .mobility,
            wave: 1,
            isTestWeek: isTestWeek,
            roundStyle: .circuit,
            items: [
                PlannedItem(
                    id: "test-tempo-r1",
                    round: 1,
                    role: .work,
                    slotID: "test-tempo",
                    exerciseID: exercise.id,
                    exerciseName: exercise.name,
                    prescription: .tempo
                ),
            ]
        )
    }
}

/// Fills and confirms every station of the engine's current round.
@MainActor
func confirmCurrentRound(_ engine: SessionEngine, load: Double = 50, reps: Double = 5) {
    guard case .stations(_, let indices) = engine.currentGroup, let state = engine.state else { return }
    for index in indices {
        guard let item = state.plan.items[safe: index] else { continue }
        let exercise = engine.exercise(for: item)
        for field in engine.targets.loadFields(for: item, exercise: exercise) {
            engine.setLoad(load, field: field.id, for: item.id)
        }
        engine.setEffort(reps, for: item.id)
        engine.confirmEntry(for: item)
    }
}

/// Shared in-memory `ModelContainer` for tests that need SwiftData
/// persistence — one place to keep the schema/config in sync rather than
/// a private copy per test file.
func makeTestContainer() throws -> ModelContainer {
    let config = ModelConfiguration(schema: appSchema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)
    return try ModelContainer(for: appSchema, configurations: config)
}
