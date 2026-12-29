import XCTest
import SwiftData
@testable import WorkoutFlow
@testable import WorkoutCore

final class TempoExerciseLedgerTests: XCTestCase {
    private let weightedMobilityID = "practice-butterfly-press"
    private let bladeRaiseID = "practice-blade-raise"
    private let bandHipIRID = "practice-hip-turn-lying"

    @MainActor
    private func makeEngine() -> (SessionEngine, ModelContext) {
        let container = try! ModelContainer(
            for: appSchema,
            configurations: ModelConfiguration(schema: appSchema, isStoredInMemoryOnly: true)
        )
        let context = ModelContext(container)
        let clock = ManualClock(now: Date(timeIntervalSince1970: 1_700_000_000))
        let engine = SessionEngine(
            clock: clock,
            programStore: ProgramProgressStore(backing: InMemoryProgramProgressBacking(), clock: clock),
            announcer: SilentAnnouncer()
        )
        engine.modelContext = context
        return (engine, context)
    }

    private func makePlan(items: [PlannedItem]) -> SessionPlan {
        SessionPlan(
            dayID: "test-tempo-ledger",
            dayName: "Test",
            category: .mobility,
            wave: 1,
            isTestWeek: false,
            roundStyle: .circuit,
            items: items
        )
    }

    private func makeItem(id: String = "item-1") -> PlannedItem {
        PlannedItem(id: id, round: 1, role: .work, exerciseID: weightedMobilityID, exerciseName: "Loaded Butterfly", prescription: .tempo)
    }

    @MainActor
    private func exerciseRow(_ engine: SessionEngine, itemID: String) -> ExerciseRowModel? {
        engine.rows.compactMap { row -> ExerciseRowModel? in
            guard case .exercise(let model) = row, model.itemID == itemID else { return nil }
            return model
        }.first
    }

    @MainActor
    func testWeightedTempoExercisePersistsAsTempoLedgerRowExcludedFromStrengthScoring() throws {
        let (engine, context) = makeEngine()
        let item = makeItem()
        XCTAssertTrue(engine.start(plan: makePlan(items: [item])))

        engine.setLoad(25, field: LoggedSetField.totalLoadID, for: item.id)
        engine.completeTempoItem(item)

        let sets = try context.fetch(FetchDescriptor<LoggedSet>())
        let set = try XCTUnwrap(sets.first { $0.exerciseID == weightedMobilityID })
        XCTAssertTrue(set.isTempoEntry)
        XCTAssertNotNil(set.targetReps)
        XCTAssertFalse(set.contributesToStrengthProgress)
        XCTAssertFalse(set.contributesToHardSetVolume)
    }

    @MainActor
    func testTempoOccurrenceStateDoesNotLeakIntoNextOccurrence() throws {
        let (engine, _) = makeEngine()
        let firstItem = makeItem(id: "item-1")
        let secondItem = makeItem(id: "item-2")
        XCTAssertTrue(engine.start(plan: makePlan(items: [firstItem, secondItem])))

        engine.setLoad(20, field: LoggedSetField.totalLoadID, for: firstItem.id)
        engine.completeTempoItem(firstItem)

        XCTAssertEqual(engine.entry(for: secondItem.id).loads[LoggedSetField.totalLoadID, default: 0], 0)
        XCTAssertEqual(engine.entry(for: secondItem.id).status, .pending)
    }

    @MainActor
    func testLoadedBladeRaiseActivityShowsAndPersistsWeight() throws {
        let (engine, context) = makeEngine()
        let exercise = try XCTUnwrap(Catalog.exercise(id: bladeRaiseID))
        let item = PlannedItem(
            id: "blade-raise",
            round: 1,
            role: .work,
            exerciseID: exercise.id,
            exerciseName: exercise.name,
            prescription: .tempo
        )
        XCTAssertTrue(engine.start(plan: makePlan(items: [item])))

        var row = try XCTUnwrap(exerciseRow(engine, itemID: item.id))
        XCTAssertFalse(row.usesStationControls)
        XCTAssertTrue(row.pills.contains { $0.id == LoggedSetField.totalLoadID && $0.label == "load" })
        XCTAssertTrue(engine.entryEditorModel(for: item).fields.contains {
            $0.id == ExerciseEntryEditorFieldID.load(LoggedSetField.totalLoadID)
        })

        engine.setLoad(5, field: LoggedSetField.totalLoadID, for: item.id)
        row = try XCTUnwrap(exerciseRow(engine, itemID: item.id))
        XCTAssertTrue(row.pills.contains { $0.id == LoggedSetField.totalLoadID && $0.value.hasPrefix("5") })

        engine.completeTempoItem(item)

        let sets = try context.fetch(FetchDescriptor<LoggedSet>())
            .filter { $0.exerciseID == bladeRaiseID }
        XCTAssertEqual(sets.count, 2)
        XCTAssertTrue(sets.allSatisfy { abs($0.totalLoad(in: .current) - 5) < 0.01 })
        XCTAssertEqual(Set(sets.compactMap(\.targetReps)), Set([9]))

        row = try XCTUnwrap(exerciseRow(engine, itemID: item.id))
        XCTAssertEqual(row.placement, .done)
        XCTAssertNotNil(row.editableSetID)
        XCTAssertTrue(row.pills.contains { $0.id == LoggedSetField.totalLoadID && $0.value.hasPrefix("5") })
        XCTAssertEqual(engine.loggedSets(for: item).count, 2)

        let correction = LoggedSetCorrection(
            fieldDrafts: [
                LoggedSetEditFieldID.field(LoggedSetField.totalLoadID): "7.5",
                LoggedSetEditFieldID.field(LoggedSetField.repsID): "6",
            ],
            displayUnit: .current,
            note: "",
            exerciseID: exercise.id
        )
        XCTAssertTrue(engine.correctLoggedSets(engine.loggedSets(for: item), for: item, correction: correction))
        XCTAssertTrue(sets.allSatisfy { abs($0.totalLoad(in: .current) - 7.5) < 0.01 })

        row = try XCTUnwrap(exerciseRow(engine, itemID: item.id))
        XCTAssertTrue(row.pills.contains { $0.id == LoggedSetField.totalLoadID && $0.value.hasPrefix("7.5") })
    }

    @MainActor
    func testBandedHipInternalRotationShowsAndPersistsAdvertisedResistance() throws {
        let (engine, context) = makeEngine()
        let exercise = try XCTUnwrap(Catalog.exercise(id: bandHipIRID))
        let item = PlannedItem(
            id: "banded-hip-ir",
            round: 1,
            role: .work,
            exerciseID: exercise.id,
            exerciseName: exercise.name,
            prescription: .tempo
        )
        XCTAssertTrue(engine.start(plan: makePlan(items: [item])))

        var row = try XCTUnwrap(exerciseRow(engine, itemID: item.id))
        XCTAssertTrue(row.pills.contains { $0.id == LoggedSetField.bandLoadID && $0.label == "band" })
        XCTAssertTrue(engine.entryEditorModel(for: item).fields.contains {
            $0.id == ExerciseEntryEditorFieldID.load(LoggedSetField.bandLoadID)
                && $0.label == "band (\(WeightUnit.current.label))"
        })

        engine.setLoad(17, field: LoggedSetField.bandLoadID, for: item.id)
        row = try XCTUnwrap(exerciseRow(engine, itemID: item.id))
        XCTAssertTrue(row.pills.contains { $0.id == LoggedSetField.bandLoadID && $0.value.hasPrefix("17") })
        engine.completeTempoItem(item)

        let sets = try context.fetch(FetchDescriptor<LoggedSet>())
            .filter { $0.exerciseID == bandHipIRID }
        XCTAssertEqual(sets.count, 1)
        let bandField = try XCTUnwrap(sets.first?.fields.first { $0.id == LoggedSetField.bandLoadID })
        XCTAssertEqual(bandField.label, "band")
        XCTAssertEqual(bandField.weightValue?.value(in: .current), 17)
        XCTAssertFalse(sets[0].contributesToStrengthProgress)
    }
}
