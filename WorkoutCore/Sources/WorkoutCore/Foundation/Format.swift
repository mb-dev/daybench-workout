import Foundation

/// The app's one number-formatting convention. Whole values render with
/// no decimal ("135"), fractional values with a fixed precision ("2.5") —
/// previously re-implemented in ten places (five views, the target
/// engine, the weight types, three drafts) with room to drift.
public enum Format {
    public static func compact(_ value: Double, decimals: Int = 1) -> String {
        value.truncatingRemainder(dividingBy: 1) == 0
            ? String(format: "%.0f", value)
            : String(format: "%.\(decimals)f", value)
    }

    /// "+3" / "-3" / "+0" — always signed, rounded to a whole number.
    public static func signedInt(_ value: Double) -> String {
        let rounded = Int(value.rounded())
        return rounded >= 0 ? "+\(rounded)" : "\(rounded)"
    }
}
