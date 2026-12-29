import Foundation

/// The version of one definition file (a program or an exercise pack):
/// dotted non-negative integers, "1", "1.1", "2.0.3". Compared numerically
/// one component at a time, so "1.10" is newer than "1.9" and a missing
/// component is zero ("1" equals "1.0"). A file that carries no `version`
/// is version "1".
///
/// This is the author's counter for "a newer edition of this file exists".
/// It is separate from `ContentVersion`, which hashes bytes: two editions
/// can never share a hash, but only a higher `DefinitionVersion` is allowed
/// to replace one that is already active.
public struct DefinitionVersion: Hashable, Comparable, Sendable, CustomStringConvertible {
    /// The version of a file that does not declare one.
    public static let initial = DefinitionVersion(components: [1])

    /// Trailing zeros trimmed, never empty — the form equality and order use.
    private let components: [Int]
    public let description: String

    public init?(_ text: String) {
        let parts = text.split(separator: ".", omittingEmptySubsequences: false)
        let numbers = parts.compactMap { part -> Int? in
            guard !part.isEmpty, part.allSatisfy(\.isASCII), part.allSatisfy(\.isNumber) else { return nil }
            return Int(part)
        }
        guard !parts.isEmpty, numbers.count == parts.count else { return nil }
        self.init(components: numbers, description: text)
    }

    private init(components: [Int], description: String? = nil) {
        var trimmed = components
        while trimmed.count > 1, trimmed.last == 0 { trimmed.removeLast() }
        self.components = trimmed
        self.description = description ?? components.map(String.init).joined(separator: ".")
    }

    /// A file's declared `version`, or `initial` when it declares none. A
    /// malformed one fails the import like any other bad value.
    public static func declared(_ text: String?, context: String) throws -> DefinitionVersion {
        guard let text else { return .initial }
        guard let version = DefinitionVersion(text) else {
            throw ContentValidationError.unknownValue(
                field: "version",
                value: text,
                context: "\(context): dotted numbers such as \"1.1\" expected"
            )
        }
        return version
    }

    public static func == (lhs: DefinitionVersion, rhs: DefinitionVersion) -> Bool {
        lhs.components == rhs.components
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(components)
    }

    public static func < (lhs: DefinitionVersion, rhs: DefinitionVersion) -> Bool {
        for index in 0..<max(lhs.components.count, rhs.components.count) {
            let left = index < lhs.components.count ? lhs.components[index] : 0
            let right = index < rhs.components.count ? rhs.components[index] : 0
            if left != right { return left < right }
        }
        return false
    }
}

/// Who a definition file is, read without decoding the rest of it: the
/// identity layers of content use to decide which copy of a definition is
/// newer. Only programs and exercise packs are versioned; any other kind
/// of file is not a definition in this sense.
public struct DefinitionHeader: Equatable, Sendable {
    public enum Kind: String, Sendable {
        case program
        case pack = "exercise-pack"
    }

    public let kind: Kind
    public let id: String
    public let version: DefinitionVersion

    private struct Probe: Decodable {
        var kind: String
        var id: String
        var version: String?
    }

    /// `nil` when the bytes are not a versioned definition (not JSON, or a
    /// machine collection, or something else). A versioned file whose
    /// `version` is malformed throws.
    public init?(data: Data, fileName: String = "file") throws {
        guard let probe = try? JSONDecoder().decode(Probe.self, from: data),
              let kind = Kind(rawValue: probe.kind) else { return nil }
        self.kind = kind
        self.id = probe.id
        self.version = try DefinitionVersion.declared(probe.version, context: "\(fileName) (\(probe.id))")
    }

    /// The key a definition is replaced by: kind plus id.
    public var key: String { "\(kind.rawValue)/\(id)" }
}
