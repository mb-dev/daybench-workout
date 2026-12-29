import Foundation

/// Where a live heart-rate sample sits against a prescribed band — the
/// ONE judgment the timed row, the Live Activity, and the session
/// engine all read. Raw values match the Live Activity contract's wire
/// encoding, which predates this type.
public enum HeartRateZoneState: String, Codable, Sendable {
    case below, inZone, above
}

public enum HeartRateZone {
    /// `nil` when there's no live sample or no prescribed range to judge
    /// against — plain absence, never a default "in zone".
    public static func judge(bpm: Double?, range: ClosedRange<Int>?) -> HeartRateZoneState? {
        guard let bpm, let range else { return nil }
        let rounded = Int(bpm.rounded())
        if rounded < range.lowerBound { return .below }
        if rounded > range.upperBound { return .above }
        return .inZone
    }
}
