import Foundation

/// The spoken "time left" marks for a hold or timed block, so the athlete
/// never has to look at the phone to know how much is left. Pure over
/// (seconds remaining, total seconds).
///
/// Marks, by seconds remaining: every 5 minutes above 5 minutes, every
/// 30 seconds from 5 minutes down, then 10, which opens the final count
/// (`finalCountSeconds`). A mark is skipped when it would land in the
/// first 10 seconds, where it would talk over the phase's own opening
/// announcement — so anything under 20 seconds keeps only its 3-2-1.
public enum TimeLeftCallout {
    /// Seconds a hold must have been running before its first mark.
    static let quietLeadSeconds = 10

    /// How many closing seconds are counted down: 10 for anything of 30
    /// seconds or more, 3 for the short phases of a rep tempo.
    public static func finalCountSeconds(total: Int) -> Int {
        total >= 30 ? 10 : 3
    }

    public static func text(remaining: Int, total: Int) -> String? {
        guard remaining > 0, total - remaining >= quietLeadSeconds else { return nil }
        switch remaining {
        case 10:
            return "10 seconds left"
        case 30:
            return "30 seconds left"
        case let seconds where seconds <= 300 && seconds % 30 == 0,
             let seconds where seconds % 300 == 0:
            let minutes = seconds / 60 == 1 ? "1 minute" : "\(seconds / 60) minutes"
            return seconds % 60 == 0 ? "\(minutes) left" : "\(minutes) 30 left"
        default:
            return nil
        }
    }
}
