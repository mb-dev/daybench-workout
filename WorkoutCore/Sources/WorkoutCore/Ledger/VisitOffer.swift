import Foundation

/// Why the visit-order rule offers the day it does, in the terms an
/// athlete would use. Derived from what was PERFORMED this week.
public enum VisitOfferReason: Sendable, Equatable {
    /// Nothing in the visit order has been performed this week.
    case firstVisit
    /// A bonus day was done first (by hand); the priority day is still open.
    case priorityStillOpen
    /// Priority is done and several bonus days remain: the offered one
    /// has gone longest without a session.
    case longestSinceLastDone
    /// Priority is done and exactly one bonus day remains.
    case otherBonus
    /// Priority and every bonus day are done: the cycle starts over.
    case cycleComplete
    /// The program plans a different session for this date, standing in
    /// for the named day. A plan, not a record: nothing is done until it
    /// is logged.
    case plannedSubstitute(replacing: String)
    /// The coach wrote a workout for this date.
    case coach

    /// Plain words for the offer chip.
    public var label: String {
        switch self {
        case .firstVisit: return "First visit this week"
        case .priorityStillOpen: return "Priority still open"
        case .longestSinceLastDone: return "Longest since last done"
        case .otherBonus: return "Other bonus"
        case .cycleComplete: return "Fourth visit"
        case .plannedSubstitute: return "Planned substitute"
        case .coach: return "From your coach"
        }
    }
}

/// One selectable session of a visit order.
public struct VisitChoice: Sendable, Equatable, Identifiable {
    public var dayID: String
    public var isPriority: Bool
    /// The rule's default pick.
    public var isOffered: Bool
    /// Performed (a logged session earned an exposure) this week.
    public var isDoneThisWeek: Bool

    public var id: String { dayID }
}

/// The visit-order rule's offer for one visit plus every session the
/// athlete may pick instead. The offer is a default, never a lock.
public struct VisitOffer: Sendable, Equatable {
    public var offeredDayID: String
    public var reason: VisitOfferReason
    /// Priority first, then the bonus days in config order.
    public var choices: [VisitChoice]
}

extension VisitOrder {
    /// The offer, its reason, and the pick list for a visit at `asOf`.
    /// Same inputs and selection rule as `nextDayID`.
    public func offer(
        performedThisWeek: [PerformedSession],
        ledger: ExposureLedger,
        asOf: Date,
        priorityCoveredElsewhere: Bool = false
    ) -> VisitOffer {
        let offeredID = nextDayID(
            performedThisWeek: performedThisWeek, ledger: ledger, asOf: asOf,
            priorityCoveredElsewhere: priorityCoveredElsewhere
        )
        let ids = [priorityDayID] + bonusDayIDs
        var done = Set(performedThisWeek.map(\.countsAsDayID)).intersection(ids)
        if priorityCoveredElsewhere { done.insert(priorityDayID) }

        let reason: VisitOfferReason
        if done.isEmpty {
            reason = .firstVisit
        } else if !done.contains(priorityDayID) {
            reason = .priorityStillOpen
        } else {
            switch bonusDayIDs.filter({ !done.contains($0) }).count {
            case 0: reason = .cycleComplete
            case 1: reason = .otherBonus
            default: reason = .longestSinceLastDone
            }
        }
        return VisitOffer(
            offeredDayID: offeredID,
            reason: reason,
            choices: ids.map {
                VisitChoice(dayID: $0, isPriority: $0 == priorityDayID, isOffered: $0 == offeredID, isDoneThisWeek: done.contains($0))
            }
        )
    }

    /// Convenience: derives this week's performed sessions from the ledger.
    public func offer(
        ledger: ExposureLedger,
        asOf: Date,
        programID: String? = nil,
        isStrength: (SessionPlan) -> Bool
    ) -> VisitOffer {
        offer(
            performedThisWeek: ledger.performedSessions(inWeekOf: asOf, programID: programID, where: isStrength),
            ledger: ledger,
            asOf: asOf,
            priorityCoveredElsewhere: ledger.hasStrengthVisit(inWeekOf: asOf, outside: programID, where: isStrength)
        )
    }
}

extension VisitOffer {
    /// The offer on a date the program plans a substitute for. An override
    /// is the plan for that date, so it is the only choice: there is
    /// nothing to pick between. It is done once a session of that very day
    /// was logged this week.
    public static func substituting(
        dayID: String,
        replacing replacedDayID: String,
        performedThisWeek: [PerformedSession]
    ) -> VisitOffer {
        VisitOffer(
            offeredDayID: dayID,
            reason: .plannedSubstitute(replacing: replacedDayID),
            choices: [
                VisitChoice(
                    dayID: dayID,
                    isPriority: false,
                    isOffered: true,
                    isDoneThisWeek: performedThisWeek.contains { $0.dayID == dayID }
                ),
            ]
        )
    }

    /// The offer on a date with a coach workout: that workout alone.
    public static func coach(dayID: String, performedThisWeek: [PerformedSession]) -> VisitOffer {
        VisitOffer(
            offeredDayID: dayID,
            reason: .coach,
            choices: [
                VisitChoice(
                    dayID: dayID,
                    isPriority: false,
                    isOffered: true,
                    isDoneThisWeek: performedThisWeek.contains { $0.dayID == dayID }
                ),
            ]
        )
    }
}
