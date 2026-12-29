/// Round display is storage display: persisted rounds are 1-based and
/// match the plan's numbered rounds.
enum RoundDisplay {
    static func position(forWorkRound workRound: Int) -> Int {
        workRound
    }

    static func workRoundTitle(_ workRound: Int, isFinal: Bool) -> String {
        let title = "Round \(position(forWorkRound: workRound))"
        return isFinal ? "\(title) · final" : title
    }

    static func setHistoryTag(roundNumber: Int) -> String {
        "Round \(position(forWorkRound: roundNumber))"
    }
}
