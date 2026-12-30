import Foundation

/// The app's one number-formatting convention. Whole values render with
/// no decimal ("135"), fractional values with a fixed precision ("2.5") —
/// previously re-implemented in ten places (five views, the target
/// engine, the weight types, three drafts) with room to drift.
public enum Format {
    public static func compact(_ value: Double, decimals: Int = 1) -> String {
        let scale = pow(10, Double(decimals))
        let rounded = (value * scale).rounded() / scale
        return rounded.truncatingRemainder(dividingBy: 1) == 0
            ? String(format: "%.0f", rounded == 0 ? 0 : rounded)
            : String(format: "%.\(decimals)f", value)
    }

    /// A weight as it is on the plate or the stack: "102.5", and "61.25"
    /// where 1.25 plates make it. A converted one has one decimal: "61.2".
    public static func weight(_ value: Double) -> String {
        let quarters = (value * 4).rounded()
        guard abs(value * 4 - quarters) < 0.001, Int(quarters) % 2 != 0 else { return compact(value) }
        return String(format: "%.2f", value)
    }

    /// "+3" / "-3" / "+0" — always signed, rounded to a whole number.
    public static func signedInt(_ value: Double) -> String {
        let rounded = Int(value.rounded())
        return rounded >= 0 ? "+\(rounded)" : "\(rounded)"
    }
}
