import CryptoKit
import Foundation

/// The one place export JSON is encoded, so the same data always yields the
/// same bytes. Determinism matters because the publisher decides whether a
/// document changed by comparing hashes of these bytes.
///
/// Dates are ISO-8601 in UTC with an explicit `Z` zone. UTC, not the device
/// zone, is deliberate: a device-local offset would change every document's
/// bytes (and force a re-send of the whole logbook) whenever the phone
/// crosses a time zone. Readers convert to the athlete's zone themselves.
public enum ExportCoding {
    /// Version line of the export documents. Bump on any shape change.
    public static let schemaVersion = 12

    public static func encode<T: Encodable>(_ value: T) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(value)
    }

    public static func decode<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(type, from: data)
    }

    /// Lowercase hex SHA-256, the hash carried in `X-Content-SHA256`.
    public static func sha256Hex(of data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
}

/// What kind of document an export is; the raw value is the URL segment.
public enum ExportKind: String, CaseIterable, Sendable {
    case sessions
    case cardio
    case bodyweight
}

/// One encoded, hashed document ready to ship.
public struct ExportDocument: Equatable, Sendable {
    public let kind: ExportKind
    public let id: String
    public let date: Date
    public let data: Data
    public let sha256: String

    public init(kind: ExportKind, id: String, date: Date, data: Data) {
        self.kind = kind
        self.id = id
        self.date = date
        self.data = data
        self.sha256 = ExportCoding.sha256Hex(of: data)
    }
}
