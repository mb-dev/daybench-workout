import Foundation
import WorkoutCore

/// Decoded session plans, keyed by the stored bytes they came from.
///
/// Every reading of the log asks each session for its plan, and a stored
/// plan never changes meaning: the same bytes always decode to the same
/// plan. Keeping the result turns hundreds of JSON decodes per screen
/// redraw into dictionary lookups. The system may empty the cache under
/// memory pressure; it refills on demand.
final class DecodedPlanCache: @unchecked Sendable {
    static let shared = DecodedPlanCache()

    private final class Box {
        let plan: SessionPlan
        init(_ plan: SessionPlan) { self.plan = plan }
    }

    private let cache = NSCache<NSData, Box>()

    func plan(for data: Data) -> SessionPlan? {
        cache.object(forKey: data as NSData)?.plan
    }

    func store(_ plan: SessionPlan, for data: Data) {
        cache.setObject(Box(plan), forKey: data as NSData)
    }
}
