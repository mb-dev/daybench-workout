import XCTest
@testable import WorkoutCore

/// The activation pipeline: pulled files become an immutable on-disk
/// version, the live snapshot swaps to it, and a later launch restores
/// it — with bundled starter files riding along, deduped by name.
final class ContentActivationTests: XCTestCase {
    private var suiteName: String!
    private var defaults: UserDefaults!

    override func setUp() {
        super.setUp()
        suiteName = "ContentActivationTests-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suiteName)
        super.tearDown()
    }

    /// Everything a phone holds: the repo's content and the athlete's own.
    private func repoFiles() throws -> [(name: String, data: Data)] {
        BundledContent.definitionFiles()
    }

    func testActivateMakesThePulledVersionLiveAndRestorable() throws {
        let registry = ContentRegistry()
        registry.registerFallback { BundledContent.snapshot() }
        let store = ContentVersionStore(defaults: defaults)

        let version = try ContentActivation.activate(
            files: try repoFiles(),
            origin: "github:test/workout@main",
            registry: registry,
            versionStore: store
        )

        guard case .directory(let path, let hash, let origin) = registry.snapshot.source else {
            return XCTFail("expected a directory source, got \(registry.snapshot.source)")
        }
        XCTAssertEqual(hash, version.combinedHash)
        XCTAssertEqual(origin, "github:test/workout@main")
        XCTAssertTrue(FileManager.default.fileExists(atPath: path))
        XCTAssertNotNil(registry.snapshot.program(id: "practice-week"))
        XCTAssertNotNil(registry.snapshot.program(id: "bodybuilding-starter"))
        XCTAssertEqual(store.records.count, 1)

        // A fresh registry (new launch) restores the same version.
        let relaunched = ContentRegistry()
        relaunched.registerFallback { BundledContent.snapshot() }
        ContentActivation.restoreActiveVersion(registry: relaunched, versionStore: store)
        guard case .directory(_, let restoredHash, _) = relaunched.snapshot.source else {
            return XCTFail("restore must re-activate the directory version")
        }
        XCTAssertEqual(restoredHash, version.combinedHash)
    }

    func testInvalidPullActivatesNothing() throws {
        let registry = ContentRegistry()
        registry.registerFallback { BundledContent.snapshot() }
        let store = ContentVersionStore(defaults: defaults)

        var files = try repoFiles()
        // Break a reference: point a slot at an exercise no pack defines.
        let index = files.firstIndex { $0.name == "practice-week.json" }!
        files[index].data = Data(
            String(data: files[index].data, encoding: .utf8)!
                .replacingOccurrences(of: "\"bb-goblet-squat\"", with: "\"ghost-exercise\"")
                .utf8
        )

        XCTAssertThrowsError(try ContentActivation.activate(
            files: files, origin: "github:test/workout@main",
            registry: registry, versionStore: store
        ))
        guard case .bundled = registry.snapshot.source else {
            return XCTFail("a failed validation must leave the bundled source live, got \(registry.snapshot.source)")
        }
        XCTAssertNil(store.activeSource)
        XCTAssertTrue(store.records.isEmpty)
    }

    func testBundledFilesDedupeByName() {
        let activated = [(name: "exercises-bodybuilding.json", data: Data("activated".utf8))]
        let merged = ContentActivation.mergingBundledFiles(into: activated)
        let bodybuildingCopies = merged.filter { $0.name == "exercises-bodybuilding.json" }
        XCTAssertEqual(bodybuildingCopies.count, 1)
        XCTAssertEqual(bodybuildingCopies.first?.data, Data("activated".utf8), "the pulled copy wins over the bundle")
    }
}
