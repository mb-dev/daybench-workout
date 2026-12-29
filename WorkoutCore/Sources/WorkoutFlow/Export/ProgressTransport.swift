import Foundation

/// A server's answer, reduced to what the publisher reads.
public struct ProgressResponse: Sendable {
    public var statusCode: Int
    public var body: Data

    public init(statusCode: Int, body: Data) {
        self.statusCode = statusCode
        self.body = body
    }
}

/// Network constants shared by the publisher and its real transport.
public enum ProgressNetwork {
    /// Seconds before one request gives up; a powered-off laptop must not
    /// hold up the app.
    public static let requestTimeout: TimeInterval = 5
}

/// The network seam. Throws only when no HTTP answer was obtained
/// (unreachable, timed out, DNS); any HTTP status is a normal return.
public protocol ProgressTransport: Sendable {
    func send(_ request: URLRequest) async throws -> ProgressResponse
}

/// Real transport. Ephemeral session: nothing cached or stored, and no
/// waiting for connectivity, so a laptop that is off fails fast.
public struct URLSessionProgressTransport: ProgressTransport {
    private let session: URLSession

    public init(timeout: TimeInterval = ProgressNetwork.requestTimeout) {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.waitsForConnectivity = false
        configuration.timeoutIntervalForRequest = timeout
        configuration.timeoutIntervalForResource = timeout
        session = URLSession(configuration: configuration)
    }

    public func send(_ request: URLRequest) async throws -> ProgressResponse {
        let (body, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        return ProgressResponse(statusCode: http.statusCode, body: body)
    }
}
