import Foundation

/// THE exercise registry — every exercise the plan knows, one lookup
/// seam. Logged history is deliberately NOT gated on this: sessions
/// snapshot names/patterns at log time, so a removed exercise still
/// renders in history; `exercise(id:fallbackName:...)` covers that case
/// with an honest placeholder instead of a four-way fallback chain.
public enum Catalog {
    /// The live content snapshot's catalog — an activated file version
    /// is what every lookup resolves against. Name-sorted for stable
    /// display order (the snapshot guarantees it).
    public static var exercises: [Exercise] {
        ContentRegistry.shared.snapshot.exercises
    }

    /// One human-visible option per exercise name. Multiple installed
    /// programs may carry their own IDs for the same movement; a picker
    /// should not render those implementation details as duplicate rows.
    /// Preserve the currently selected ID when it belongs to a collision;
    /// otherwise prefer the primary catalog's unprefixed identity.
    public static func exerciseSelectionOptions(
        policy: ExerciseSelectionPolicy,
        preferredID: String? = nil,
        allowedIDs: Set<String>? = nil
    ) -> [Exercise] {
        let policyEligible: [Exercise]
        let referenceExerciseID: String?
        switch policy {
        case .allCatalog:
            policyEligible = exercises
            referenceExerciseID = preferredID
        case .swapPool(let ids):
            let allowed = Set(ids)
            policyEligible = exercises.filter { allowed.contains($0.id) }
            referenceExerciseID = preferredID
        case .compatibleCorrections(let sourceExerciseID):
            guard let source = exercise(id: sourceExerciseID) else { return [] }
            policyEligible = exercises.filter {
                ExerciseReplacementCompatibility.canCorrectHistory(from: source, to: $0)
            }
            referenceExerciseID = sourceExerciseID
        }
        let eligible = allowedIDs.map { allowed in
            policyEligible.filter { allowed.contains($0.id) }
        } ?? policyEligible
        let referencePatternID = referenceExerciseID.flatMap { exercise(id: $0)?.patternID }
        let grouped = Dictionary(grouping: eligible) {
            $0.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        }
        return grouped.values.compactMap { matches in
            if let preferredID, let preferred = matches.first(where: { $0.id == preferredID }) {
                return preferred
            }
            return matches.min { lhs, rhs in
                let lhsIsProgramScoped = lhs.id.hasPrefix("bb-")
                let rhsIsProgramScoped = rhs.id.hasPrefix("bb-")
                if lhsIsProgramScoped != rhsIsProgramScoped { return !lhsIsProgramScoped }
                return lhs.id < rhs.id
            }
        }.sorted { lhs, rhs in
            let lhsRank = selectionRank(
                for: lhs,
                preferredID: preferredID,
                referencePatternID: referencePatternID
            )
            let rhsRank = selectionRank(
                for: rhs,
                preferredID: preferredID,
                referencePatternID: referencePatternID
            )
            if lhsRank != rhsRank { return lhsRank < rhsRank }
            return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
        }
    }

    private static func selectionRank(
        for exercise: Exercise,
        preferredID: String?,
        referencePatternID: String?
    ) -> Int {
        if exercise.id == preferredID { return 0 }
        if exercise.patternID == referencePatternID { return 1 }
        return 2
    }

    /// The relative-strength continuum's membership — the single source
    /// `LoggedSetScoring` consults.
    public static var bodyweightPlusLoadExerciseIDs: Set<String> {
        Set(exercises.filter(\.movesBodyweight).map(\.id))
    }

    /// The exercises marked as test-week benchmarks, in their own order.
    public static var benchmarks: [(exercise: Exercise, label: String)] {
        exercises.compactMap { exercise in exercise.benchmark.map { (exercise, $0) } }
            .sorted { $0.1.order < $1.1.order }
            .map { ($0.0, $0.1.label) }
    }

    public static func exercise(id: String) -> Exercise? {
        ContentRegistry.shared.snapshot.exercisesByID[id]
    }

    /// Resolve with a placeholder for IDs the catalog no longer knows —
    /// a renamed/removed exercise keeps rendering from its logged
    /// snapshot fields rather than failing the screen.
    public static func exercise(
        id: String,
        fallbackName: String,
        fallbackPattern: String,
        fallbackLogsAsSet: Bool
    ) -> Exercise {
        if let known = exercise(id: id) { return known }
        let name = fallbackName.isEmpty ? id : fallbackName
        return Exercise(
            id: id,
            name: name,
            pattern: fallbackPattern.isEmpty ? (fallbackLogsAsSet ? WorkoutCategory.strength.rawValue : WorkoutCategory.mobility.rawValue) : fallbackPattern,
            category: fallbackLogsAsSet ? .strength : .mobility,
            load: fallbackLogsAsSet ? [.total()] : [],
            // An empty tempo marks a non-set-logging placeholder without
            // inventing phases for it.
            tempo: fallbackLogsAsSet ? nil : ExerciseTempo(steps: [], repetitions: 1)
        )
    }
}
