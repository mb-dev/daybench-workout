import Foundation

public struct ExerciseEvidence: Hashable, Sendable {
    public var usefulnessScore: Int
    public var functionalArea: String
    public var programRole: String
    public var stationID: String
    public var sourceRefs: [String]
    public var trackingRule: String

    public init(
        usefulnessScore: Int,
        functionalArea: String,
        programRole: String,
        stationID: String,
        sourceRefs: [String],
        trackingRule: String
    ) {
        self.usefulnessScore = usefulnessScore
        self.functionalArea = functionalArea
        self.programRole = programRole
        self.stationID = stationID
        self.sourceRefs = sourceRefs
        self.trackingRule = trackingRule
    }

    public static func placeholder(pattern: String, stationID: String = "varies") -> ExerciseEvidence {
        ExerciseEvidence(
            usefulnessScore: 3,
            functionalArea: pattern.isEmpty ? "Supplemental" : pattern,
            programRole: "Unspecified",
            stationID: stationID,
            sourceRefs: [],
            trackingRule: "Compare exact exercise history."
        )
    }

    public var scoreText: String {
        "\(usefulnessScore)/5"
    }

    public var sourceText: String {
        sourceRefs.joined(separator: "; ")
    }
}
