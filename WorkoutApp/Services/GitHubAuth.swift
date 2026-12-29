import Foundation
import Observation
import WorkoutCore

/// GitHub App device flow — the friend-friendly sign-in: no client
/// secret ships (device flow needs none), no scopes are sent (a GitHub
/// App's permissions come from its configuration: Contents read-only),
/// and the token only reaches repos the user installed the app on.
@MainActor
@Observable
final class GitHubAuth {
    /// The registered GitHub App's public client ID.
    nonisolated static let clientID = "Iv23livGPkyqWPi1evzQ"
    nonisolated static let tokenAccount = "github-access-token"

    enum Phase: Equatable {
        case signedOut
        /// Show `userCode`, open `verificationURL`, keep polling.
        case waitingForUser(userCode: String, verificationURL: URL)
        case signedIn
        case failed(String)
    }

    private(set) var phase: Phase

    private let session: URLSession
    private let sleep: (Int) async throws -> Void
    private let profile: AthleteProfileStore
    private var pollTask: Task<Void, Never>?

    init(
        session: URLSession = .shared,
        sleep: @escaping (Int) async throws -> Void = { try await Task.sleep(for: .seconds($0)) },
        profile: AthleteProfileStore = .shared
    ) {
        self.session = session
        self.sleep = sleep
        self.profile = profile
        self.phase = KeychainStore.string(for: Self.tokenAccount) == nil ? .signedOut : .signedIn
    }

    var token: String? { KeychainStore.string(for: Self.tokenAccount) }

    func signOut() {
        pollTask?.cancel()
        KeychainStore.delete(account: Self.tokenAccount)
        profile.save(githubLogin: nil)
        phase = .signedOut
    }

    /// Asks GitHub which account the saved token belongs to and records
    /// it on the athlete profile, where program assignments are matched.
    /// Needs no permission beyond the sign-in itself. A token GitHub no
    /// longer accepts signs the install out; any other failure leaves
    /// the profile as it was and the next launch asks again.
    func refreshAccountName() async {
        guard let token else { return }
        var request = URLRequest(url: URL(string: "https://api.github.com/user")!)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        guard let (data, response) = try? await session.data(for: request) else { return }
        let status = (response as? HTTPURLResponse)?.statusCode
        if status == 401 {
            signOut()
            return
        }
        guard status == 200,
              let account = try? JSONDecoder().decode(Account.self, from: data) else { return }
        profile.save(githubLogin: account.login)
    }

    private struct Account: Decodable {
        let login: String
    }

    /// Starts the device flow: requests a user code, then polls for the
    /// token until granted, denied, or expired.
    func signIn() {
        pollTask?.cancel()
        pollTask = Task { [weak self] in
            await self?.runDeviceFlow()
        }
    }

    private struct DeviceCodeResponse: Decodable {
        let deviceCode: String
        let userCode: String
        let verificationUri: String
        let expiresIn: Int
        let interval: Int

        enum CodingKeys: String, CodingKey {
            case deviceCode = "device_code"
            case userCode = "user_code"
            case verificationUri = "verification_uri"
            case expiresIn = "expires_in"
            case interval
        }
    }

    private struct TokenResponse: Decodable {
        let accessToken: String?
        let error: String?

        enum CodingKeys: String, CodingKey {
            case accessToken = "access_token"
            case error
        }
    }

    private func runDeviceFlow() async {
        do {
            let device: DeviceCodeResponse = try await post(
                url: URL(string: "https://github.com/login/device/code")!,
                body: "client_id=\(Self.clientID)"
            )
            guard let verificationURL = URL(string: device.verificationUri) else {
                phase = .failed("GitHub returned an unusable verification URL.")
                return
            }
            phase = .waitingForUser(userCode: device.userCode, verificationURL: verificationURL)

            var interval = max(device.interval, 5)
            let deadline = Date.now.addingTimeInterval(TimeInterval(device.expiresIn))
            while Date.now < deadline, !Task.isCancelled {
                try await sleep(interval)
                // Entering the code means leaving the app, which suspends
                // it and drops whatever check was in flight. A check that
                // fails to arrive is not an answer: keep the code and ask
                // again until GitHub replies or the code expires.
                let token: TokenResponse
                do {
                    token = try await post(
                        url: URL(string: "https://github.com/login/oauth/access_token")!,
                        body: "client_id=\(Self.clientID)&device_code=\(device.deviceCode)&grant_type=urn:ietf:params:oauth:grant-type:device_code"
                    )
                } catch is CancellationError {
                    throw CancellationError()
                } catch {
                    if Task.isCancelled { throw CancellationError() }
                    continue
                }
                if let accessToken = token.accessToken {
                    KeychainStore.set(accessToken, for: Self.tokenAccount)
                    phase = .signedIn
                    await refreshAccountName()
                    return
                }
                switch token.error {
                case "authorization_pending":
                    continue
                case "slow_down":
                    interval += 5
                case "expired_token":
                    phase = .failed("The sign-in code expired — try again.")
                    return
                case "access_denied":
                    phase = .failed("Sign-in was declined on GitHub.")
                    return
                default:
                    phase = .failed("GitHub sign-in failed (\(token.error ?? "unknown")).")
                    return
                }
            }
            if case .waitingForUser = phase {
                phase = .failed("The sign-in code expired — try again.")
            }
        } catch is CancellationError {
            // A restarted flow owns the phase now.
        } catch {
            phase = .failed("Couldn't reach GitHub: \(error.localizedDescription)")
        }
    }

    private func post<Response: Decodable>(url: URL, body: String) async throws -> Response {
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = Data(body.utf8)
        let (data, _) = try await session.data(for: request)
        return try JSONDecoder().decode(Response.self, from: data)
    }
}
