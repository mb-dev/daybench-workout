import SwiftData
import WorkoutCore
import XCTest
@testable import WorkoutFlow

/// The computer as `scripts/progress/server.py` behaves: it lists what it
/// has, stores what is sent and, from this version on, removes on request.
private actor FakeComputer: ProgressTransport {
    private(set) var documents: [String: String] = [:]
    private(set) var log: [String] = []
    private var isOn = true
    private var canRemove = true
    private var acceptsToken = true

    func set(isOn: Bool) { self.isOn = isOn }
    func set(canRemove: Bool) { self.canRemove = canRemove }
    func set(acceptsToken: Bool) { self.acceptsToken = acceptsToken }
    func empty() { documents = [:] }
    func lose(_ key: String) { documents[key] = nil }
    func clearLog() { log = [] }

    func send(_ request: URLRequest) async throws -> ProgressResponse {
        guard isOn else { throw URLError(.cannotConnectToHost) }
        let path = request.url?.path ?? ""
        log.append("\(request.httpMethod ?? "") \(path)")
        if path == "/v1/index" {
            let entries = documents.map { key, hash in
                let parts = key.split(separator: "/", maxSplits: 1).map(String.init)
                return ["kind": parts[0], "id": parts[1], "sha256": hash, "date": ""]
            }
            return ProgressResponse(statusCode: 200, body: try JSONEncoder().encode(entries))
        }
        let key = String(path.dropFirst("/v1/documents/".count))
        if request.httpMethod == "DELETE" {
            guard canRemove else { return ProgressResponse(statusCode: 501, body: Data()) }
            guard acceptsToken, request.value(forHTTPHeaderField: "Authorization") == "Bearer phone" else {
                return ProgressResponse(statusCode: 401, body: Data())
            }
            documents[key] = nil
            return ProgressResponse(statusCode: 200, body: Data())
        }
        let hash = request.value(forHTTPHeaderField: "X-Content-SHA256") ?? ""
        documents[key] = hash
        return ProgressResponse(statusCode: 201, body: Data("{\"sha256\":\"\(hash)\"}".utf8))
    }
}

private final class SavedPairing: PairingSecrets, @unchecked Sendable {
    var data: Data?
    init(server: String?) {
        data = server.map { Data("{\"server\":\"\($0)\",\"token\":\"phone\"}".utf8) }
    }
    func load() -> Data? { data }
    func save(_ data: Data) { self.data = data }
    func delete() { data = nil }
}

@MainActor
final class ComputerRecoveryTests: XCTestCase {
    private static let address = "https://mac.example.ts.net"

    private struct Phone {
        let publisher: ProgressPublisher
        let context: ModelContext
        let pairing: LaptopPairing
        let secrets: SavedPairing
    }

    /// An app as installed: its own settings and history, and whatever
    /// pairing the Keychain still has.
    private func install(_ computer: FakeComputer, pairedWith server: String? = address) -> Phone {
        let secrets = SavedPairing(server: server)
        let pairing = LaptopPairing(secrets: secrets, transport: computer)
        let publisher = ProgressPublisher(
            defaults: UserDefaults(suiteName: "recovery-\(UUID().uuidString)")!, transport: computer
        )
        publisher.pairedToken = { pairing.token(for: $0) }
        publisher.adoptAddress(of: pairing)
        return Phone(
            publisher: publisher, context: ModelContext(makeInMemoryModelContainer()), pairing: pairing, secrets: secrets
        )
    }

    private func addWorkout(_ id: String, day: Double, to phone: Phone) {
        ExportFixtures.insertSession(id: id, in: phone.context, startedAt: day * 86_400, sets: [])
    }

    private func addWeight(_ value: Double, to phone: Phone) -> BodyWeightEntry {
        let entry = BodyWeightEntry(date: Date(timeIntervalSince1970: 5), weight: LoggedWeight(value: value, unit: .lbs))
        phone.context.insert(entry)
        return entry
    }

    // MARK: Installed again

    func testAPairingLeftInTheKeychainSendsAtOnce() async {
        let computer = FakeComputer()
        let phone = install(computer)
        addWorkout("s1", day: 1, to: phone)

        let result = await phone.publisher.publishPending(context: phone.context)

        XCTAssertEqual(result.sent, 1)
        let stored = await computer.documents
        XCTAssertEqual(Array(stored.keys), ["sessions/s1"])
    }

    func testWithoutAPairingNothingIsAdoptedAndATypedAddressIsKept() {
        let computer = FakeComputer()
        XCTAssertEqual(install(computer, pairedWith: nil).publisher.baseURLString, "")
        let phone = install(computer)
        phone.publisher.baseURLString = "http://100.64.0.1:8787"
        phone.publisher.adoptAddress(of: phone.pairing)
        XCTAssertEqual(phone.publisher.baseURLString, "http://100.64.0.1:8787")
    }

    func testTheLastTimeEverythingWasSentIsKeptPerComputer() async {
        let computer = FakeComputer()
        let phone = install(computer)
        XCTAssertNil(phone.publisher.lastSentAt)
        addWorkout("s1", day: 1, to: phone)
        await phone.publisher.publishPending(context: phone.context)
        let sent = phone.publisher.lastSentAt
        XCTAssertNotNil(sent)

        await computer.set(isOn: false)
        await phone.publisher.publishPending(context: phone.context)
        XCTAssertEqual(phone.publisher.lastSentAt, sent, "a computer that did not answer got nothing")

        phone.publisher.baseURLString = ""
        XCTAssertNil(phone.publisher.lastSentAt)
    }

    func testAnEmptyReinstalledPhoneRemovesNothing() async {
        let computer = FakeComputer()
        let before = install(computer)
        addWorkout("s1", day: 1, to: before)
        _ = addWeight(181.5, to: before)
        await before.publisher.publishPending(context: before.context)

        let after = install(computer)
        let result = await after.publisher.publishPending(context: after.context)

        XCTAssertNil(result.failure)
        let stored = await computer.documents
        XCTAssertEqual(stored.count, 2)
        let log = await computer.log
        XCTAssertFalse(log.contains { $0.hasPrefix("DELETE") })
    }

    // MARK: Emptied or rebuilt

    func testAnEmptiedComputerGetsTheWholeHistoryAgain() async {
        let computer = FakeComputer()
        let phone = install(computer)
        addWorkout("s1", day: 1, to: phone)
        addWorkout("s2", day: 2, to: phone)
        await phone.publisher.publishPending(context: phone.context)
        await computer.empty()

        let result = await phone.publisher.publishPending(context: phone.context)

        XCTAssertEqual(result.sent, 2)
        XCTAssertTrue(result.startedOver)
        let stored = await computer.documents
        XCTAssertEqual(Set(stored.keys), ["sessions/s1", "sessions/s2"])
        let again = await phone.publisher.publishPending(context: phone.context)
        XCTAssertEqual([again.sent, again.unchanged], [0, 2])
        XCTAssertFalse(again.startedOver)
    }

    func testOneFileLostOnTheComputerIsSentAgain() async {
        let computer = FakeComputer()
        let phone = install(computer)
        addWorkout("s1", day: 1, to: phone)
        addWorkout("s2", day: 2, to: phone)
        await phone.publisher.publishPending(context: phone.context)
        await computer.lose("sessions/s1")

        let result = await phone.publisher.publishPending(context: phone.context)

        XCTAssertEqual([result.sent, result.unchanged], [1, 1])
        XCTAssertFalse(result.startedOver)
    }

    // MARK: Does it answer

    func testAComputerThatIsOffIsNeverUpToDate() async {
        let computer = FakeComputer()
        let phone = install(computer)
        addWorkout("s1", day: 1, to: phone)
        await phone.publisher.publishPending(context: phone.context)
        await computer.set(isOn: false)

        let off = await phone.publisher.publishPending(context: phone.context)
        XCTAssertTrue(off.isUnreachable)
        XCTAssertEqual(off.summary, "Could not reach mac.example.ts.net.")

        await computer.set(isOn: true)
        await computer.clearLog()
        let on = await phone.publisher.publishPending(context: phone.context)
        XCTAssertEqual(on.summary, "Sent 0, 1 already there.")
        let log = await computer.log
        XCTAssertEqual(log, ["GET /v1/index"], "it asks even with nothing new")
    }

    // MARK: Deleted on the phone

    func testAnEntryDeletedOnThePhoneLeavesTheComputer() async {
        let computer = FakeComputer()
        let phone = install(computer)
        addWorkout("s1", day: 1, to: phone)
        let entry = addWeight(1815, to: phone)
        await phone.publisher.publishPending(context: phone.context)

        phone.context.delete(entry)
        phone.publisher.deleted(.bodyweight, id: entry.id)
        // Off just then: it goes the next time.
        await computer.set(isOn: false)
        await phone.publisher.publishPending(context: phone.context)
        await computer.set(isOn: true)
        let result = await phone.publisher.publishPending(context: phone.context)

        XCTAssertNil(result.failure)
        var stored = await computer.documents
        XCTAssertEqual(Array(stored.keys), ["sessions/s1"])
        await computer.clearLog()
        await phone.publisher.publishPending(context: phone.context)
        stored = await computer.documents
        XCTAssertEqual(stored.count, 1)
        let log = await computer.log
        XCTAssertEqual(log, ["GET /v1/index"], "it is asked for once")
    }

    func testAnEntryMissingWithoutADeleteStaysOnTheComputer() async throws {
        let computer = FakeComputer()
        let phone = install(computer)
        let entry = addWeight(181.5, to: phone)
        await phone.publisher.publishPending(context: phone.context)
        phone.context.delete(entry)

        await phone.publisher.publishPending(context: phone.context)

        let stored = await computer.documents
        XCTAssertEqual(stored.count, 1)
    }

    func testAnOlderComputerThatCannotRemoveKeepsWorking() async {
        let computer = FakeComputer()
        await computer.set(canRemove: false)
        let phone = install(computer)
        let entry = addWeight(1815, to: phone)
        await phone.publisher.publishPending(context: phone.context)
        phone.context.delete(entry)
        phone.publisher.deleted(.bodyweight, id: entry.id)
        addWorkout("s1", day: 1, to: phone)

        let old = await phone.publisher.publishPending(context: phone.context)
        XCTAssertEqual(old.sent, 1)
        XCTAssertNil(old.failure)
        XCTAssertEqual(old.summary, "Sent 1, 0 already there, 1 deleted here but still there.")

        await computer.set(canRemove: true)
        let updated = await phone.publisher.publishPending(context: phone.context)
        XCTAssertEqual(updated.notRemoved, 0)
        let stored = await computer.documents
        XCTAssertEqual(Array(stored.keys), ["sessions/s1"])
    }

    func testAPhoneThatIsNotPairedDoesNotAsk() async {
        let computer = FakeComputer()
        let phone = install(computer, pairedWith: nil)
        phone.publisher.baseURLString = Self.address
        let entry = addWeight(1815, to: phone)
        await phone.publisher.publishPending(context: phone.context)
        phone.context.delete(entry)
        phone.publisher.deleted(.bodyweight, id: entry.id)

        let result = await phone.publisher.publishPending(context: phone.context)

        XCTAssertEqual(result.notRemoved, 1)
        let log = await computer.log
        XCTAssertFalse(log.contains { $0.hasPrefix("DELETE") })
    }

    func testAnEntryThatIsBackOnThePhoneIsNotTakenOff() async {
        let computer = FakeComputer()
        let phone = install(computer)
        let entry = addWeight(181.5, to: phone)
        await phone.publisher.publishPending(context: phone.context)
        phone.publisher.deleted(.bodyweight, id: entry.id)

        await phone.publisher.publishPending(context: phone.context)

        let stored = await computer.documents
        XCTAssertEqual(stored.count, 1)
    }

    func testARefusedPhoneSaysConnectAgain() async {
        let computer = FakeComputer()
        let phone = install(computer)
        let entry = addWeight(1815, to: phone)
        await phone.publisher.publishPending(context: phone.context)
        phone.context.delete(entry)
        phone.publisher.deleted(.bodyweight, id: entry.id)
        await computer.set(acceptsToken: false)

        let result = await phone.publisher.publishPending(context: phone.context)

        XCTAssertEqual(result.failure, "connect this phone again (401)")
    }
}
