import Foundation

/// What `validate-program --workout` tells the coach about a workout that
/// passes validation: things worth a second look, and the session as the
/// athlete would see it.
public enum CoachWorkoutReview {
    /// The planner's session size limit (rule 21).
    public static let workingSetLimit = 15

    /// The last weight logged for one move in one load field.
    public struct LastLoad: Equatable, Sendable {
        public var value: Double
        public var unit: WeightUnit

        public init(value: Double, unit: WeightUnit) {
            self.value = value
            self.unit = unit
        }
    }

    /// `lastLogged` is keyed by move ID, then load field ID. `others` are
    /// the coach's other workout files.
    public static func warnings(
        for workout: CoachWorkout,
        plan: SessionPlan,
        lastLogged: [String: [String: LastLoad]] = [:],
        others: [CoachWorkout] = [],
        gym: Gym = .standard,
        lookup: (String) -> Exercise? = { Catalog.exercise(id: $0) }
    ) -> [String] {
        var warnings: [String] = []
        let sets = plan.items.filter { $0.role == .work && $0.prescription.isLoggedEffortShaped }.count
        if sets > workingSetLimit {
            warnings.append("\(sets) working sets; the limit is \(workingSetLimit).")
        }
        var seen = Set<String>()
        for item in plan.items {
            guard let load = item.prescribedLoad, let fieldID = load.loadFieldID,
                  let exerciseID = item.exerciseID, let move = lookup(exerciseID),
                  seen.insert("\(exerciseID)|\(fieldID)|\(load.value)|\(load.unit.rawValue)").inserted
            else { continue }
            let text = "\(move.name) \(Format.compact(load.value)) \(load.unit.label)"
            if let last = lastLogged[exerciseID]?[fieldID], last.value > 0 {
                let now = load.unit.toKg(load.value)
                let before = last.unit.toKg(last.value)
                // Less assistance is the heavier set.
                let harder = fieldID == LoggedSetField.assistanceLoadID
                    ? (before - now) / before
                    : (now - before) / before
                if harder > 0.1001 {
                    warnings.append("\(text) is more than 10% harder than the last logged \(Format.compact(last.value)) \(last.unit.label).")
                }
            }
            if let options = gym.loadOptions(for: move, fieldID: fieldID, unit: load.unit),
               !options.contains(where: { abs($0 - load.value) < 0.01 }) {
                warnings.append("\(text): the gym's equipment cannot make that weight.")
            }
        }
        for other in others where other.date == workout.date && other.id != workout.id {
            warnings.append("\(other.id) is already on \(workout.date); the phone takes only one per date.")
        }
        return warnings
    }

    /// The session as text, round by round.
    public static func rendering(
        of plan: SessionPlan,
        date: String,
        lookup: (String) -> Exercise? = { Catalog.exercise(id: $0) }
    ) -> String {
        var lines = ["\(plan.dayName) · \(date)"]
        if let gymID = plan.gymID { lines.append("Gym: \(gymID)") }
        if let place = plan.place { lines.append("Place: \(place)") }
        if let why = plan.why { lines.append("Why: \(why)") }
        if let replaced = plan.standsInForDayName { lines.append("Counts as: \(replaced)") }
        if let note = plan.coachNotes?.day { lines.append("Week plan note: \(note)") }
        lines += (plan.coachNotices ?? []).map { "Note: \($0)" }
        var round = 0
        for item in plan.items {
            if item.role == .work, item.round > 0, item.round != round {
                round = item.round
                lines.append("")
                lines.append(plan.roundPosition(ofRound: round).label)
            } else if item.role == .work, item.round == 0 {
                lines.append("")
            }
            if case .rest(let seconds) = item.prescription {
                lines.append("  Rest \(seconds)s")
                continue
            }
            let move = item.exerciseID.flatMap(lookup)
            var line = "  " + (item.role == .restStretch ? "Between: " : "") + (move?.name ?? item.exerciseName ?? "?")
            if case .effort(let reps, _) = item.prescription {
                line += " · \(RangeText.text(reps)) \(move?.effortUnit.displaySuffix ?? "reps")"
            }
            if case .restPause(_, let total, _) = item.prescription { line += " · rest-pause total \(RangeText.text(total))" }
            if let seconds = move?.durationSeconds, item.prescription == .timed { line += " · \(seconds / 60) min \(seconds % 60)s" }
            if let load = item.prescribedLoad {
                line += " · \(load.field) \(Format.compact(load.value)) \(load.unit.label)"
            } else if item.role == .work, move?.load.isEmpty == false {
                line += " · weight from the log"
            }
            if let changed = item.coachChanged { line += "  [Coach · \(changed)]" }
            if let note = plan.coachNote(for: item) { line += "  (\(note))" }
            lines.append(line)
        }
        return lines.joined(separator: "\n")
    }
}
