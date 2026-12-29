import Foundation

public extension String {
    /// The app-wide stable-identifier convention: lowercased, split on
    /// anything non-alphanumeric, joined with "-". Every derived ID in
    /// the catalog (pattern IDs, tempo step IDs, exercise IDs) comes
    /// from this one function — an ID derived anywhere else risks two
    /// spellings of the same identity.
    var slug: String {
        lowercased()
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
            .joined(separator: "-")
    }
}
