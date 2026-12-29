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
    /// Entries deleted on this phone that the computer still has: it runs an
    /// older version, or this phone is not paired with it. Tried again later.
    public var notRemoved = 0
    /// Why the batch stopped early; `nil` when it ran to the end.
    public var failure: String?
    /// The computer did not answer at all.
    public var isUnreachable = false
    /// The computer had none of what it once acknowledged: it was emptied or
    /// rebuilt, and got everything again.
    public var startedOver = false
    /// True when publishing is not configured, so nothing was attempted.
    public var isOff = false

    public static let off = ProgressPublishResult(isOff: true)

    /// The computer now has everything, and nothing more.
    public var isComplete: Bool { !isOff && failure == nil && rejected == 0 && notRemoved == 0 }

    /// One line for the UI.
    public var summary: String {
        if isOff { return "Your computer is not connected." }
        var parts = ["Sent \(sent)", "\(unchanged) already there"]
        if rejected > 0 { parts.append("\(rejected) not taken") }
        if notRemoved > 0 { parts.append("\(notRemoved) deleted here but still there") }
        if let failure, sent + unchanged + rejected == 0 {
            return failure.prefix(1).uppercased() + failure.dropFirst() + "."
        }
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

    /// "could not reach mac.example.ts.net"
    var unreachable: String { "could not reach \(URL(string: baseURL)?.host() ?? "your computer")" }

    private static func documentPath(_ key: String) -> String {
        let parts = key.split(separator: "/", maxSplits: 1).map {
            $0.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed.subtracting(CharacterSet(charactersIn: "/")))
                ?? String($0)
        }
        return "/v1/documents/" + parts.joined(separator: "/")
    }

    /// What the computer has now, "sessions/<id>" to its hash.
    func storedDocuments(over transport: any ProgressTransport) async -> ProgressIndexOutcome {
        guard let request = request(path: "/v1/index") else {
            return .stopped("the address of your computer is not valid")
        }
        guard let response = try? await transport.send(request) else { return .unreachable }
        switch response.statusCode {
        case 401, 403:
            return .stopped("connect this phone again (\(response.statusCode))")
        case 500...:
            return .stopped("your computer answered \(response.statusCode)")
        default:
            struct Entry: Decodable { var kind: String; var id: String; var sha256: String }
            guard response.statusCode == 200,
                  let entries = try? JSONDecoder().decode([Entry].self, from: response.body) else { return .unknown }
            return .listed(Dictionary(entries.map { ("\($0.kind)/\($0.id)", $0.sha256) }) { first, _ in first })
        }
    }

    /// Takes a document off the computer, which keeps the file aside.
    func remove(_ key: String, over transport: any ProgressTransport) async -> ProgressRemovalOutcome {
        guard let request = request(path: Self.documentPath(key), method: "DELETE") else { return .unsupported }
        guard let response = try? await transport.send(request) else { return .unreachable }
        switch response.statusCode {
        case 200: return .removed
        case 401, 403: return .stopped("connect this phone again (\(response.statusCode))")
        case 404, 405, 501: return .unsupported
        default: return .stopped("your computer answered \(response.statusCode)")
        }
    }

    /// Stores one document on the laptop, `key` being "sessions/<id>".
    func store(_ data: Data, sha256: String, key: String, over transport: any ProgressTransport) async
        -> ProgressStoreOutcome {
        await store(data, sha256: sha256, path: Self.documentPath(key), name: key, over: transport)
    }

    /// Stores one document on the laptop. `name` identifies it in a
    /// failure message.
    func store(
        _ data: Data, sha256: String, path: String, name: String, over transport: any ProgressTransport
    ) async -> ProgressStoreOutcome {
        guard var request = request(path: path, method: "POST") else {
            return .stopped("the address of your computer is not valid")
        }
        request.httpBody = data
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(sha256, forHTTPHeaderField: "X-Content-SHA256")
        let response: ProgressResponse
        do {
            response = try await transport.send(request)
        } catch {
            return .unreachable
        }
        switch response.statusCode {
        case 200, 201:
            let reply = try? JSONSerialization.jsonObject(with: response.body) as? [String: Any]
            return reply?["sha256"] as? String == sha256 ? .stored : .stopped("your computer stored different bytes for \(name)")
        case 401, 403:
            return .stopped("connect this phone again (\(response.statusCode))")
        case 400...499 where response.statusCode != 408 && response.statusCode != 429:
            return .rejected(response.statusCode)
        default:
            return .stopped("your computer answered \(response.statusCode)")
        }
    }
}

/// How the laptop answered one document.
enum ProgressStoreOutcome: Equatable {
    /// It acknowledged exactly the bytes that were sent.
    case stored
    /// It refused this document; others may still be accepted.
    case rejected(Int)
    /// It did not answer.
    case unreachable
    /// Nothing more can be sent now, and why.
    case stopped(String)
}

/// How the computer answered "what do you have?".
enum ProgressIndexOutcome: Equatable {
    case listed([String: String])
    /// It has no list; only what this phone remembers can tell.
    case unknown
    case unreachable
    case stopped(String)
}

/// How the computer answered the removal of one document.
enum ProgressRemovalOutcome: Equatable {
    /// It no longer has it.
    case removed
    /// An older version that cannot remove anything.
    case unsupported
    case unreachable
    case stopped(String)
}

/// Best-effort publisher of the logbook to the owner's laptop receiver
/// (`scripts/progress/server.py`). Off until a base URL is set. It never
/// throws and never blocks a workout: every problem becomes a
/// `ProgressPublishResult.failure` and the same documents are simply tried
/// again on the next call.
///
/// Every call first asks the computer what it has, and sends what is missing
/// or different there: a computer that was emptied or rebuilt gets the whole
/// log again, and one that does not answer is reported as such. A server
/// without that list falls back to the hashes it acknowledged before.
///
/// Only an entry the person deleted on this phone is taken off the computer
/// (`deleted`). What the phone merely does not have is left alone.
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

    /// When this computer last had everything, also from an earlier launch.
    public var lastSentAt: Date? {
        _ = lastAttemptAt
        return defaults.object(forKey: Key.lastSentAt) as? Date
    }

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
        static let deleted = "progressPublisher.deleted"
        static let lastSentAt = "progressPublisher.lastSentAt"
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
        set {
            if newValue != baseURLString { defaults.removeObject(forKey: Key.lastSentAt) }
            defaults.set(newValue, forKey: Key.baseURL)
        }
    }

    /// An empty address on a paired phone is an app that was installed again.
    public func adoptAddress(of pairing: LaptopPairing) {
        if baseURLString.isEmpty, let server = pairing.server { baseURLString = server }
    }

    /// Optional shared token sent as a bearer credential.
    public var token: String {
        get { defaults.string(forKey: Key.token) ?? "" }
        set { defaults.set(newValue, forKey: Key.token) }
    }

    /// Set by "Send everything again": the next publish sends every
    /// document, whatever the computer says it has.
    @ObservationIgnored private var sendsEverything = false

    /// The person deleted this entry on the phone; the next publish takes it
    /// off the computer too.
    public func deleted(_ kind: ExportKind, id: String) {
        guard !SampleData.isActive else { return }
        let key = "\(kind.rawValue)/\(id)"
        guard !deletedKeys.contains(key) else { return }
        deletedKeys.append(key)
    }

    private var deletedKeys: [String] {
        get { defaults.stringArray(forKey: Key.deleted) ?? [] }
        set { defaults.set(newValue, forKey: Key.deleted) }
    }

    /// Forget which documents the server has, so the next publish re-sends
    /// everything.
    public func forgetAcknowledgements() {
        sendsEverything = true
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
            return record(ProgressPublishResult(failure: "the address of your computer is not valid"))
        case .valid(let value):
            base = value
        }
        guard !isPublishing else {
            return ProgressPublishResult(failure: "it is already sending")
        }
        isPublishing = true
        defer { isPublishing = false }

        let documents: [ExportDocument]
        do {
            documents = try ExportBundle.fetch(from: context).documents()
        } catch {
            return record(ProgressPublishResult(failure: "could not read the log (\(error.localizedDescription))"))
        }

        var acknowledged = acknowledgedHashes(for: base)
        let endpoint = endpoint(at: base)
        var result = ProgressPublishResult()
        var listed: [String: String]?
        switch await endpoint.storedDocuments(over: transport) {
        case .listed(let stored):
            listed = stored
            result.startedOver = !acknowledged.isEmpty && acknowledged.keys.allSatisfy { stored[$0] == nil }
            if !sendsEverything {
                acknowledged = stored
                defaults.set(acknowledged, forKey: Key.acknowledgedHashes)
            }
        case .unknown:
            break
        case .unreachable:
            result.isUnreachable = true
            result.failure = endpoint.unreachable
            return record(result)
        case .stopped(let reason):
            result.failure = reason
            return record(result)
        }
        sendsEverything = false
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
            let outcome = await endpoint.store(document.data, sha256: document.sha256, key: key, over: transport)
            switch outcome {
            case .stored:
                acknowledged[key] = document.sha256
                defaults.set(acknowledged, forKey: Key.acknowledgedHashes)
                result.sent += 1
            case .rejected:
                result.rejected += 1
            case .unreachable:
                result.isUnreachable = true
                result.failure = endpoint.unreachable
            case .stopped(let reason):
                result.failure = reason
            }
            if result.failure != nil { break }
        }
        if result.failure == nil {
            await removeDeleted(from: endpoint, listed: listed, onPhone: documents, into: &result)
        }
        return record(result)
    }

    private func removeDeleted(
        from endpoint: ProgressEndpoint, listed: [String: String]?, onPhone: [ExportDocument],
        into result: inout ProgressPublishResult
    ) async {
        let present = Set(onPhone.map { "\($0.kind.rawValue)/\($0.id)" })
        let isPaired = pairedToken?(endpoint.baseURL) != nil
        for key in deletedKeys {
            // Back on the phone, or not on the computer: nothing to take off.
            if present.contains(key) || (listed != nil && listed?[key] == nil) {
                deletedKeys.removeAll { $0 == key }
                continue
            }
            guard isPaired else {
                result.notRemoved += 1
                continue
            }
            // Disconnected or pointed elsewhere while this was sending.
            guard case .valid(endpoint.baseURL) = resolvedBase() else { return }
            switch await endpoint.remove(key, over: transport) {
            case .removed:
                deletedKeys.removeAll { $0 == key }
            case .unsupported:
                result.notRemoved += 1
            case .unreachable:
                result.isUnreachable = true
                result.failure = endpoint.unreachable
                return
            case .stopped(let reason):
                result.failure = reason
                return
            }
        }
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
        if result.isComplete { defaults.set(now(), forKey: Key.lastSentAt) }
        lastResult = result
        lastAttemptAt = now()
        return result
    }
}
