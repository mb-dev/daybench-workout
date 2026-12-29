import Foundation
import WorkoutCore

extension CoachContext {
    /// The date and the plan on screen, and in a running session the current
    /// exercises with what was logged for them.
    @MainActor
    public static func current(engine: SessionEngine, today plan: SessionPlan?) -> CoachContext {
        let running = engine.activeSessionRowID != nil
        let plan = running ? engine.plan : plan
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        var context = CoachContext(
            date: formatter.string(from: engine.clock.now()),
            dayID: plan?.dayID,
            dayName: plan.map { oneLine($0.dayTitle) },
            workoutID: plan?.workoutID
        )
        guard running else { return context }

        // The rows hold a set as soon as it is logged; the logbook only gets
        // a round's sets once the round is over.
        let rows: [ExerciseRowModel] = engine.rows.compactMap { row in
            if case .exercise(let model) = row { model } else { nil }
        }
        let logged = rows.filter { $0.isConfirmed && !values($0).isEmpty }
        var current = rows.filter { $0.placement == .current }
        if current.isEmpty, let last = logged.last { current = [last] }
        var names: [String] = []
        for row in current where !names.contains(row.title) {
            names.append(row.title)
        }
        guard !names.isEmpty else { return context }
        context.exercise = oneLine(names.joined(separator: ", "))
        context.sets = logged.filter { names.contains($0.title) }.suffix(30)
            .map { oneLine("\($0.title): \(values($0))") }
        return context
    }

    private static func values(_ row: ExerciseRowModel) -> String {
        row.pills.filter { !$0.isPlaceholder && !$0.value.contains("—") }
            .map { "\($0.value) \($0.label)" }
            .joined(separator: ", ")
    }

    private static func oneLine(_ text: String) -> String {
        text.components(separatedBy: .newlines).joined(separator: " ")
    }
}
