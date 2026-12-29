import Foundation
import CryptoKit

/// A content version's identity: each file's SHA-256 plus one combined
/// hash over the sorted (name, hash) list — the (file, hash) immutability
/// the versioning design defines. Same bytes anywhere (bundle, repo,
/// GitHub) ⇒ same version.
public struct ContentVersion: Codable, Equatable, Sendable {
    public struct File: Codable, Equatable, Sendable {
        public var name: String
        public var hash: String

        public init(name: String, hash: String) {
            self.name = name
            self.hash = hash
        }
    }

    public var files: [File]
    public var combinedHash: String

    public init(files: [(name: String, data: Data)]) {
        let hashed = files
            .map { File(name: $0.name, hash: ContentHash.hex($0.data)) }
            .sorted { $0.name < $1.name }
        self.files = hashed
        let manifest = hashed.map { "\($0.name):\($0.hash)" }.joined(separator: "\n")
        self.combinedHash = ContentHash.hex(Data(manifest.utf8))
    }

    /// The short prefix shown in UI ("Activate a1b2c3d").
    public var shortHash: String { String(combinedHash.prefix(7)) }
}

public enum ContentHash {
    public static func hex(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
}
