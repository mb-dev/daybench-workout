import Foundation

/// The recording contract that must survive correction of an already
/// logged fact. Active swaps may change load inputs because unconfirmed
/// entries are cleared; history corrections preserve their values, so
/// their load schemas must match exactly.
public enum ExerciseReplacementCompatibility {
    public static func canCorrectHistory(from source: Exercise, to replacement: Exercise) -> Bool {
        source.effortUnit == replacement.effortUnit
            && source.durationSeconds == nil
            && replacement.durationSeconds == nil
            && loadSignature(source) == loadSignature(replacement)
    }

    public static func canReplacePlannedItem(
        _ item: PlannedItem,
        from source: Exercise?,
        to replacement: Exercise,
        hasAuthoredScheme: Bool
    ) -> Bool {
        if replacement.durationSeconds != nil { return item.prescription == .timed }
        if item.prescription == .timed { return false }
        guard let source else { return hasAuthoredScheme }
        return source.effortUnit == replacement.effortUnit || hasAuthoredScheme
    }

    private struct LoadFieldSignature: Equatable {
        var id: String
        var contributesToTotalLoad: Bool
    }

    private static func loadSignature(_ exercise: Exercise) -> [LoadFieldSignature] {
        exercise.load.map {
            LoadFieldSignature(id: $0.id, contributesToTotalLoad: $0.contributesToTotalLoad)
        }
    }
}

public enum ExerciseSelectionPolicy: Sendable, Equatable {
    case swapPool([String])
    case compatibleCorrections(sourceExerciseID: String)
    case allCatalog
}
