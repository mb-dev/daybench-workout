import Foundation
import Observation

/// A target the athlete typed in for one exercise ("225 lbs × 5 reps").
/// The app ships no strength-standard tables: the number comes from the
/// athlete, who may look their level up on an outside site first.
public struct ExerciseGoal: Codable, Equatable, Sendable, Identifiable {
    public enum Kind: String, Codable, Sendable {
        /// A weight for a number of reps or seconds.
        case load
        /// A pull-up or dip: `load` is weight added to bodyweight, negative
        /// for assistance, zero for plain bodyweight.
        case bodyweight
        /// Reps or seconds only.
        case effort

        public init(exercise: Exercise) {
            if exercise.load.contains(where: { $0.id == LoggedSetField.assistanceLoadID }) {
                self = .bodyweight
            } else if exercise.tracksWeight {
                self = .load
            } else {
                self = .effort
            }
        }
    }

    public var id: String { exerciseID }
    public var exerciseID: String
    public var kind: Kind
    public var load: Double
    public var unit: WeightUnit
    /// Reps, or seconds for a timed hold.
    public var effort: Int
    /// The athlete's own name for it, e.g. "Intermediate".
    public var level: String?
    public var setAt: Date

    public init(
        exerciseID: String,
        kind: Kind,
        load: Double = 0,
        unit: WeightUnit = .current,
        effort: Int,
        level: String? = nil,
        setAt: Date = .now
    ) {
        self.exerciseID = exerciseID
        self.kind = kind
        self.load = kind == .effort ? 0 : load
        self.unit = unit
        self.effort = effort
        self.level = level
        self.setAt = setAt
    }

    public func loadText(_ value: Double) -> String {
        switch kind {
        case .effort:
            return ""
        case .load:
            return value == 0 ? "bodyweight" : "\(Format.compact(value)) \(unit.label)"
        case .bodyweight:
            if value < 0 { return "assist \(Format.compact(-value)) \(unit.label)" }
            if value > 0 { return "+\(Format.compact(value)) \(unit.label)" }
            return "bodyweight"
        }
    }

    /// "225 lbs × 5 reps", "assist 30 lbs × 6 reps", "40 sec".
    public func targetText(effortLabel: String) -> String {
        kind == .effort ? "\(effort) \(effortLabel)" : "\(loadText(load)) × \(effort) \(effortLabel)"
    }
}

/// One logged set, reduced to what a goal compares.
public struct GoalAttempt: Equatable, Sendable {
    /// In the goal's unit. Total load for `.load`; load relative to
    /// bodyweight for `.bodyweight`; ignored for `.effort`.
    public var load: Double
    public var effort: Int
    public var date: Date

    public init(load: Double, effort: Int, date: Date) {
        self.load = load
        self.effort = effort
        self.date = date
    }
}

public struct ExerciseGoalStatus: Equatable, Sendable {
    /// The first day a logged set met the goal.
    public var reachedOn: Date?
    /// Where the athlete stands, in words.
    public var detail: String
    /// 0...1 toward the goal; `nil` when a ratio would mislead.
    public var fraction: Double?

    public var isReached: Bool { reachedOn != nil }
}

public extension ExerciseGoal {
    func isMet(by attempt: GoalAttempt) -> Bool {
        guard attempt.effort >= effort else { return false }
        return kind == .effort || attempt.load >= load - 0.001
    }

    func status(attempts: [GoalAttempt], effortLabel: String) -> ExerciseGoalStatus {
        if let first = attempts.filter(isMet).min(by: { $0.date < $1.date }) {
            return ExerciseGoalStatus(reachedOn: first.date, detail: "Reached", fraction: 1)
        }
        guard !attempts.isEmpty else {
            return ExerciseGoalStatus(reachedOn: nil, detail: "Nothing logged yet", fraction: kind == .bodyweight ? nil : 0)
        }
        if kind == .effort {
            let best = attempts.map(\.effort).max() ?? 0
            return ExerciseGoalStatus(
                reachedOn: nil,
                detail: "Best so far \(best) \(effortLabel) · \(effort - best) \(effortLabel) to go",
                fraction: effort > 0 ? min(Double(best) / Double(effort), 1) : nil
            )
        }
        let atEffort = attempts.filter { $0.effort >= effort }
        guard let best = atEffort.max(by: { $0.load < $1.load }) else {
            let top = attempts.max { ($0.load, $0.effort) < ($1.load, $1.effort) }!
            return ExerciseGoalStatus(
                reachedOn: nil,
                detail: "No set of \(effort)+ \(effortLabel) yet · best \(loadText(top.load)) × \(top.effort)",
                fraction: kind == .bodyweight ? nil : 0
            )
        }
        return ExerciseGoalStatus(
            reachedOn: nil,
            detail: "Best for \(effort)+ \(effortLabel): \(loadText(best.load)) · \(Format.compact(load - best.load)) \(unit.label) to go",
            fraction: kind == .load && load > 0 ? min(max(best.load / load, 0), 1) : nil
        )
    }
}

// MARK: - Storage

public protocol ExerciseGoalBacking: AnyObject, Sendable {
    func load() -> [String: ExerciseGoal]
    func save(_ goals: [String: ExerciseGoal])
}

public final class UserDefaultsExerciseGoalBacking: ExerciseGoalBacking, @unchecked Sendable {
    static let key = "exerciseGoals.v1"
    private let fixedDefaults: UserDefaults?
    private var defaults: UserDefaults { fixedDefaults ?? AppGroup.defaults }

    public init(defaults: UserDefaults? = nil) {
        fixedDefaults = defaults
    }

    public func load() -> [String: ExerciseGoal] {
        guard let data = defaults.data(forKey: Self.key),
              let goals = try? JSONDecoder().decode([String: ExerciseGoal].self, from: data) else { return [:] }
        return goals
    }

    public func save(_ goals: [String: ExerciseGoal]) {
        guard let data = try? JSONEncoder().encode(goals) else { return }
        defaults.set(data, forKey: Self.key)
    }
}

public final class InMemoryExerciseGoalBacking: ExerciseGoalBacking, @unchecked Sendable {
    private var goals: [String: ExerciseGoal] = [:]
    public init() {}
    public func load() -> [String: ExerciseGoal] { goals }
    public func save(_ goals: [String: ExerciseGoal]) { self.goals = goals }
}

/// One goal per exercise, keyed by exercise ID.
@Observable
public final class ExerciseGoalStore: @unchecked Sendable {
    public static let shared = ExerciseGoalStore()

    private let backing: ExerciseGoalBacking
    /// Bumped on every change so `@Observable` sees writes that land in
    /// the backing's external storage.
    private var revision = 0

    public init(backing: ExerciseGoalBacking = UserDefaultsExerciseGoalBacking()) {
        self.backing = backing
    }

    public func goal(for exerciseID: String) -> ExerciseGoal? {
        _ = revision
        return backing.load()[exerciseID]
    }

    public func save(_ goal: ExerciseGoal) {
        var goals = backing.load()
        goals[goal.exerciseID] = goal
        backing.save(goals)
        revision += 1
    }

    public func remove(exerciseID: String) {
        var goals = backing.load()
        goals[exerciseID] = nil
        backing.save(goals)
        revision += 1
    }
}

// MARK: - Outside reference

/// Where to look a level up. Links only: no values from the site are
/// stored in the app. Exercises without a page listed here open the
/// site's index of standards.
public enum StrengthStandardsLink {
    public static let siteName = "Strength Level"
    private static let index = "https://strengthlevel.com/strength-standards"

    static let pages: [String: String] = [
        "barbell-back-squat": "squat",
        "pull-up": "pull-ups",
        "bb-barbell-overhead-press": "shoulder-press",
        "bb-barbell-bench-press": "bench-press",
        "bb-incline-barbell-press": "incline-bench-press",
        "dumbbell-bench-press": "dumbbell-bench-press",
        "incline-dumbbell-press": "incline-dumbbell-bench-press",
        "barbell-deadlift": "deadlift",
        "trap-bar-deadlift": "hex-bar-deadlift",
        "front-squat": "front-squat",
        "bb-goblet-squat": "goblet-squat",
        "bb-hack-squat": "hack-squat",
        "bb-bulgarian-split-squat": "dumbbell-bulgarian-split-squat",
        "bb-barbell-row": "bent-over-row",
        "one-arm-db-row": "dumbbell-row",
        "dumbbell-shoulder-press": "dumbbell-shoulder-press",
        "bb-seated-dumbbell-shoulder-press": "dumbbell-shoulder-press",
        "bb-standing-dumbbell-shoulder-press": "dumbbell-shoulder-press",
        "home-db-shoulder-press": "dumbbell-shoulder-press",
        "dip": "dips",
        "lat-pulldown": "lat-pulldown",
        "leg-extension": "leg-extension",
        "bb-lying-leg-curl": "lying-leg-curl",
        "bb-hip-thrust": "hip-thrust",
        "adduction-machine": "hip-adduction",
        "bb-barbell-curl": "barbell-curl",
        "bb-dumbbell-curl": "dumbbell-curl",
        "bb-hammer-curl": "hammer-curl",
        "bb-ez-bar-curl": "ez-bar-curl",
        "bb-dumbbell-lateral-raise": "dumbbell-lateral-raise",
    ]

    public static func hasExercisePage(_ exerciseID: String) -> Bool {
        pages[exerciseID] != nil
    }

    public static func url(exerciseID: String, unit: WeightUnit = .current) -> URL {
        guard let page = pages[exerciseID] else { return URL(string: index)! }
        return URL(string: "\(index)/\(page)/\(unit == .kg ? "kg" : "lb")")!
    }
}
