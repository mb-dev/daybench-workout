import SwiftData
import XCTest
@testable import WorkoutFlow

/// Scripted server without a list of what it has, so the publisher goes by
/// what it remembers. Echoes the request's own hash back, as the real one
/// does. `ComputerRecoveryTests` covers a server with the list.
private actor FakeServer: ProgressTransport {
    private(set) var requests: [URLRequest] = []
    private var failOnRequestNumbers: Set<Int> = []
    private var statusOverrides: [Int: Int] = [:]
    private var echoWrongHash = false

    func failRequest(_ number: Int) { failOnRequestNumbers.insert(number) }
    func answerStatus(_ status: Int, toRequest number: Int) { statusOverrides[number] = status }
    func echoMismatchedHash() { echoWrongHash = true }
    private var onRequest: (@Sendable () async -> Void)?
    func onRequest(_ action: @escaping @Sendable () async -> Void) { onRequest = action }
    func clearFailures() { failOnRequestNumbers = []; statusOverrides = [:] }

    func send(_ request: URLRequest) async throws -> ProgressResponse {
        if request.url?.path == "/v1/index" { return ProgressResponse(statusCode: 404, body: Data()) }
        requests.append(request)
        await onRequest?()
        if failOnRequestNumbers.contains(requests.count) { throw URLError(.cannotConnectToHost) }
        let hash = echoWrongHash ? "0000" : (request.value(forHTTPHeaderField: "X-Content-SHA256") ?? "")
        let body = Data("{\"sha256\":\"\(hash)\"}".utf8)
        return ProgressResponse(statusCode: statusOverrides[requests.count] ?? 201, body: body)
    }
}

@MainActor
final class ProgressPublisherTests: XCTestCase {
    private var suiteName = ""
    private var defaults: UserDefaults!
    private var context: ModelContext!
    private var server: FakeServer!

    override func setUp() async throws {
        suiteName = "progress-publisher-tests-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
        context = ModelContext(makeInMemoryModelContainer())
        server = FakeServer()
    }

    override func tearDown() async throws {
        defaults.removePersistentDomain(forName: suiteName)
    }

    private func makePublisher(url: String = "http://100.64.0.1:8787", token: String = "") -> ProgressPublisher {
        let publisher = ProgressPublisher(defaults: defaults, transport: server)
        publisher.baseURLString = url
        publisher.token = token
        return publisher
    }

    private var sessionsAdded = 0

    /// Each session starts a day after the previous one, so date order is
    /// insertion order.
    @discardableResult
    private func addSessions(_ ids: [String]) -> [WorkoutSession] {
        ids.map { id in
            defer { sessionsAdded += 1 }
            return ExportFixtures.insertSession(id: id, in: context, startedAt: Double(sessionsAdded) * 86_400, sets: [])
        }
    }

    func testPublishingIsOffWhenNoURLIsSet() async {
        addSessions(["s1"])
        let publisher = makePublisher(url: "  ")

        let result = await publisher.publishPending(context: context)

        XCTAssertTrue(result.isOff)
        let count = await server.requests.count
        XCTAssertEqual(count, 0)
    }

    func testMalformedURLFailsWithoutSending() async {
        addSessions(["s1"])
        let publisher = makePublisher(url: "laptop:8787")

        let result = await publisher.publishPending(context: context)

        XCTAssertNotNil(result.failure)
        XCTAssertEqual(result.sent, 0)
        let count = await server.requests.count
        XCTAssertEqual(count, 0)
    }

    func testSendsOnlyNewOrChangedDocuments() async throws {
        let sessions = addSessions(["s1", "s2"])
        let publisher = makePublisher()

        let first = await publisher.publishPending(context: context)
        XCTAssertEqual(first.sent, 2)
        XCTAssertNil(first.failure)

        let second = await publisher.publishPending(context: context)
        XCTAssertEqual(second.sent, 0)
        XCTAssertEqual(second.unchanged, 2)

        sessions[1].note = "edited later"
        addSessions(["s3"])
        let third = await publisher.publishPending(context: context)
        XCTAssertEqual(third.sent, 2)
        XCTAssertEqual(third.unchanged, 1)

        let paths = await server.requests.map { $0.url?.path ?? "" }
        XCTAssertEqual(paths, [
            "/v1/documents/sessions/s1", "/v1/documents/sessions/s2",
            "/v1/documents/sessions/s2", "/v1/documents/sessions/s3",
        ])
    }

    func testRemovingTheAddressStopsABatchUnderWay() async {
        addSessions(["s1", "s2", "s3"])
        let publisher = makePublisher()
        await server.onRequest { await MainActor.run { publisher.baseURLString = "" } }

        let result = await publisher.publishPending(context: context)

        XCTAssertEqual(result.sent, 1)
        XCTAssertNotNil(result.failure)
        let count = await server.requests.count
        XCTAssertEqual(count, 1)
    }

    func testNetworkFailureStopsTheBatchAndNextCallResumes() async {
        addSessions(["s1", "s2", "s3"])
        let publisher = makePublisher()
        await server.failRequest(2)

        let failed = await publisher.publishPending(context: context)

        XCTAssertEqual(failed.sent, 1)
        XCTAssertNotNil(failed.failure)
        var count = await server.requests.count
        XCTAssertEqual(count, 2, "no further requests after the first network failure")

        let retried = await publisher.publishPending(context: context)

        XCTAssertEqual(retried.sent, 2)
        XCTAssertEqual(retried.unchanged, 1, "the acknowledged document is not re-sent")
        XCTAssertNil(retried.failure)
        count = await server.requests.count
        XCTAssertEqual(count, 4)
    }

    func testRequestCarriesContentTypeHashAndBearerToken() async throws {
        addSessions(["s1"])
        let publisher = makePublisher(url: "http://100.64.0.1:8787/", token: " secret ")

        await publisher.publishPending(context: context)

        let requests = await server.requests
        let request = try XCTUnwrap(requests.first)
        let body = try XCTUnwrap(request.httpBody)
        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertEqual(request.url?.absoluteString, "http://100.64.0.1:8787/v1/documents/sessions/s1")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Content-Type"), "application/json")
        XCTAssertEqual(request.value(forHTTPHeaderField: "X-Content-SHA256"), ExportCoding.sha256Hex(of: body))
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer secret")
        XCTAssertEqual(request.timeoutInterval, 5)
    }

    func testNoAuthorizationHeaderWithoutToken() async throws {
        addSessions(["s1"])
        await makePublisher().publishPending(context: context)
        let requests = await server.requests
        let request = try XCTUnwrap(requests.first)
        XCTAssertNil(request.value(forHTTPHeaderField: "Authorization"))
    }

    func testRefusedTokenStopsTheBatch() async {
        addSessions(["s1", "s2"])
        await server.answerStatus(401, toRequest: 1)

        let result = await makePublisher(token: "wrong").publishPending(context: context)

        XCTAssertEqual(result.sent, 0)
        XCTAssertNotNil(result.failure)
        let count = await server.requests.count
        XCTAssertEqual(count, 1)
    }

    func testOneRejectedDocumentDoesNotBlockTheOthers() async {
        addSessions(["s1", "s2"])
        await server.answerStatus(400, toRequest: 1)

        let result = await makePublisher().publishPending(context: context)

        XCTAssertEqual(result.rejected, 1)
        XCTAssertEqual(result.sent, 1)
        XCTAssertNil(result.failure)

        await server.clearFailures()
        let retry = await makePublisher().publishPending(context: context)
        XCTAssertEqual(retry.sent, 1, "the rejected document is retried; the accepted one is not")
    }

    func testServerStoringDifferentBytesIsNotAcknowledged() async {
        addSessions(["s1"])
        await server.echoMismatchedHash()

        let result = await makePublisher().publishPending(context: context)

        XCTAssertEqual(result.sent, 0)
        XCTAssertNotNil(result.failure)
    }

    func testChangingServerResendsEverything() async {
        addSessions(["s1"])
        let publisher = makePublisher(url: "http://100.64.0.1:8787")
        await publisher.publishPending(context: context)

        publisher.baseURLString = "http://100.64.0.2:8787"
        let result = await publisher.publishPending(context: context)

        XCTAssertEqual(result.sent, 1)
    }

    func testForgettingAcknowledgementsResendsEverything() async {
        addSessions(["s1"])
        let publisher = makePublisher()
        await publisher.publishPending(context: context)

        publisher.forgetAcknowledgements()
        let result = await publisher.publishPending(context: context)

        XCTAssertEqual(result.sent, 1)
    }

    func testInFlightSessionsAreNeverPublished() async {
        ExportFixtures.insertSession(id: "live", in: context, isComplete: false, sets: [])
        let result = await makePublisher().publishPending(context: context)
        XCTAssertEqual(result.sent, 0)
        let count = await server.requests.count
        XCTAssertEqual(count, 0)
    }
}
