import Foundation
import Observation
import WorkoutCore

/// Owns the draft-versus-persisted lifecycle for one dated occurrence.
/// Views bind to it; persistence policy never lives in a SwiftUI event.
@MainActor
@Observable
public final class WorkoutOccurrenceConfigurationModel {
    public let date: Date
    public let baseline: SessionPlan
    public let regularRestSeconds: Int
    private let day: DayPlan?
    private let store: WorkoutOccurrenceOverrideStore

    public private(set) var plan: SessionPlan
    public private(set) var usesRegularRest: Bool
    public private(set) var hasSavedOccurrence: Bool

    public init(
        date: Date,
        baseline: SessionPlan,
        regularRestSeconds: Int,
        day: DayPlan? = nil,
        store: WorkoutOccurrenceOverrideStore
    ) {
        self.date = date
        self.baseline = baseline
        self.regularRestSeconds = regularRestSeconds
        self.day = day
        self.store = store
        let saved = store.occurrence(for: date) ?? WorkoutOccurrenceOverride()
        var selectionsOnly = saved
        selectionsOnly.regularRestSeconds = nil
        self.plan = baseline.applying(selectionsOnly)
        self.usesRegularRest = saved.regularRestSeconds != nil
        self.hasSavedOccurrence = !saved.isEmpty
    }

    public var pendingOccurrence: WorkoutOccurrenceOverride {
        var occurrence = WorkoutOccurrenceOverride(capturing: plan, against: baseline)
        occurrence.regularRestSeconds = usesRegularRest ? regularRestSeconds : nil
        return occurrence
    }

    public var resolvedPlan: SessionPlan {
        baseline.applying(pendingOccurrence)
    }

    public func updatePlan(_ plan: SessionPlan) {
        self.plan = plan
        save()
    }

    public func selectExercise(_ exerciseID: String, forSlot slotID: String) {
        plan = plan.selecting(exerciseID: exerciseID, forSlot: slotID, day: day)
        save()
    }

    /// Plans the date at `gym`: the program's own picks, moved where the
    /// gym cannot do them. The usual gym is the program as it is.
    public func selectGym(_ gym: Gym, isUsual: Bool) {
        if isUsual {
            plan = baseline
        } else {
            plan = baseline.adapted(to: gym, day: day)
        }
        save()
    }

    public func setUsesRegularRest(_ enabled: Bool) {
        usesRegularRest = enabled
        save()
    }

    public func save() {
        let occurrence = pendingOccurrence
        store.save(occurrence, for: date)
        hasSavedOccurrence = !occurrence.isEmpty
    }

    public func remove() {
        store.clear(for: date)
        plan = baseline
        usesRegularRest = false
        hasSavedOccurrence = false
    }
}
