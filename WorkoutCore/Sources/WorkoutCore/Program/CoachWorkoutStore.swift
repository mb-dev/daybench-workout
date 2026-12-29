import Foundation
#if canImport(Observation)
import Observation
#endif

/// What is kept between launches: the workouts as last synced, the ones the
/// athlete set aside, and which dates each was completed on.
public struct CoachWorkoutState: Codable, Equatable, Sendable {
    public var workouts: [CoachWorkout] = []
    /// Workout IDs the athlete chose the program's version over.
    public var declined: Set<String> = []
    /// Workout ID to the dates of completed sessions carrying it. A copy of
    /// what the logbook says, refreshed from it, so the widget agrees with
    /// the app; never a record of its own.
    public var completed: [String: Set<String>] = [:]

    public init() {}
}

public protocol CoachWorkoutBacking: AnyObject, Sendable {
    func load() -> CoachWorkoutState
    func save(_ state: CoachWorkoutState)
}

public final class UserDefaultsCoachWorkoutBacking: CoachWorkoutBacking, @unchecked Sendable {
    static let key = "coachWorkouts.v1"
    private let fixedDefaults: UserDefaults?
    private var defaults: UserDefaults { fixedDefaults ?? AppGroup.defaults }

    public init(defaults: UserDefaults? = nil) {
        fixedDefaults = defaults
    }

    public func load() -> CoachWorkoutState {
        guard let data = defaults.data(forKey: Self.key) else { return CoachWorkoutState() }
        return (try? JSONDecoder().decode(CoachWorkoutState.self, from: data)) ?? CoachWorkoutState()
    }

    public func save(_ state: CoachWorkoutState) {
        defaults.set(try? JSONEncoder().encode(state), forKey: Self.key)
    }
}

public final class InMemoryCoachWorkoutBacking: CoachWorkoutBacking, @unchecked Sendable {
    private var state = CoachWorkoutState()
    public init() {}
    public func load() -> CoachWorkoutState { state }
    public func save(_ state: CoachWorkoutState) { self.state = state }
}

/// The coach workouts synced to this device. Everything here works with
/// the laptop out of reach.
@Observable
public final class CoachWorkoutStore: @unchecked Sendable {
    public static let shared = CoachWorkoutStore()

    public static let daysKeptBehind = 14
    public static let daysKeptAhead = 28

    public struct SyncResult: Equatable, Sendable {
        public var changed = false
        /// One line per workout that was not taken, naming it and why.
        public var refused: [String] = []

        public init() {}
    }

    private let backing: CoachWorkoutBacking
    private var revision = 0

    public init(backing: CoachWorkoutBacking = UserDefaultsCoachWorkoutBacking()) {
        self.backing = backing
    }

    private var state: CoachWorkoutState {
        _ = revision
        return backing.load()
    }

    private func update(_ change: (inout CoachWorkoutState) -> Void) {
        var state = backing.load()
        let before = state
        change(&state)
        guard state != before else { return }
        backing.save(state)
        revision += 1
    }

    public var all: [CoachWorkout] { state.workouts }

    public func workout(id: String) -> CoachWorkout? {
        state.workouts.first { $0.id == id }
    }

    /// The file for `date`, whether or not it is in force.
    public func storedWorkout(on date: Date, calendar: Calendar = .mondayFirst) -> CoachWorkout? {
        let key = CoachWorkout.dateKey(for: date, calendar: calendar)
        return state.workouts.first { $0.date == key }
    }

    /// The coach's workout for `date`: not set aside, and not already done
    /// on some other day.
    public func workout(on date: Date, calendar: Calendar = .mondayFirst) -> CoachWorkout? {
        let state = state
        let key = CoachWorkout.dateKey(for: date, calendar: calendar)
        guard let workout = state.workouts.first(where: { $0.date == key }),
              isInForce(workout, in: state) else { return nil }
        return workout
    }

    /// Workouts in force on `date` or later, soonest first.
    public func upcoming(from date: Date, calendar: Calendar = .mondayFirst) -> [CoachWorkout] {
        let state = state
        let key = CoachWorkout.dateKey(for: date, calendar: calendar)
        return state.workouts
            .filter { $0.date >= key && isInForce($0, in: state) }
            .sorted { $0.date < $1.date }
    }

    private func isInForce(_ workout: CoachWorkout, in state: CoachWorkoutState) -> Bool {
        guard !state.declined.contains(workout.id) else { return false }
        guard let done = state.completed[workout.id], !done.isEmpty else { return true }
        return done.contains(workout.date)
    }

    // MARK: - The athlete's choice

    public func usesProgramVersion(of workoutID: String) -> Bool {
        state.declined.contains(workoutID)
    }

    public func setUsesProgramVersion(_ usesProgram: Bool, of workoutID: String) {
        update { state in
            if usesProgram {
                state.declined.insert(workoutID)
            } else {
                state.declined.remove(workoutID)
            }
        }
    }

    /// Replaces the completion record with what the logbook holds now.
    public func noteCompleted(_ sessions: [(workoutID: String, date: Date)], calendar: Calendar = .mondayFirst) {
        update { state in
            state.completed = sessions.reduce(into: [:]) { result, session in
                result[session.workoutID, default: []].insert(CoachWorkout.dateKey(for: session.date, calendar: calendar))
            }
        }
    }

    // MARK: - Sync

    /// Takes the laptop's answer: each element of `offered` is one file's
    /// JSON, `skipped` names files the laptop could not read.
    ///
    /// Each workout is checked on its own. A bad or unreadable one keeps
    /// the last good version; one that is no longer offered is withdrawn.
    public func sync(
        offered: [Data],
        skipped: [String],
        program: ProgramDefinition?,
        now: Date,
        calendar: Calendar = .mondayFirst,
        lookup: (String) -> Exercise? = { Catalog.exercise(id: $0) },
        gyms: (String) -> Gym? = { GymStore.shared.gym(id: $0) }
    ) -> SyncResult {
        var result = SyncResult()
        func key(daysFromToday days: Int) -> String {
            CoachWorkout.dateKey(for: calendar.date(byAdding: .day, value: days, to: now) ?? now, calendar: calendar)
        }
        let window = key(daysFromToday: -Self.daysKeptBehind)...key(daysFromToday: Self.daysKeptAhead)

        struct Header: Decodable { var id: String }
        var offeredIDs = Set(skipped)
        result.refused = skipped.sorted().map { "Workout \($0) on your computer is not readable" }
        var accepted: [CoachWorkout] = []
        for data in offered {
            let id = (try? JSONDecoder().decode(Header.self, from: data))?.id
            if let id { offeredIDs.insert(id) }
            do {
                let workout = try JSONDecoder().decode(CoachWorkout.self, from: data)
                try workout.validate(program: program, calendar: calendar, lookup: lookup, gyms: gyms)
                accepted.append(workout)
            } catch let error as CoachWorkout.ValidationError {
                result.refused.append("Workout \(id ?? "without an id") refused: \(error.description)")
            } catch {
                result.refused.append("Workout \(id ?? "without an id") is not readable")
            }
        }

        let before = state
        var kept = before.workouts.filter { offeredIDs.contains($0.id) && window.contains($0.date) }
        let storedIDs = Set(kept.map(\.id))
        // Ones already here first, so an update can free its date before a
        // new file asks for one.
        for workout in accepted.sorted(by: { (storedIDs.contains($0.id) ? 0 : 1, $0.id) < (storedIDs.contains($1.id) ? 0 : 1, $1.id) }) {
            guard window.contains(workout.date) else {
                kept.removeAll { $0.id == workout.id }
                continue
            }
            if let other = kept.first(where: { $0.date == workout.date && $0.id != workout.id }) {
                result.refused.append("Workout \(workout.id) refused: \(other.id) is already on \(workout.date)")
                continue
            }
            kept.removeAll { $0.id == workout.id }
            kept.append(workout)
        }
        kept.sort { ($0.date, $0.id) < ($1.date, $1.id) }

        result.changed = kept != before.workouts
        update { state in
            state.workouts = kept
            state.declined.formIntersection(kept.map(\.id))
        }
        return result
    }

    public func clear() {
        backing.save(CoachWorkoutState())
        revision += 1
    }
}
