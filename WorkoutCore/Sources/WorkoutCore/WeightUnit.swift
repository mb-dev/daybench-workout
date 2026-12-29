import Foundation

public enum WeightUnit: String, Codable, CaseIterable, Sendable {
    case kg, lbs

    public static var current: WeightUnit {
        AthleteStore.shared.observe()
        // The athlete file's unit, where there is one.
        if let chosen = AppGroup.defaults.string(forKey: UserDefaultsAthleteBacking.unitsKey),
           let unit = WeightUnit(rawValue: chosen) {
            return unit
        }
        if Locale.current.measurementSystem == .metric {
            return .kg
        }
        // UK uses metric in gyms, but .us always means lbs
        return Locale.current.measurementSystem == .us ? .lbs : .kg
    }

    public var label: String {
        switch self {
        case .kg:  "kg"
        case .lbs: "lb"
        }
    }

    /// The unit beside a weight of `exercise`: "lb each" where the number is
    /// one of the two dumbbells held.
    public func label(for exercise: Exercise?) -> String {
        exercise?.logsOneOfTwoDumbbells == true ? "\(label) each" : label
    }

    /// Convert a stored kg value to display value in this unit.
    public func fromKg(_ kg: Double) -> Double {
        switch self {
        case .kg:  kg
        case .lbs: kg * 2.20462
        }
    }

    /// Convert a user-entered value (in this unit) back to kg for storage.
    public func toKg(_ value: Double) -> Double {
        switch self {
        case .kg:  value
        case .lbs: value / 2.20462
        }
    }

    public func format(_ kg: Double, decimals: Int = 1) -> String {
        "\(Format.compact(fromKg(kg), decimals: decimals)) \(label)"
    }

    public static func localizedAuthoredText(_ text: String, displayUnit: WeightUnit = .current) -> String {
        let pattern = #"(?<![A-Za-z])(\d+(?:\.\d+)?)(?:\s*([-–])\s*(\d+(?:\.\d+)?))?\s*(kg|lb|lbs)\b"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else {
            return text
        }
        let nsText = text as NSString
        let matches = regex.matches(in: text, range: NSRange(location: 0, length: nsText.length))
        guard !matches.isEmpty else { return text }

        var localized = text
        for match in matches.reversed() {
            guard let sourceValue = Double(nsText.substring(with: match.range(at: 1))),
                  let sourceUnit = WeightUnit(authoredToken: nsText.substring(with: match.range(at: 4))),
                  sourceUnit != displayUnit else { continue }
            let sourceDisplay = localizedValue(sourceValue, from: sourceUnit, to: displayUnit)
            let replacement: String
            if match.range(at: 3).location != NSNotFound,
               let secondValue = Double(nsText.substring(with: match.range(at: 3))) {
                let separator = nsText.substring(with: match.range(at: 2))
                let secondDisplay = localizedValue(secondValue, from: sourceUnit, to: displayUnit)
                replacement = "\(sourceDisplay)\(separator)\(secondDisplay) \(displayUnit.label)"
            } else {
                replacement = "\(sourceDisplay) \(displayUnit.label)"
            }
            if let range = Range(match.range, in: localized) {
                localized.replaceSubrange(range, with: replacement)
            }
        }
        return localized
    }

    private init?(authoredToken: String) {
        switch authoredToken.lowercased() {
        case "kg":
            self = .kg
        case "lb", "lbs":
            self = .lbs
        default:
            return nil
        }
    }

    private static func localizedValue(_ value: Double, from sourceUnit: WeightUnit, to displayUnit: WeightUnit) -> String {
        let converted = displayUnit.fromKg(sourceUnit.toKg(value))
        let decimals = displayUnit == .lbs ? 0 : 1
        return Format.compact(converted, decimals: decimals)
    }
}
