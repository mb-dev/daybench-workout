import Foundation
import Observation
import WorkoutCore

/// Where the paired computer's address and this phone's token are kept. The
/// app keeps them in the Keychain.
public protocol PairingSecrets: Sendable {
    func load() -> Data?
    func save(_ data: Data)
    func delete()
}

/// The computer this phone is paired with (`scripts/progress/pair.py`). The
/// token goes only to the address it was issued for.
@MainActor
@Observable
public final class LaptopPairing {
    private struct Paired: Codable {
        var server: String
        var token: String
    }

    public enum Progress: Equatable, Sendable {
        case idle
        case pairing
        case failed(String)
    }

    private var paired: Paired?
    /// The heading for a link that failed. A phone that is connected stays
    /// connected, so it never says otherwise.
    public private(set) var failureTitle = "Not connected"
    public private(set) var progress = Progress.idle
    /// The computer no longer accepts this phone's token.
    public var needsPairing = false

    @ObservationIgnored private let secrets: any PairingSecrets
    @ObservationIgnored private let transport: any ProgressTransport

    public init(secrets: any PairingSecrets, transport: any ProgressTransport = URLSessionProgressTransport()) {
        self.secrets = secrets
        self.transport = transport
        paired = secrets.load().flatMap { try? JSONDecoder().decode(Paired.self, from: $0) }
    }

    public var server: String? { paired?.server }

    /// The name to show for the paired computer.
    public var computer: String? {
        paired.flatMap { URL(string: $0.server)?.host() }
    }

    public func token(for base: String) -> String? {
        base == paired?.server ? paired?.token : nil
    }

    /// Where coach requests go, once paired. Not while the app shows sample
    /// data.
    public var endpoint: ProgressEndpoint? {
        guard !SampleData.isActive else { return nil }
        return paired.map { ProgressEndpoint(baseURL: $0.server, token: $0.token) }
    }

    /// The link to use again after a computer that did not answer: its code is
    /// still good. A refused link needs a new one from the computer.
    public private(set) var linkToRetry: PairLink?

    /// Exchanges the link's code for this phone's token. A failure changes
    /// nothing that was there before.
    public func pair(_ link: PairLink, device: String) async -> Bool {
        guard progress != .pairing else { return false }
        progress = .pairing
        linkToRetry = nil
        guard var request = ProgressEndpoint(baseURL: link.server).request(path: "/v1/pair", method: "POST") else {
            return fail("That link's address is not valid.")
        }
        request.timeoutInterval = 10
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try? JSONEncoder().encode(["code": link.code, "device": device])
        let response: ProgressResponse
        do {
            response = try await transport.send(request)
        } catch {
            linkToRetry = link
            return fail("Could not reach your computer. Check that Tailscale is on, on both.")
        }
        switch response.statusCode {
        case 200:
            guard let reply = try? JSONDecoder().decode([String: String].self, from: response.body),
                  let token = reply["token"], !token.isEmpty else {
                return fail("There is no Daybench on that computer.")
            }
            let new = Paired(server: link.server, token: token)
            if let data = try? JSONEncoder().encode(new) { secrets.save(data) }
            paired = new
            needsPairing = false
            progress = .idle
            return true
        case 403:
            let refused = "That link was already used or is too old."
            guard let computer, !needsPairing else { return fail("\(refused) Make a new one on your computer.") }
            return fail(
                link.server == server
                    ? "\(refused) This phone is still connected to \(computer)."
                    : "\(refused) Make a new one on that computer. This phone is still connected to \(computer).",
                title: "Link already used"
            )
        case 500...:
            linkToRetry = link
            return fail("The computer answered \(response.statusCode). Try again.")
        default:
            return fail("There is no Daybench on that computer.")
        }
    }

    /// Drops the computer's address and this phone's token.
    public func forget() {
        secrets.delete()
        paired = nil
        needsPairing = false
        progress = .idle
    }

    public func reject(_ reason: String) {
        linkToRetry = nil
        progress = .failed(reason)
    }

    /// The failure was read.
    public func dismissFailure() {
        if case .failed = progress { progress = .idle }
    }

    private func fail(_ reason: String, title: String? = nil) -> Bool {
        failureTitle = title ?? (paired == nil || needsPairing ? "Not connected" : "Could not use that link")
        progress = .failed(reason)
        return false
    }
}
