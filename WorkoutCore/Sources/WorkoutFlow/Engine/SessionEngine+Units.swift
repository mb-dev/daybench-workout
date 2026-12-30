import Foundation
import WorkoutCore

/// A workout keeps its weights when the unit in use changes: every number
/// already entered is converted, never read again in the other unit. Sets
/// already logged carry their own unit and are not touched.
extension SessionEngine {

    /// Brings the running workout into the unit in use.
    func followUnit() {
        guard let current = state, current.loadUnit != .current else { return }
        if var undo = skipUndo {
            undo.before = inUnitInUse(undo.before)
            undo.after = inUnitInUse(undo.after)
            skipUndo = undo
        }
        if var undo = removalUndo, let old = current.loadUnit,
           let item = current.plan.items.first(where: { $0.id == undo.itemID }) {
            undo.entry.loads = converted(undo.entry.loads, of: item, from: old)
            removalUndo = undo
        }
        state = inUnitInUse(current)
        persistActiveState()
    }

    /// A number typed for a set keeps its exact weight. Where it was only
    /// filled in for the later sets, they get the nearest weight that can
    /// be loaded.
    func inUnitInUse(_ saved: SessionState) -> SessionState {
        var state = saved
        state.loadUnit = .current
        // A state from an older build is in the unit the app started with.
        guard let old = saved.loadUnit, old != .current else { return state }
        var earlier: [String: [EntryState]] = [:]
        for item in saved.plan.items {
            guard let entry = saved.entries[item.id] else { continue }
            var loads = converted(entry.loads, of: item, from: old)
            if let slot = item.slotID, item.role == .work {
                if entry.status == .pending {
                    for (id, value) in entry.loads where earlier[slot, default: []].contains(where: { source in
                        source.loads[id].map { isFilledIn(value, from: $0, field: id, of: item, unit: old) } ?? false
                    }) {
                        loads[id] = loads[id].map {
                            targets.loadable($0, field: id, for: item, exercise: exercise(for: item), unit: .current)
                        }
                    }
                }
                earlier[slot, default: []].append(entry)
            }
            state.entries[item.id]?.loads = loads
        }
        return state
    }

    /// Whether a later set's weight came from an earlier set: the same
    /// number, or after a change of the unit the nearest one that can be
    /// loaded.
    func isFilledIn(_ value: Double, from source: Double, field: String, of item: PlannedItem, unit: WeightUnit) -> Bool {
        if value == source { return true }
        // Only a converted number is this uneven: 100 lb is 45.359 kg.
        guard abs(source * 4 - (source * 4).rounded()) > 0.001 else { return false }
        return value == targets.loadable(source, field: field, for: item, exercise: exercise(for: item), unit: unit)
    }

    private func converted(_ loads: [String: Double], of item: PlannedItem, from old: WeightUnit) -> [String: Double] {
        let exercise = exercise(for: item)
        let fields = targets.loadFields(for: item, exercise: exercise)
            + (exercise?.progressionOptions.compactMap(\.load) ?? [])
        return loads.reduce(into: [:]) { result, load in
            let named = fields.first { $0.id == load.key }?.namedUnit
            result[load.key] = named == nil
                ? LoggedWeight(value: load.value, unit: old).value(in: .current)
                : load.value
        }
    }
}
