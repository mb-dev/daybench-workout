import Foundation
import SwiftData
import WorkoutCore

@Model
public final class SessionTargetSnapshot {
    public static let relativeExternalLoadFieldID = "relative-external-load"
    @Attribute(.unique) public var id: String
    public var sessionID: String
    public var plannedItemID: String
    public var exerciseID: String
    public var loadValue: Double?
    public var effortValue: Double?
    public var loadFieldID: String?
    public var loadUnitRawValue: String
    public var loadUnitLabel: String
    public var effortUnitLabel: String
    public var sourceRawValue: String
    public var calculationVersion: Int
    public var isBackfilled: Bool

    public init(
        sessionID: String,
        plannedItemID: String,
        exerciseID: String,
        loadValue: Double?,
        effortValue: Double?,
        loadFieldID: String?,
        loadUnit: WeightUnit,
        effortUnitLabel: String,
        source: SlotTargetSource,
        calculationVersion: Int = 1,
        isBackfilled: Bool = false
    ) {
        self.id = "\(sessionID)|\(plannedItemID)"
        self.sessionID = sessionID
        self.plannedItemID = plannedItemID
        self.exerciseID = exerciseID
        self.loadValue = loadValue
        self.effortValue = effortValue
        self.loadFieldID = loadFieldID
        self.loadUnitRawValue = loadUnit.rawValue
        self.loadUnitLabel = loadUnit.rawValue
        self.effortUnitLabel = effortUnitLabel
        self.sourceRawValue = source.storageValue
        self.calculationVersion = calculationVersion
        self.isBackfilled = isBackfilled
    }
}

private extension SlotTargetSource {
    var storageValue: String {
        switch self {
        case .doubleProgression: "doubleProgression"
        case .lastSame: "lastSame"
        case .bestPattern: "bestPattern"
        case .coach: "coach"
        case .prescribed: "prescribed"
        case .empty: "empty"
        }
    }
}
