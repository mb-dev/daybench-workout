import Foundation

public extension Array {
    /// Bounds-safe subscript — `nil` instead of a crash for an index a
    /// concurrent mutation (a session reset mid-render) may have
    /// invalidated.
    subscript(safe index: Int) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}

public extension Collection where Element == Double {
    /// `nil` for an empty collection — an honest absence, never a 0 that
    /// reads as a real measurement.
    var average: Double? {
        isEmpty ? nil : reduce(0, +) / Double(count)
    }
}

public extension Collection where Element: BinaryInteger {
    var average: Double? {
        isEmpty ? nil : Double(reduce(0, +)) / Double(count)
    }
}
