import XCTest
@testable import WorkoutCore

/// Layering of definition sources: built-in, then a GitHub-activated base,
/// then definitions pulled from the laptop. The higher edition of each
/// definition wins; equal or lower never replaces; one bad file refuses
/// the whole set.
final class ContentOverlayTests: XCTestCase {
    private var suiteName: String!
    private var defaults: UserDefaults!
    private var versionsRoot: URL!
    private var registry: ContentRegistry!
    private var store: ContentVersionStore!

    override func setUpWithError() throws {
        suiteName = "ContentOverlayTests-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
        versionsRoot = FileManager.default.temporaryDirectory.appendingPathComponent("overlay-\(UUID().uuidString)")
        registry = ContentRegistry()
        registry.registerFallback { BundledContent.snapshot() }
        store = ContentVersionStore(defaults: defaults)
    }

    override func tearDownWithError() throws {
        defaults.removePersistentDomain(forName: suiteName)
        try? FileManager.default.removeItem(at: versionsRoot)
    }

    // MARK: Fixtures

    /// A bundled file with its JSON edited, same name.
    private func edited(_ name: String, _ edit: (inout [String: Any]) -> Void) throws -> ContentActivation.File {
        let file = try XCTUnwrap(BundledContent.definitionFiles().first { $0.name == name })
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: file.data) as? [String: Any])
        edit(&json)
        return (name: file.name, data: try JSONSerialization.data(withJSONObject: json, options: [.sortedKeys]))
    }

    private func program(version: String, name: String? = nil) throws -> ContentActivation.File {
        try edited("practice-visits.json") {
            $0["version"] = version
            if let name { $0["name"] = name }
        }
    }

    private func pack(version: String) throws -> ContentActivation.File {
        try edited("exercises-core.json") { $0["version"] = version }
    }

    private func overlay(_ files: [ContentActivation.File]) throws -> ContentVersion? {
        try ContentActivation.activateOverlay(
            files: files, origin: "laptop:http://test", registry: registry,
            versionStore: store, versionsRoot: versionsRoot
        )
    }

    private func liveVersion() -> DefinitionVersion? {
        registry.snapshot.program(id: "practice-visits")?.version
    }

    private func relaunch() -> ContentRegistry {
        let fresh = ContentRegistry()
        fresh.registerFallback { BundledContent.snapshot() }
        ContentActivation.restoreActiveVersion(registry: fresh, versionStore: store)
        return fresh
    }

    // MARK: Tests

    func testANewerEditionBecomesLiveAndSurvivesARelaunch() throws {
        XCTAssertEqual(liveVersion(), DefinitionVersion("1.1"), "the built-in edition")
        let version = try XCTUnwrap(try overlay([try program(version: "1.2", name: "Edited on the laptop")]))

        XCTAssertEqual(liveVersion(), DefinitionVersion("1.2"))
        XCTAssertEqual(registry.snapshot.program(id: "practice-visits")?.name, "Edited on the laptop")
        guard case .directory(_, let hash, let origin) = registry.snapshot.source else { return XCTFail("expected a directory source") }
        XCTAssertEqual(hash, version.combinedHash)
        XCTAssertEqual(origin, "laptop:http://test")
        XCTAssertNil(store.activeSource, "the base layer is untouched")

        XCTAssertEqual(relaunch().snapshot.program(id: "practice-visits")?.version, DefinitionVersion("1.2"))
    }

    func testTheSameOrAnOlderEditionNeverReplacesAnything() throws {
        for version in ["1.1", "1.1.0", "1.0", "1", "0.9"] {
            XCTAssertNil(try overlay([try program(version: version, name: "Not newer")]), "version \(version)")
        }
        XCTAssertEqual(liveVersion(), DefinitionVersion("1.1"))
        XCTAssertNotEqual(registry.snapshot.program(id: "practice-visits")?.name, "Not newer")
        XCTAssertNil(store.activeOverlay)
        XCTAssertTrue(store.records.isEmpty, "nothing was imported")
        XCTAssertFalse(FileManager.default.fileExists(atPath: versionsRoot.path), "nothing was written")
    }

    func testAnUnversionedFileIsVersionOneAndSoNeverBeatsTheBuiltIn() throws {
        let unversioned = try edited("practice-visits.json") { $0["version"] = nil; $0["name"] = "Unversioned" }
        XCTAssertNil(try overlay([unversioned]))
        XCTAssertNotEqual(registry.snapshot.program(id: "practice-visits")?.name, "Unversioned")
    }

    func testOneBadFileRefusesEveryFileAndLeavesEverythingAsItWas() throws {
        let good = try pack(version: "2.2")
        let bad = try edited("practice-visits.json") {
            $0["version"] = "1.2"
            var schedule = $0["schedule"] as? [String: Any] ?? [:]
            schedule["dateOverrides"] = ["2026-09-16": ["day": "no-such-day", "replaces": "wednesday"]]
            $0["schedule"] = schedule
        }
        XCTAssertThrowsError(try overlay([good, bad])) { error in
            guard case ContentValidationError.unknownDay(let id, _) = error else { return XCTFail("wrong error \(error)") }
            XCTAssertEqual(id, "no-such-day")
        }
        XCTAssertEqual(ContentActivation.activeDefinitions(versionStore: store)["exercise-pack/exercises-core"], DefinitionVersion("2.0"),
                       "the good pack did not slip in without the bad program")
        XCTAssertEqual(liveVersion(), DefinitionVersion("1.1"))
        XCTAssertNil(store.activeOverlay)
        XCTAssertTrue(store.records.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: versionsRoot.path))
    }

    func testLaterPullsKeepEarlierOnes() throws {
        XCTAssertNotNil(try overlay([try pack(version: "2.2")]))
        XCTAssertNotNil(try overlay([try program(version: "1.2")]))
        let active = ContentActivation.activeDefinitions(versionStore: store)
        XCTAssertEqual(active["exercise-pack/exercises-core"], DefinitionVersion("2.2"))
        XCTAssertEqual(active["program/practice-visits"], DefinitionVersion("1.2"))
        XCTAssertEqual(relaunch().snapshot.program(id: "practice-visits")?.version, DefinitionVersion("1.2"))
    }

    func testAPackThatTookOverAnotherLeavesTheOldCopyOut() throws {
        func pack(_ id: String, replaces: [String]?) throws -> ContentActivation.File {
            let file = ExercisePackFile(id: id, exercises: [ExerciseFileDTO(exercise: Exercise(id: "moved", name: "Moved", pattern: "Pike", category: .mobility))])
            var json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(file)) as? [String: Any])
            json["replaces"] = replaces
            return (name: "\(id).json", data: try JSONSerialization.data(withJSONObject: json))
        }
        let both = [try pack("old-drills", replaces: nil), try pack("new-drills", replaces: ["old-drills"])]

        let set = try ContentImporter.load(files: ContentActivation.mergingBundledFiles(into: both))

        XCTAssertEqual(set.exercises.filter { $0.id == "moved" }.count, 1)
    }

    func testADefinitionNoLowerLayerHasIsAdded() throws {
        let added = try edited("practice-visits.json") {
            $0["id"] = "laptop-only-program"
            $0["version"] = "1"
        }
        XCTAssertNotNil(try overlay([(name: "laptop-only-program.json", data: added.data)]))
        XCTAssertNotNil(registry.snapshot.program(id: "laptop-only-program"))
        XCTAssertNotNil(registry.snapshot.program(id: "practice-visits"))
    }

    func testAHigherBaseEditionRetiresALowerOverlayCopy() throws {
        XCTAssertNotNil(try overlay([try program(version: "1.2", name: "Laptop 1.2")]))
        // GitHub Connect activates a repo copy at 1.3 on top.
        try ContentActivation.activate(
            files: [try program(version: "1.3", name: "GitHub 1.3")], origin: "github:test/repo@main",
            registry: registry, versionStore: store, versionsRoot: versionsRoot
        )
        XCTAssertEqual(registry.snapshot.program(id: "practice-visits")?.name, "GitHub 1.3")
        XCTAssertEqual(relaunch().snapshot.program(id: "practice-visits")?.name, "GitHub 1.3",
                       "the laptop's older copy stays retired across launches")
    }

    func testAHigherOverlayEditionStaysOnTopOfALaterGitHubActivation() throws {
        XCTAssertNotNil(try overlay([try program(version: "1.5", name: "Laptop 1.5")]))
        try ContentActivation.activate(
            files: [try program(version: "1.3", name: "GitHub 1.3")], origin: "github:test/repo@main",
            registry: registry, versionStore: store, versionsRoot: versionsRoot
        )
        XCTAssertEqual(registry.snapshot.program(id: "practice-visits")?.name, "Laptop 1.5")
        XCTAssertEqual(relaunch().snapshot.program(id: "practice-visits")?.name, "Laptop 1.5")
    }

    func testAnOverlayWhoseFilesVanishedFallsBackToTheLowerLayers() throws {
        XCTAssertNotNil(try overlay([try program(version: "1.2")]))
        try FileManager.default.removeItem(at: versionsRoot)
        XCTAssertEqual(relaunch().snapshot.program(id: "practice-visits")?.version, DefinitionVersion("1.1"))
        XCTAssertEqual(ContentActivation.activeDefinitions(versionStore: store)["program/practice-visits"], DefinitionVersion("1.1"))
    }

    func testLayeringIgnoresFilesThatAreNotVersionedDefinitions() throws {
        let machines = try XCTUnwrap(BundledContent.definitionFiles().first { $0.name == "gym-practice-gym.json" })
        XCTAssertNil(try overlay([machines]), "a machine collection is not a pullable definition")
    }
}
