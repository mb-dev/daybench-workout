import XCTest
@testable import WorkoutCore

/// Import-pipeline behavior: all-or-nothing validation with a specific
/// error for every failure class, and stable content-hash identity.
final class ContentImportTests: XCTestCase {
    private let minimalEvidence = """
    "evidence": { "usefulness": 3, "functionalArea": "Pattern", "programRole": "Test", "station": "test", "sources": ["Test Source"], "trackingRule": "Track exact exercise history." }
    """

    private func minimalPack(exercises: String = """
        [ { "id": "ex-1", "name": "Thing", "pattern": "Pattern", "category": "strength",
            "evidence": { "usefulness": 3, "functionalArea": "Pattern", "programRole": "Test", "station": "test", "sources": ["Test Source"], "trackingRule": "Track exact exercise history." } } ]
        """) -> (name: String, data: Data) {
        (name: "pack.json", data: Data("""
        { "schema_version": 2, "kind": "exercise-pack", "id": "pack", "name": "Pack", "exercises": \(exercises) }
        """.utf8))
    }

    private func minimalProgram(
        schemaVersion: Int = 1,
        days: String = """
        [ { "id": "day", "name": "Day", "category": "strength", "roundStyle": "stations",
            "items": [ { "type": "rounds", "count": 3, "items": [
              { "type": "slot", "id": "s1", "role": "Role", "variants": ["ex-1"], "scheme": { "rounds": 3, "reps": "5-8" } }
            ] } ] } ]
        """,
        schedule: String = """
        { "mode": "weekday", "days": { "sunday": "day", "monday": "day", "tuesday": "day",
          "wednesday": "day", "thursday": "day", "friday": "day", "saturday": "day" } }
        """
    ) -> (name: String, data: Data) {
        (name: "program.json", data: Data("""
        { "schema_version": \(schemaVersion), "kind": "program", "id": "prog", "name": "Prog",
          "schedule": \(schedule), "days": \(days) }
        """.utf8))
    }

    func testMinimalContentImports() throws {
        let set = try ContentImporter.load(files: [minimalProgram(), minimalPack()])
        XCTAssertEqual(set.programs.first?.id, "prog")
        XCTAssertEqual(set.exercises.count, 1)
    }

    func testNewerSchemaVersionRefusesWholeImport() {
        XCTAssertThrowsError(try ContentImporter.load(files: [minimalProgram(schemaVersion: 2), minimalPack()])) { error in
            guard case ContentValidationError.unsupportedSchemaVersion(let found, _, _) = error else {
                return XCTFail("wrong error: \(error)")
            }
            XCTAssertEqual(found, 2)
        }
    }

    func testUnresolvedExerciseRefusesImport() {
        let program = minimalProgram(days: """
        [ { "id": "day", "name": "Day", "category": "strength", "roundStyle": "stations",
            "items": [ { "type": "rounds", "count": 3, "items": [
              { "type": "slot", "id": "s1", "role": "Role", "variants": ["ghost"], "scheme": { "rounds": 3, "reps": "5-8" } }
            ] } ] } ]
        """)
        XCTAssertThrowsError(try ContentImporter.load(files: [program, minimalPack()])) { error in
            guard case ContentValidationError.unresolvedExercise(let id, _) = error else {
                return XCTFail("wrong error: \(error)")
            }
            XCTAssertEqual(id, "ghost")
        }
    }

    func testLoadProgressionWithoutALoadFieldRefusesImport() {
        let pack = minimalPack(exercises: """
        [ { "id": "ex-1", "name": "Thing", "pattern": "Pattern", "category": "strength",
            "progressionType": "load", \(minimalEvidence) } ]
        """)

        XCTAssertThrowsError(try ContentImporter.load(files: [minimalProgram(), pack])) { error in
            guard case ContentValidationError.progressingExerciseMissingLoad(let id) = error else {
                return XCTFail("wrong error: \(error)")
            }
            XCTAssertEqual(id, "ex-1")
        }
    }

    func testIncompleteWeekdayMapRefusesImport() {
        let program = minimalProgram(schedule: """
        { "mode": "weekday", "days": { "monday": "day" } }
        """)
        XCTAssertThrowsError(try ContentImporter.load(files: [program, minimalPack()])) { error in
            guard case ContentValidationError.incompleteWeekdayMap(_, let missing) = error else {
                return XCTFail("wrong error: \(error)")
            }
            XCTAssertTrue(missing.contains("sunday"))
        }
    }

    func testPoolMustContainVariants() {
        let program = minimalProgram(days: """
        [ { "id": "day", "name": "Day", "category": "strength", "roundStyle": "stations",
            "items": [ { "type": "rounds", "count": 3, "items": [
              { "type": "slot", "id": "s1", "role": "Role", "variants": ["ex-1"], "pool": ["other"],
                "scheme": { "rounds": 3, "reps": "5-8" } }
            ] } ] } ]
        """)
        let pack = minimalPack(exercises: """
        [ { "id": "ex-1", "name": "Thing", "pattern": "P", "category": "strength", \(minimalEvidence) },
          { "id": "other", "name": "Other", "pattern": "P", "category": "strength", \(minimalEvidence) } ]
        """)
        XCTAssertThrowsError(try ContentImporter.load(files: [program, pack])) { error in
            guard case ContentValidationError.poolMissingVariants = error else {
                return XCTFail("wrong error: \(error)")
            }
        }
    }

    func testDuplicateExerciseIDAcrossPacksRefusesImport() {
        var second = minimalPack()
        second.name = "pack2.json"
        second.data = Data(String(data: second.data, encoding: .utf8)!
            .replacingOccurrences(of: "\"id\": \"pack\"", with: "\"id\": \"pack2\"").utf8)
        XCTAssertThrowsError(try ContentImporter.load(files: [minimalProgram(), minimalPack(), second])) { error in
            guard case ContentValidationError.duplicateID(let kind, let id) = error else {
                return XCTFail("wrong error: \(error)")
            }
            XCTAssertEqual(kind, "exercise")
            XCTAssertEqual(id, "ex-1")
        }
    }

    func testContentHashIsStableAndOrderIndependent() throws {
        let a = try ContentImporter.load(files: [minimalProgram(), minimalPack()])
        let b = try ContentImporter.load(files: [minimalPack(), minimalProgram()])
        XCTAssertEqual(a.version.combinedHash, b.version.combinedHash)
        XCTAssertEqual(a.version.files.count, 2)

        var changed = minimalProgram()
        changed.data = Data(String(data: changed.data, encoding: .utf8)!
            .replacingOccurrences(of: "\"reps\": \"5-8\"", with: "\"reps\": \"6-8\"").utf8)
        let c = try ContentImporter.load(files: [changed, minimalPack()])
        XCTAssertNotEqual(a.version.combinedHash, c.version.combinedHash)
    }

    func testVersionStoreRecordsOnceAndTracksActiveSource() throws {
        let suiteName = "content-store-tests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let store = ContentVersionStore(defaults: defaults)

        let set = try ContentImporter.load(files: [minimalProgram(), minimalPack()])
        XCTAssertTrue(store.record(set.version, origin: "bundled", at: Date(timeIntervalSince1970: 100)))
        XCTAssertFalse(store.record(set.version, origin: "bundled", at: Date(timeIntervalSince1970: 200)), "same bytes twice is a no-op")
        XCTAssertEqual(store.records.count, 1)

        XCTAssertNil(store.activeSource)
        store.setActiveSource(.bundled(hash: set.version.combinedHash))
        XCTAssertEqual(store.activeSource, .bundled(hash: set.version.combinedHash))
    }

    func testRegistryServesActivatedSetAndFallsBack() throws {
        let registry = ContentRegistry()
        registry.registerFallback {
            ContentRegistry.Snapshot(
                programs: [],
                exercises: [Exercise(id: "fallback", name: "Fallback", pattern: "P", category: .strength)],
                source: .bundled(hash: "fallback")
            )
        }
        XCTAssertEqual(registry.snapshot.exercises.first?.id, "fallback")
        XCTAssertEqual(registry.snapshot.source, .bundled(hash: "fallback"))

        let set = try ContentImporter.load(files: [minimalProgram(), minimalPack()])
        registry.activate(set, source: .bundled(hash: set.version.combinedHash))
        XCTAssertEqual(registry.snapshot.exercises.first?.id, "ex-1")
        XCTAssertEqual(registry.snapshot.program(id: "prog")?.name, "Prog")

        registry.reset()
        XCTAssertEqual(registry.snapshot.source, .bundled(hash: "fallback"))
    }
}
