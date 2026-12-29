import XCTest
@testable import WorkoutCore

final class ExerciseSelectionOptionsTests: XCTestCase {
    func testPickerOptionsHaveUniqueVisibleNames() {
        let options = Catalog.exerciseSelectionOptions(policy: .allCatalog)
        let names = options.map { $0.name.lowercased() }

        XCTAssertEqual(names.count, Set(names).count)
    }

    func testPickerPreservesSelectedCanonicalIdentity() {
        let options = Catalog.exerciseSelectionOptions(
            policy: .allCatalog,
            preferredID: "bb-machine-chest-press"
        )
        let bench = options.filter { $0.name == "Machine Chest Press" }

        XCTAssertEqual(bench.map(\.id), ["bb-machine-chest-press"])
    }

    func testPickerOtherwisePrefersPrimaryCatalogIdentity() {
        let options = Catalog.exerciseSelectionOptions(policy: .allCatalog)
        let bench = options.filter { $0.name == "Machine Chest Press" }

        XCTAssertEqual(bench.map(\.id), ["bb-machine-chest-press"])
    }

    func testPickerOnlyShowsExercisesAssignedToProgram() throws {
        let program = try XCTUnwrap(
            ContentRegistry.shared.snapshot.program(id: ProgramLibrary.planID)
        )
        let options = Catalog.exerciseSelectionOptions(
            policy: .swapPool(Array(program.referencedExerciseIDs)),
            preferredID: "bb-machine-chest-press"
        )

        XCTAssertTrue(options.allSatisfy { program.referencedExerciseIDs.contains($0.id) })
        XCTAssertTrue(options.contains { $0.id == "bb-machine-chest-press" })
        XCTAssertFalse(options.contains { $0.id == "bb-dumbbell-bench-press" })
    }

    func testCorrectionPickerCannotEscapeTheActiveProgram() throws {
        let program = try XCTUnwrap(
            ContentRegistry.shared.snapshot.program(id: ProgramLibrary.planID)
        )
        let options = Catalog.exerciseSelectionOptions(
            policy: .compatibleCorrections(sourceExerciseID: "bb-machine-chest-press"),
            preferredID: "bb-machine-chest-press",
            allowedIDs: program.referencedExerciseIDs
        )

        XCTAssertTrue(options.allSatisfy { program.referencedExerciseIDs.contains($0.id) })
        XCTAssertFalse(options.contains { $0.id == "bb-barbell-bench-press" })
    }

    func testCorrectionPolicyRejectsDifferentEffortAndLoadSchemas() {
        let options = Catalog.exerciseSelectionOptions(
            policy: .compatibleCorrections(sourceExerciseID: "bb-machine-chest-press")
        )

        XCTAssertTrue(options.contains { $0.id == "bb-barbell-overhead-press" })
        XCTAssertFalse(options.contains { $0.id == "bb-plank" })
        XCTAssertFalse(options.contains { $0.id == "assisted-chin-up" })
    }

    func testPickerRanksCurrentChoiceThenMatchingMovementCategory() throws {
        let source = try XCTUnwrap(Catalog.exercise(id: "bb-machine-chest-press"))
        let program = try XCTUnwrap(
            ContentRegistry.shared.snapshot.program(id: ProgramLibrary.planID)
        )
        let options = Catalog.exerciseSelectionOptions(
            policy: .compatibleCorrections(sourceExerciseID: source.id),
            preferredID: source.id
        ).filter { program.referencedExerciseIDs.contains($0.id) }

        XCTAssertEqual(options.first?.id, source.id)

        let matchingIndices = options.indices.filter {
            options[$0].patternID == source.patternID
        }
        let otherIndices = options.indices.filter {
            options[$0].patternID != source.patternID
        }
        XCTAssertFalse(matchingIndices.isEmpty)
        XCTAssertFalse(otherIndices.isEmpty)
        XCTAssertLessThan(
            try XCTUnwrap(matchingIndices.max()),
            try XCTUnwrap(otherIndices.min())
        )
    }
}
