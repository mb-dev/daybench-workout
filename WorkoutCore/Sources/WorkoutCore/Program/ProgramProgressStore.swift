import Foundation
#if canImport(Observation)
import Observation
#endif

/// The mutable, day-to-day parts of the program's state — manual rotation
/// offsets (early-rotate accepts).
/// Codable so a `ProgramProgressBacking` can persist it as JSON.
public struct ProgramState: Codable, Equatable, Sendable {
    /// Per-rotation manual advances, keyed by `SlotRotation.id` — an
    /// accepted early-rotation suggestion increments the entry for that
    /// slot; `DayBlueprint.resolve(at:rotationOffsets:)` adds it straight
    /// into the rotation's wave math.
    public var rotationOffsets: [String: Int]

    public init(rotationOffsets: [String: Int] = [:]) {
        self.rotationOffsets = rotationOffsets
    }
}

/// Where `ProgramProgressStore` actually reads/writes bytes. Production
/// uses `UserDefaultsProgramProgressBacking` (real, shared, persistent);
/// `ScenarioDriver` and unit tests use `InMemoryProgramProgressBacking` — a
/// fresh, isolated instance per test, so a full-year scenario run never
/// touches the real `UserDefaults.standard` and two tests can never
/// interfere with each other by racing on the same global keys.
public protocol ProgramProgressBacking: AnyObject, Sendable {
    func loadStartDates() -> [String: Date]
    func saveStartDates(_ dates: [String: Date])
    func loadStatesByPlan() -> [String: ProgramState]
    func saveStatesByPlan(_ states: [String: ProgramState])
    func loadActivePlanID() -> String?
    func saveActivePlanID(_ planID: String?)
    func clear()
}

public final class UserDefaultsProgramProgressBacking: ProgramProgressBacking, @unchecked Sendable {
    private let fixedDefaults: UserDefaults?
    private var defaults: UserDefaults { fixedDefaults ?? AppGroup.defaults }
    private static let startDatesKey = "programStartDates"
    private static let statesByPlanKey = "programStateByPlan.v1"
    private static let activePlanKey = "activePlanID.v1"

    /// Defaults to the shared App Group suite (not `.standard`): the
    /// home-screen widget extension needs to read the same
    /// start-date/rotation state the app writes, and per-target
    /// `UserDefaults.standard` is never shared across a bundle-ID
    /// boundary regardless of App Groups. Falls back to `.standard` only
    /// if the suite genuinely can't be constructed (never happens on a
    /// real device/simulator — `UserDefaults(suiteName:)` succeeds even
    /// before the App Groups entitlement is provisioned, it just can't
    /// reach the shared container until then, which reads as "empty," not
    /// "nil").
    public init(defaults: UserDefaults? = nil) {
        fixedDefaults = defaults
    }

    public func loadStartDates() -> [String: Date] {
        guard let data = defaults.data(forKey: Self.startDatesKey),
              let dates = try? JSONDecoder().decode([String: Date].self, from: data) else {
            return [:]
        }
        return dates
    }

    public func saveStartDates(_ dates: [String: Date]) {
        guard let data = try? JSONEncoder().encode(dates) else { return }
        defaults.set(data, forKey: Self.startDatesKey)
    }

    public func loadStatesByPlan() -> [String: ProgramState] {
        guard let data = defaults.data(forKey: Self.statesByPlanKey),
              let states = try? JSONDecoder().decode([String: ProgramState].self, from: data) else {
            return [:]
        }
        return states
    }

    public func saveStatesByPlan(_ states: [String: ProgramState]) {
        guard let data = try? JSONEncoder().encode(states) else { return }
        defaults.set(data, forKey: Self.statesByPlanKey)
    }

    public func loadActivePlanID() -> String? {
        defaults.string(forKey: Self.activePlanKey)
    }

    public func saveActivePlanID(_ planID: String?) {
        if let planID {
            defaults.set(planID, forKey: Self.activePlanKey)
        } else {
            defaults.removeObject(forKey: Self.activePlanKey)
        }
    }

    public func clear() {
        defaults.removeObject(forKey: Self.startDatesKey)
        defaults.removeObject(forKey: Self.statesByPlanKey)
        defaults.removeObject(forKey: Self.activePlanKey)
    }
}

/// Pure in-memory backing, isolated per instance — what `ScenarioDriver`
/// and headless tests use so simulated years of program state never touch
/// real `UserDefaults`.
public final class InMemoryProgramProgressBacking: ProgramProgressBacking, @unchecked Sendable {
    private var startDates: [String: Date] = [:]
    private var statesByPlan: [String: ProgramState] = [:]
    private var activePlanID: String?

    public init() {}

    public func loadStartDates() -> [String: Date] { startDates }
    public func saveStartDates(_ dates: [String: Date]) { startDates = dates }
    public func loadStatesByPlan() -> [String: ProgramState] { statesByPlan }
    public func saveStatesByPlan(_ states: [String: ProgramState]) { statesByPlan = states }
    public func loadActivePlanID() -> String? { activePlanID }
    public func saveActivePlanID(_ planID: String?) { activePlanID = planID }
    public func clear() {
        startDates = [:]
        statesByPlan = [:]
        activePlanID = nil
    }
}

/// The GitHub account this install is signed in as, for programs kept in a
/// repository. Who trains on what is the athlete file (`AthleteStore`).
@Observable
public final class AthleteProfileStore: @unchecked Sendable {
    public static let shared = AthleteProfileStore()

    private static let githubLoginKey = "athleteProfile.githubLogin.v1"
    private let fixedDefaults: UserDefaults?
    private var defaults: UserDefaults { fixedDefaults ?? AppGroup.defaults }
    /// The GitHub account this install is signed in as, when known.
    public private(set) var githubLogin: String?

    public init(defaults: UserDefaults? = nil) {
        fixedDefaults = defaults
        self.githubLogin = (defaults ?? AppGroup.defaults).string(forKey: Self.githubLoginKey)
    }

    /// `nil` forgets the account (sign-out).
    public func save(githubLogin: String?) {
        let trimmed = githubLogin?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.githubLogin = trimmed?.isEmpty == false ? trimmed : nil
        if let stored = self.githubLogin {
            defaults.set(stored, forKey: Self.githubLoginKey)
        } else {
            defaults.removeObject(forKey: Self.githubLoginKey)
        }
    }

}

/// The single observable source of truth for program progress — start
/// dates (per plan) and rotation state. `ProgramLibrary`, the
/// Home/Program views, and `ScenarioDriver` all read `.shared` (or an
/// injected instance) through this type, so a mutation from any one of
/// them (accepting an early rotation or editing the start date) is visible
/// to the others as soon as SwiftUI re-evaluates a body that touched this
/// object — no manual `.id(revision)` bump needed.
@Observable
public final class ProgramProgressStore: @unchecked Sendable {
    /// The production instance — real `UserDefaults.standard`, real wall
    /// clock. Views and `ProgramLibrary`'s default parameters use this.
    public static let shared = ProgramProgressStore()

    private let backing: ProgramProgressBacking
    private let clock: WorkoutClock

    /// Bumped on every mutation — reading it inside a computed property
    /// that a SwiftUI body touches is what makes `@Observable` track
    /// changes that otherwise happen through mutation of `backing`'s
    /// external storage rather than a plain stored property.
    private var revision = 0

    public init(backing: ProgramProgressBacking = UserDefaultsProgramProgressBacking(), clock: WorkoutClock = SystemClock()) {
        self.backing = backing
        self.clock = clock
    }

    // MARK: - Start dates

    public func startDate(for planID: String, referenceDate: Date? = nil) -> Date {
        _ = revision
        var dates = backing.loadStartDates()
        if let date = dates[planID] {
            return date
        }
        let date = Calendar.current.startOfDay(for: referenceDate ?? clock.now())
        dates[planID] = date
        backing.saveStartDates(dates)
        revision += 1
        return date
    }

    /// Every start date actually recorded, by program — read-only, unlike
    /// `startDate(for:)`, which records "today" for a program it has not
    /// seen. This is the device's own record of which program ran when.
    public var recordedStartDates: [String: Date] {
        _ = revision
        return backing.loadStartDates()
    }

    public func ensureStartDates(for planIDs: [String], referenceDate: Date? = nil) {
        var dates = backing.loadStartDates()
        let date = Calendar.current.startOfDay(for: referenceDate ?? clock.now())
        var didChange = false
        for planID in planIDs where dates[planID] == nil {
            dates[planID] = date
            didChange = true
        }
        if didChange {
            backing.saveStartDates(dates)
            revision += 1
        }
    }

    public func setStartDate(_ date: Date, for planID: String) {
        var dates = backing.loadStartDates()
        dates[planID] = date
        backing.saveStartDates(dates)
        revision += 1
    }

    // MARK: - Active plan

    /// Which program the app is running. `nil` only before the first-run
    /// picker has selected a program.
    public var activePlanID: String? {
        get {
            _ = revision
            return backing.loadActivePlanID()
        }
        set {
            backing.saveActivePlanID(newValue)
            revision += 1
        }
    }

    /// The plan key all implicit state reads/writes resolve to.
    private var statePlanKey: String { backing.loadActivePlanID() ?? ProgramLibrary.planID }

    private func loadState() -> ProgramState {
        backing.loadStatesByPlan()[statePlanKey] ?? ProgramState()
    }

    private func saveState(_ state: ProgramState) {
        var states = backing.loadStatesByPlan()
        states[statePlanKey] = state
        backing.saveStatesByPlan(states)
    }

    // MARK: - Rotation offsets

    public var rotationOffsets: [String: Int] {
        _ = revision
        return loadState().rotationOffsets
    }

    public func rotationOffset(for slotID: String) -> Int {
        rotationOffsets[slotID] ?? 0
    }

    public func incrementRotationOffset(for slotID: String) {
        var state = loadState()
        state.rotationOffsets[slotID, default: 0] += 1
        saveState(state)
        revision += 1
    }

    public func clear() {
        backing.clear()
        revision += 1
    }
}
