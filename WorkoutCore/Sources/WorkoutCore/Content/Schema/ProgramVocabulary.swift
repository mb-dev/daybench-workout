import Foundation

/// The closed sets of values a program file may use, taken from the same
/// types and packs the importer checks against. `scripts/program-schema`
/// bakes these into the published JSON Schema; a test fails when the
/// committed schema no longer matches.
public enum ProgramVocabulary {
    public static func values(for set: ContentSet) -> [String: [String]] {
        [
            "exerciseId": set.exercises.map(\.id).sorted(),
            // A fixed `exercise` item runs on its own clock, so only timed
            // or tempo exercises qualify.
            "fixedExerciseId": set.exercises
                .filter { $0.durationSeconds != nil || $0.tempo != nil }
                .map(\.id).sorted(),
            "category": WorkoutCategory.allCases.map { $0.rawValue.lowercased() }.sorted(),
            "roundStyle": RoundStyle.allCases.map(\.rawValue).sorted(),
            "ordering": PlanOrdering.allCases.map(\.rawValue).sorted(),
            "betweenRoundsCadence": BetweenRoundsCadence.allCases.map(\.rawValue).sorted(),
            "grip": ExerciseGrip.allCases.map(\.rawValue).sorted(),
            "progressionGate": ProgressionGate.allCases.map(\.rawValue).sorted(),
        ]
    }

    public static func bundled() throws -> [String: [String]] {
        values(for: try ContentImporter.load(files: BundledContent.bundledFiles()))
    }
}
