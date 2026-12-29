import SwiftData
import XCTest
@testable import WorkoutCore
@testable import WorkoutFlow

/// The made-up logbook must leave the person's own untouched, and send nothing.
@MainActor
final class SampleTrainingTests: XCTestCase {
    override func tearDown() async throws {
        if SampleData.isActive { SampleTraining.end() }
    }

    func testTheSampleHasHistoryAndIsGoneAfterwards() throws {
        let store = ProgramProgressStore.shared
        let programBefore = store.activePlanID
        let unitBefore = AppGroup.defaults.string(forKey: "sample-test")

        let container = SampleTraining.begin()
        XCTAssertTrue(SampleData.isActive)
        XCTAssertEqual(store.activePlanID, ProgramLibrary.planID)
        XCTAssertGreaterThan(try container.mainContext.fetchCount(FetchDescriptor<WorkoutSession>()), 3)
        XCTAssertGreaterThan(try container.mainContext.fetchCount(FetchDescriptor<BodyWeightEntry>()), 0)

        // What is changed while looking around stays in the sample.
        AppGroup.defaults.set("changed", forKey: "sample-test")
        store.activePlanID = "bodybuilding-starter"

        SampleTraining.end()
        XCTAssertFalse(SampleData.isActive)
        XCTAssertEqual(store.activePlanID, programBefore)
        XCTAssertEqual(AppGroup.defaults.string(forKey: "sample-test"), unitBefore)

        _ = SampleTraining.begin()
        XCTAssertNil(AppGroup.defaults.string(forKey: "sample-test"), "each look around starts clean")
    }

    func testNothingLeavesThePhoneDuringTheSample() async {
        let sent = Sent()
        let pairing = LaptopPairing(secrets: SavedPairing(), transport: sent)
        let publisher = ProgressPublisher(defaults: UserDefaults(suiteName: "sample-\(UUID().uuidString)")!)
        publisher.pairedToken = { pairing.token(for: $0) }
        publisher.baseURLString = "https://workout.example.ts.net"
        XCTAssertNotNil(pairing.endpoint)
        XCTAssertNotNil(publisher.endpoint)

        _ = SampleTraining.begin()
        XCTAssertNil(publisher.endpoint)
        XCTAssertNil(pairing.endpoint)
        let chat = CoachChat(
            pairing: pairing, transport: sent,
            file: FileManager.default.temporaryDirectory.appending(path: "sample-\(UUID().uuidString)/chat.json")
        )
        await chat.refresh()
        XCTAssertFalse(chat.isAvailable)
        XCTAssertEqual(sent.count, 0)

        SampleTraining.end()
        XCTAssertNotNil(publisher.endpoint, "the connection itself is kept")
    }

    func testAnUpdatedInstallWithHistoryKeepsItsProgram() throws {
        let container = makeInMemoryModelContainer()
        let context = container.mainContext
        let store = ProgramProgressStore(backing: InMemoryProgramProgressBacking())

        FirstRun.keepProgram(context: context, programStore: store)
        XCTAssertNil(store.activePlanID, "a new install is asked")

        DesignFixtures.seedReadmeHistoryFixture(
            modelContext: context, programStore: store, today: .now, includingToday: false
        )
        store.activePlanID = nil
        FirstRun.keepProgram(context: context, programStore: store)
        XCTAssertNotNil(store.activePlanID, "one with history is not")

        store.activePlanID = "chosen"
        FirstRun.keepProgram(context: context, programStore: store)
        XCTAssertEqual(store.activePlanID, "chosen")
    }
}

private struct SavedPairing: PairingSecrets {
    func load() -> Data? { Data(#"{"server":"https://workout.example.ts.net","token":"t"}"#.utf8) }
    func save(_ data: Data) {}
    func delete() {}
}

private final class Sent: ProgressTransport, @unchecked Sendable {
    private let lock = NSLock()
    private var requests = 0
    var count: Int { lock.withLock { requests } }

    func send(_ request: URLRequest) async throws -> ProgressResponse {
        lock.withLock { requests += 1 }
        throw URLError(.notConnectedToInternet)
    }
}
