import XCTest
@testable import WorkoutApp
import WorkoutCore

/// Device-flow auth and the Contents client against a stubbed
/// URLProtocol — poll-state handling, ETag revalidation, and the
/// honest error surface. No request ever leaves the process.
final class GitHubConnectTests: XCTestCase {
    override func setUp() {
        super.setUp()
        StubURLProtocol.reset()
        KeychainStore.delete(account: GitHubAuth.tokenAccount)
    }

    override func tearDown() {
        KeychainStore.delete(account: GitHubAuth.tokenAccount)
        super.tearDown()
    }

    private func stubbedSession() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubURLProtocol.self]
        return URLSession(configuration: configuration)
    }

    // MARK: - Device flow

    @MainActor
    private func waitForPhase(
        _ auth: GitHubAuth,
        until check: @escaping (GitHubAuth.Phase) -> Bool
    ) async throws {
        for _ in 0..<200 where !check(auth.phase) {
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertTrue(check(auth.phase), "phase never arrived: \(auth.phase)")
    }

    @MainActor
    func testDeviceFlowPendingThenSlowDownThenToken() async throws {
        StubURLProtocol.queue(json: """
        { "device_code": "dev-1", "user_code": "ABCD-1234", "verification_uri": "https://github.com/login/device", "expires_in": 900, "interval": 0 }
        """)
        StubURLProtocol.queue(json: #"{ "error": "authorization_pending" }"#)
        StubURLProtocol.queue(json: #"{ "error": "slow_down" }"#)
        StubURLProtocol.queue(json: #"{ "access_token": "gho_test_token" }"#)

        let auth = GitHubAuth(session: stubbedSession(), sleep: { _ in })
        auth.signIn()
        try await waitForPhase(auth) { $0 == .signedIn }
        XCTAssertEqual(auth.token, "gho_test_token")

        auth.signOut()
        XCTAssertNil(auth.token)
        XCTAssertEqual(auth.phase, .signedOut)
    }

    @MainActor
    func testSignInRecordsTheAccountNameAndSignOutForgetsIt() async throws {
        let suiteName = "GitHubAccountName-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let profile = AthleteProfileStore(defaults: defaults)
        StubURLProtocol.queue(json: """
        { "device_code": "dev-1", "user_code": "ABCD-1234", "verification_uri": "https://github.com/login/device", "expires_in": 900, "interval": 0 }
        """)
        StubURLProtocol.queue(json: #"{ "access_token": "gho_test_token" }"#)
        StubURLProtocol.queue(json: #"{ "login": "octo-cat", "id": 1 }"#)

        let auth = GitHubAuth(session: stubbedSession(), sleep: { _ in }, profile: profile)
        auth.signIn()
        for _ in 0..<200 where profile.githubLogin == nil {
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertEqual(profile.githubLogin, "octo-cat")
        XCTAssertEqual(StubURLProtocol.lastRequestURL?.absoluteString, "https://api.github.com/user")
        XCTAssertEqual(StubURLProtocol.lastRequestHeaders["Authorization"], "Bearer gho_test_token")

        auth.signOut()
        XCTAssertNil(profile.githubLogin)
    }

    @MainActor
    func testATokenGitHubRejectsSignsTheInstallOut() async throws {
        let suiteName = "GitHubRejected-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        KeychainStore.set("gho_revoked", for: GitHubAuth.tokenAccount)
        let auth = GitHubAuth(session: stubbedSession(), sleep: { _ in }, profile: AthleteProfileStore(defaults: defaults))
        XCTAssertEqual(auth.phase, .signedIn)

        StubURLProtocol.queue(status: 401, body: Data(), headers: [:])
        await auth.refreshAccountName()
        XCTAssertEqual(auth.phase, .signedOut)
        XCTAssertNil(auth.token)
    }

    @MainActor
    func testLeavingTheAppMidSignInKeepsTheSameCode() async throws {
        let suiteName = "GitHubDropped-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        StubURLProtocol.queue(json: """
        { "device_code": "dev-1", "user_code": "KEEP-0001", "verification_uri": "https://github.com/login/device", "expires_in": 900, "interval": 0 }
        """)
        StubURLProtocol.queue(json: #"{ "error": "authorization_pending" }"#)
        StubURLProtocol.queueDroppedConnection()
        StubURLProtocol.queueDroppedConnection()
        StubURLProtocol.queue(json: #"{ "access_token": "gho_after_return" }"#)
        StubURLProtocol.queue(json: #"{ "login": "octo-cat" }"#)

        let auth = GitHubAuth(session: stubbedSession(), sleep: { _ in }, profile: AthleteProfileStore(defaults: defaults))
        auth.signIn()
        for _ in 0..<300 where auth.phase != .signedIn {
            if case .failed(let message) = auth.phase { return XCTFail("a dropped check ended sign-in: \(message)") }
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertEqual(auth.phase, .signedIn)
        // Only one code was ever requested: a restart would have asked for
        // a second one and consumed the token reply as its answer.
        XCTAssertEqual(auth.token, "gho_after_return")
    }

    @MainActor
    func testDeviceFlowSurfacesUserCodeThenExpiry() async throws {
        StubURLProtocol.queue(json: """
        { "device_code": "dev-1", "user_code": "WXYZ-9876", "verification_uri": "https://github.com/login/device", "expires_in": 900, "interval": 0 }
        """)
        StubURLProtocol.queue(json: #"{ "error": "expired_token" }"#)

        let auth = GitHubAuth(session: stubbedSession(), sleep: { _ in })
        auth.signIn()
        try await waitForPhase(auth) {
            if case .failed = $0 { return true } else { return false }
        }
        XCTAssertNil(auth.token, "an expired flow must not leave a token behind")
    }

    // MARK: - Contents client

    func testFetchCachesETagAndServes304FromCache() async throws {
        let suiteName = "GitHubConnectTests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let client = GitHubContentClient(session: stubbedSession(), defaults: defaults)
        let location = GitHubContentClient.Location(owner: "o", repo: "r", branch: "main", path: "content")

        StubURLProtocol.queue(status: 200, body: Data("{\"a\":1}".utf8), headers: ["ETag": "\"v1\""])
        let first = try await client.fetchRaw(location: location, path: "content/x.json", token: "t")
        XCTAssertTrue(first.changed)

        StubURLProtocol.queue(status: 304, body: Data(), headers: [:])
        let second = try await client.fetchRaw(location: location, path: "content/x.json", token: "t")
        XCTAssertFalse(second.changed, "304 means unchanged")
        XCTAssertEqual(second.data, first.data, "the cached bytes serve the 304")
        XCTAssertEqual(StubURLProtocol.lastRequestHeaders["If-None-Match"], "\"v1\"")
    }

    func testUnauthorizedIsAnActionableError() async {
        let client = GitHubContentClient(session: stubbedSession(), defaults: UserDefaults(suiteName: "gh-401-\(UUID())")!)
        let location = GitHubContentClient.Location(owner: "o", repo: "r", branch: "main", path: "content")
        StubURLProtocol.queue(status: 401, body: Data(), headers: [:])
        do {
            _ = try await client.listDirectory(location: location, path: "content", token: "revoked")
            XCTFail("401 must throw")
        } catch let error as GitHubContentClient.ClientError {
            XCTAssertEqual(error, .unauthorized)
        } catch {
            XCTFail("wrong error: \(error)")
        }
    }

    func testDirectoryWalkFetchesNestedJSON() async throws {
        let suiteName = "GitHubConnectTests-walk-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let client = GitHubContentClient(session: stubbedSession(), defaults: defaults)
        let location = GitHubContentClient.Location(owner: "o", repo: "r", branch: "main", path: "content")

        StubURLProtocol.queue(json: """
        [ { "name": "programs", "path": "content/programs", "type": "dir" },
          { "name": "README.md", "path": "content/README.md", "type": "file" } ]
        """)
        StubURLProtocol.queue(json: """
        [ { "name": "plan.json", "path": "content/programs/plan.json", "type": "file" } ]
        """)
        StubURLProtocol.queue(status: 200, body: Data("{\"kind\":\"program\"}".utf8), headers: [:])

        let files = try await client.fetchContentFiles(at: location, token: "t")
        XCTAssertEqual(files?.map(\.name), ["plan.json"], "only .json files come back, recursively")
    }

    func testAProgramTakenFromGitHubKeepsRefreshingFromWhereThePhoneGotIt() async throws {
        let suiteName = "GitHubConnectTests-refresh-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        var activatedFiles: [(name: String, data: Data)] = []
        var activatedOrigin: String?
        let loader = AthleteProgramRemoteLoader(
            client: GitHubContentClient(session: stubbedSession(), defaults: defaults),
            token: { "token" },
            activeOrigin: { nil },
            knownOrigins: { ["github:someone/training@main/plan.json", "laptop:http://computer"] },
            isInstalled: { _ in false },
            activate: { files, origin in
                activatedFiles = files
                activatedOrigin = origin
            }
        )
        let program = Data(#"{"schema_version":1,"kind":"program","id":"plan"}"#.utf8)
        StubURLProtocol.queue(status: 200, body: program, headers: ["ETag": "\"v1\""])

        let result = try await loader.refresh(activePlanID: "plan")

        XCTAssertEqual(result, .activated)
        XCTAssertEqual(activatedFiles.map(\.name), ["plan.json"])
        XCTAssertEqual(activatedFiles.first?.data, program)
        XCTAssertEqual(activatedOrigin, "github:someone/training@main/plan.json")
        XCTAssertEqual(StubURLProtocol.lastRequestURL?.path, "/repos/someone/training/contents/plan.json")
    }

    func testAGitHubProgramWaitsForSignInAndAPhoneWithoutOneAsksForNothing() async throws {
        var activated = false
        var origins = ["github:someone/training@main/plan.json"]
        let loader = AthleteProgramRemoteLoader(
            client: GitHubContentClient(session: stubbedSession()),
            token: { nil },
            activeOrigin: { nil },
            knownOrigins: { origins },
            activate: { _, _ in activated = true }
        )

        let waiting = try await loader.refresh(activePlanID: "plan")
        XCTAssertEqual(waiting, .needsSignIn)
        origins = []
        let none = try await loader.refresh(activePlanID: "plan")
        XCTAssertEqual(none, .notConfigured)
        XCTAssertFalse(activated)
    }
}

/// FIFO stubbed responses; records the last request's headers.
final class StubURLProtocol: URLProtocol {
    nonisolated(unsafe) private static var responses: [(status: Int, body: Data, headers: [String: String])] = []
    nonisolated(unsafe) static var lastRequestHeaders: [String: String] = [:]
    nonisolated(unsafe) static var lastRequestURL: URL?
    private static let lock = NSLock()

    static func reset() {
        lock.lock()
        defer { lock.unlock() }
        responses = []
        lastRequestHeaders = [:]
        lastRequestURL = nil
    }

    static func queue(json: String) {
        queue(status: 200, body: Data(json.utf8), headers: [:])
    }

    /// The next request fails to arrive, as it does when the app is
    /// suspended mid-request.
    static func queueDroppedConnection() {
        queue(status: -1, body: Data(), headers: [:])
    }

    static func queue(status: Int, body: Data, headers: [String: String]) {
        lock.lock()
        defer { lock.unlock() }
        responses.append((status, body, headers))
    }

    // URLProtocol requires `class func` overrides — silence the house
    // static-over-class rule for these two.
    // swiftlint:disable static_over_final_class
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    // swiftlint:enable static_over_final_class

    override func startLoading() {
        Self.lock.lock()
        Self.lastRequestHeaders = request.allHTTPHeaderFields ?? [:]
        Self.lastRequestURL = request.url
        let next = Self.responses.isEmpty ? nil : Self.responses.removeFirst()
        Self.lock.unlock()

        guard let next, next.status >= 0 else {
            client?.urlProtocol(self, didFailWithError: URLError(.networkConnectionLost))
            return
        }
        let response = HTTPURLResponse(
            url: request.url!,
            statusCode: next.status,
            httpVersion: "HTTP/1.1",
            headerFields: next.headers
        )!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: next.body)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}
