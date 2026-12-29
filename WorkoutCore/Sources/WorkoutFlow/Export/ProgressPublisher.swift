import Foundation
import Observation
import SwiftData
import WorkoutCore

/// What one `publishPending` call did.
public struct ProgressPublishResult: Equatable, Sendable {
    public var sent = 0
    public var unchanged = 0
    /// Documents the server refused outright (a 4xx other than auth or
    /// throttling); they will be retried next time but do not stop the batch.
    public var rejected = 0
    /// Why the batch stopped early; `nil` when it ran to the end.
    public var failure: String?
    /// True when publishing is not configured, so nothing was attempted.
    public var isOff = false

    public static let off = ProgressPublishResult(isOff: true)

    /// One line for the UI.
    public var summary: String {
        if isOff { return "Publishing is off." }
        var parts = ["Sent \(sent)", "\(unchanged) already up to date"]
        if rejected > 0 { parts.append("\(rejected) rejected") }
        let line = parts.joined(separator: ", ")
        guard let failure else { return line + "." }
        return "\(line). Stopped: \(failure)"
    }
}

/// Where the owner's laptop receiver is: the validated base URL and the
/// optional bearer token the publisher already holds. Shared with
/// `DefinitionSync`, which pulls definitions from the same server.
public struct ProgressEndpoint: Equatable, Sendable {
    public var baseURL: String
    public var token: String?

    public init(baseURL: String, token: String? = nil) {
        self.baseURL = baseURL
        self.token = token
    }

    /// A request for `path` ("/v1/definitions") carrying the token.
    public func request(path: String, method: String = "GET") -> URLRequest? {
        guard let url = URL(string: baseURL + path) else { return nil }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.timeoutInterval = ProgressNetwork.requestTimeout
        if let token, !token.isEmpty {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        return request
    }

    /// Stores one document on the laptop. `name` identifies it in a
    /// failure message.
    func store(
        _ data: Data, sha256: String, path: String, name: String, over transport: any ProgressTransport
    ) async -> ProgressStoreOutcome {
        guard var request = request(path: path, method: "POST") else {
            return .stopped("the URL is not a valid http(s) address")
        }
        request.httpBody = data
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(sha256, forHTTPHeaderField: "X-Content-SHA256")
        let response: ProgressResponse
        do {
            response = try await transport.send(request)
        } catch {
            return .stopped("could not reach the server (\(error.localizedDescription))")
        }
        switch response.statusCode {
        case 200, 201:
            let reply = try? JSONSerialization.jsonObject(with: response.body) as? [String: Any]
            return reply?["sha256"] as? String == sha256 ? .stored : .stopped("the server stored different bytes for \(name)")
        case 401, 403:
            return .stopped("pair this phone again, or check the token (\(response.statusCode))")
        case 400...499 where response.statusCode != 408 && response.statusCode != 429:
            return .rejected(response.statusCode)
        default:
            return .stopped("the server answered \(response.statusCode)")
        }
    }
}

/// How the laptop answered one document.
enum ProgressStoreOutcome: Equatable {
    /// It acknowledged exactly the bytes that were sent.
    case stored
    /// It refused this document; others may still be accepted.
    case rejected(Int)
    /// Nothing more can be sent now, and why.
    case stopped(String)
}

/// Best-effort publisher of the logbook to the owner's laptop receiver
/// (`scripts/progress/server.py`). Off until a base URL is set. It never
/// throws and never blocks a workout: every problem becomes a
/// `ProgressPublishResult.failure` and the same documents are simply tried
/// again on the next call.
///
/// Idempotence lives here, not on the server: the publisher remembers the
/// hash the server acknowledged per document and only re-sends a document
/// whose bytes changed (a session can be edited after it closed).
@MainActor
@Observable
public final class ProgressPublisher {
    public static let shared = ProgressPublisher()

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let transport: any ProgressTransport
    @ObservationIgnored private let now: () -> Date

    public private(set) var lastResult: ProgressPublishResult?
    public private(set) var lastAttemptAt: Date?
    public private(set) var isPublishing = false

    /// Runs after every `publishPending`, whatever it did. The app uses it
    /// to look for newer definitions on the same server right after the
    /// phone has talked to it.
    @ObservationIgnored public var afterPublish: (@MainActor () async -> Void)?

    /// This phone's own token for an address it was paired with, which wins
    /// over a typed one.
    @ObservationIgnored public var pairedToken: (@MainActor (String) -> String?)?

    enum Key {
        static let baseURL = "progressPublisher.baseURL"
        static let token = "progressPublisher.token"
        static let acknowledgedServer = "progressPublisher.acknowledgedServer"
        static let acknowledgedHashes = "progressPublisher.acknowledgedHashes"
    }

    public init(
        defaults: UserDefaults = .standard,
        transport: any ProgressTransport = URLSessionProgressTransport(),
        now: @escaping () -> Date = { .now }
    ) {
        self.defaults = defaults
        self.transport = transport
        self.now = now
    }

    /// What the owner types, e.g. `http://100.64.0.1:8787`. Empty means off.
    public var baseURLString: String {
        get { defaults.string(forKey: Key.baseURL) ?? "" }
        set { defaults.set(newValue, forKey: Key.baseURL) }
    }

    /// Optional shared token sent as a bearer credential.
    public var token: String {
        get { defaults.string(forKey: Key.token) ?? "" }
        set { defaults.set(newValue, forKey: Key.token) }
    }

    /// Forget which documents the server has, so the next publish re-sends
    /// everything (e.g. after the laptop's data folder was wiped).
    public func forgetAcknowledgements() {
        defaults.removeObject(forKey: Key.acknowledgedServer)
        defaults.removeObject(forKey: Key.acknowledgedHashes)
    }

    /// The configured receiver, or `nil` while publishing is off or the URL
    /// is not a valid http(s) address.
    public var endpoint: ProgressEndpoint? {
        guard case .valid(let base) = resolvedBase() else { return nil }
        return endpoint(at: base)
    }

    private func endpoint(at base: String) -> ProgressEndpoint {
        let token = pairedToken?(base) ?? token.trimmingCharacters(in: .whitespacesAndNewlines)
        return ProgressEndpoint(baseURL: base, token: token.isEmpty ? nil : token)
    }

    @discardableResult
    public func publishPending(context: ModelContext) async -> ProgressPublishResult {
        let result = await sendPending(context: context)
        await afterPublish?()
        return result
    }

    private func sendPending(context: ModelContext) async -> ProgressPublishResult {
        let base: String
        switch resolvedBase() {
        case .off:
            return ProgressPublishResult.off
        case .invalid:
            return record(ProgressPublishResult(failure: "the URL is not a valid http(s) address"))
        case .valid(let value):
            base = value
        }
        guard !isPublishing else {
            return ProgressPublishResult(failure: "a publish is already running")
        }
        isPublishing = true
        defer { isPublishing = false }

        let documents: [ExportDocument]
        do {
            documents = try ExportBundle.fetch(from: context).documents()
        } catch {
            return record(ProgressPublishResult(failure: "could not read the logbook (\(error.localizedDescription))"))
        }

        var acknowledged = acknowledgedHashes(for: base)
        let endpoint = endpoint(at: base)
        var result = ProgressPublishResult()
        for document in documents {
            let key = "\(document.kind.rawValue)/\(document.id)"
            if acknowledged[key] == document.sha256 {
                result.unchanged += 1
                continue
            }
            // Turned off or pointed elsewhere while this was sending.
            guard case .valid(base) = resolvedBase() else {
                result.failure = "the address changed"
                break
            }
            let id = document.id.addingPercentEncoding(
                withAllowedCharacters: .urlPathAllowed.subtracting(CharacterSet(charactersIn: "/"))
            ) ?? document.id
            let outcome = await endpoint.store(
                document.data, sha256: document.sha256,
                path: "/v1/documents/\(document.kind.rawValue)/\(id)", name: key, over: transport
            )
            switch outcome {
            case .stored:
                acknowledged[key] = document.sha256
                defaults.set(acknowledged, forKey: Key.acknowledgedHashes)
                result.sent += 1
            case .rejected:
                result.rejected += 1
            case .stopped(let reason):
                result.failure = reason
            }
            if result.failure != nil { break }
        }
        return record(result)
    }

    // MARK: - Internals

    private enum ResolvedBase {
        case off
        case invalid
        case valid(String)
    }

    private func resolvedBase() -> ResolvedBase {
        // Everything that goes to the computer, both ways, asks here first.
        guard !SampleData.isActive else { return .off }
        var text = baseURLString.trimmingCharacters(in: .whitespacesAndNewlines)
        while text.hasSuffix("/") { text.removeLast() }
        guard !text.isEmpty else { return .off }
        guard let url = URL(string: text),
              let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https",
              url.host?.isEmpty == false else { return .invalid }
        return .valid(text)
    }

    /// Hashes acknowledged by this server; a different base URL is a
    /// different server, which has none of them.
    private func acknowledgedHashes(for base: String) -> [String: String] {
        guard defaults.string(forKey: Key.acknowledgedServer) == base else {
            defaults.set(base, forKey: Key.acknowledgedServer)
            defaults.removeObject(forKey: Key.acknowledgedHashes)
            return [:]
        }
        return defaults.dictionary(forKey: Key.acknowledgedHashes) as? [String: String] ?? [:]
    }

    private func record(_ result: ProgressPublishResult) -> ProgressPublishResult {
        lastResult = result
        lastAttemptAt = now()
        return result
    }
}
