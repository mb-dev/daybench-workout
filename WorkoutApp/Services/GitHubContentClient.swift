import Foundation
import WorkoutCore

/// Read-only GitHub Contents API client — lists a repo directory and
/// fetches file bytes. ETags cached per URL so "Check for updates" on
/// unchanged content answers 304 without transferring files. The app
/// never writes definition files; this client has no write path at all.
struct GitHubContentClient {
    struct Location: Equatable {
        var owner: String
        var repo: String
        var branch: String
        var path: String

        var originDescription: String { "github:\(owner)/\(repo)@\(branch)/\(path)" }

        init(owner: String, repo: String, branch: String, path: String) {
            self.owner = owner
            self.repo = repo
            self.branch = branch
            self.path = path
        }

        /// The location `originDescription` wrote.
        init?(originDescription origin: String) {
            guard origin.hasPrefix("github:"),
                  let at = origin.firstIndex(of: "@") else { return nil }
            let repository = origin[origin.index(origin.startIndex, offsetBy: 7)..<at].split(separator: "/")
            let rest = origin[origin.index(after: at)...].split(separator: "/", maxSplits: 1)
            guard repository.count == 2, rest.count == 2 else { return nil }
            self.init(owner: String(repository[0]), repo: String(repository[1]), branch: String(rest[0]), path: String(rest[1]))
        }
    }

    enum ClientError: Error, LocalizedError, Equatable {
        case unauthorized
        case notFound(String)
        case badResponse(Int)

        var errorDescription: String? {
            switch self {
            case .unauthorized:
                return "GitHub rejected the token — sign in again (and make sure the app is installed on the repo)."
            case .notFound(let path):
                return "Not found: \(path). Check owner/repo/branch/path, and that the GitHub App is installed on this repo."
            case .badResponse(let code):
                return "GitHub answered \(code)."
            }
        }
    }

    struct DirectoryEntry: Decodable {
        let name: String
        let path: String
        let type: String
    }

    var session: URLSession = .shared
    var defaults: UserDefaults = .standard

    /// Recursively fetches every .json under `location.path`
    /// (programs/ + packs/ subdirectories included). Returns nil when
    /// EVERY request answered 304 — content unchanged since last pull.
    func fetchContentFiles(at location: Location, token: String) async throws -> [(name: String, data: Data)]? {
        var files: [(name: String, data: Data)] = []
        var anyChange = false
        var directories = [location.path]

        while let directory = directories.popLast() {
            let entries = try await listDirectory(location: location, path: directory, token: token)
            for entry in entries {
                switch entry.type {
                case "dir":
                    directories.append(entry.path)
                case "file" where entry.name.hasSuffix(".json"):
                    let (data, changed) = try await fetchRaw(location: location, path: entry.path, token: token)
                    anyChange = anyChange || changed
                    files.append((name: entry.name, data: data))
                default:
                    continue
                }
            }
        }
        return anyChange ? files : nil
    }

    func listDirectory(location: Location, path: String, token: String) async throws -> [DirectoryEntry] {
        let (data, _) = try await get(
            url: contentsURL(location: location, path: path),
            accept: "application/vnd.github+json",
            token: token,
            cacheKey: nil
        )
        return try JSONDecoder().decode([DirectoryEntry].self, from: data)
    }

    /// Returns the bytes plus whether they changed since the cached
    /// ETag (304 answers serve the cached copy).
    func fetchRaw(location: Location, path: String, token: String) async throws -> (data: Data, changed: Bool) {
        let url = contentsURL(location: location, path: path)
        let cacheKey = "githubContent.\(url.absoluteString)"
        let (data, notModified) = try await get(
            url: url,
            accept: "application/vnd.github.raw+json",
            token: token,
            cacheKey: cacheKey
        )
        return (data, !notModified)
    }

    private func contentsURL(location: Location, path: String) -> URL {
        var components = URLComponents(string: "https://api.github.com/repos/\(location.owner)/\(location.repo)/contents/\(path)")!
        components.queryItems = [URLQueryItem(name: "ref", value: location.branch)]
        return components.url!
    }

    /// GET with token + optional ETag revalidation. When `cacheKey` is
    /// set, a 304 serves the cached bytes and reports `notModified`.
    private func get(url: URL, accept: String, token: String, cacheKey: String?) async throws -> (Data, Bool) {
        var request = URLRequest(url: url)
        request.setValue(accept, forHTTPHeaderField: "Accept")
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("2022-11-28", forHTTPHeaderField: "X-GitHub-Api-Version")
        if let cacheKey, let etag = defaults.string(forKey: "\(cacheKey).etag") {
            request.setValue(etag, forHTTPHeaderField: "If-None-Match")
        }

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw ClientError.badResponse(0) }
        switch http.statusCode {
        case 200:
            if let cacheKey {
                if let etag = http.value(forHTTPHeaderField: "ETag") {
                    defaults.set(etag, forKey: "\(cacheKey).etag")
                }
                defaults.set(data, forKey: "\(cacheKey).data")
            }
            return (data, false)
        case 304:
            guard let cacheKey, let cached = defaults.data(forKey: "\(cacheKey).data") else {
                throw ClientError.badResponse(304)
            }
            return (cached, true)
        case 401, 403:
            throw ClientError.unauthorized
        case 404:
            throw ClientError.notFound(url.path)
        default:
            throw ClientError.badResponse(http.statusCode)
        }
    }
}

/// A program kept in a GitHub repository, refreshed when the app launches.
/// Exercise packs remain bundled with the app; the repository only needs to
/// contain the program JSON.
struct AthleteProgramRemoteLoader {
    enum RefreshResult: Equatable {
        case notConfigured
        case needsSignIn
        case unchanged
        case activated
    }

    typealias Activation = (_ files: [(name: String, data: Data)], _ origin: String) throws -> Void

    var client = GitHubContentClient()
    var token: () -> String? = { KeychainStore.string(for: GitHubAuth.tokenAccount) }
    var activeOrigin: () -> String? = {
        guard case .directory(_, _, let origin) = ContentVersionStore.shared.activeSource else { return nil }
        return origin
    }
    /// Every origin ever activated, oldest first.
    var knownOrigins: () -> [String] = { ContentVersionStore.shared.records.map(\.origin) }
    var isInstalled: (String) -> Bool = { ContentRegistry.shared.snapshot.program(id: $0) != nil }
    var activate: Activation = { files, origin in
        try ContentActivation.activate(files: files, origin: origin)
    }

    /// The repository this phone already takes its program from. It is what
    /// the phone itself recorded; the app names nobody's.
    private var location: GitHubContentClient.Location? {
        ([activeOrigin()].compactMap(\.self) + knownOrigins().reversed())
            .lazy.compactMap { GitHubContentClient.Location(originDescription: $0) }.first
    }

    func refresh(activePlanID: String?) async throws -> RefreshResult {
        guard let location else { return .notConfigured }
        guard let token = token(), !token.isEmpty else { return .needsSignIn }

        let file = try await client.fetchRaw(location: location, path: location.path, token: token)
        let origin = location.originDescription
        if !file.changed, activeOrigin() == origin, activePlanID.map(isInstalled) ?? true { return .unchanged }

        try activate(
            [(name: URL(fileURLWithPath: location.path).lastPathComponent, data: file.data)],
            origin
        )
        return .activated
    }
}
