import Foundation
#if canImport(Observation)
import Observation
#endif

/// A configured-ahead day: the athlete opened a specific upcoming
/// date's configure screen, chose per-slot options, and saved. One
/// occurrence, one date — never a recurring edit (changing "my
/// Fridays" is a program edit with fork semantics, owned by program
/// versioning). An override never fights the rotation engine: it
/// applies AFTER blueprint resolution, to one dated instance the
/// rotation would otherwise have produced.
public struct WorkoutSlotOccurrenceOverride: Codable, Equatable, Sendable {
    public var exerciseID: String?
    public var prescription: Prescription?

    public init(exerciseID: String? = nil, prescription: Prescription? = nil) {
        self.exerciseID = exerciseID
        self.prescription = prescription
    }

    public var isEmpty: Bool { exerciseID == nil && prescription == nil }
}

/// A durable exception for one dated occurrence of a recurring workout.
/// Stable slot IDs are the identity for all runtime reads and writes.
public struct WorkoutOccurrenceOverride: Codable, Equatable, Sendable {
    public var slotOverrides: [String: WorkoutSlotOccurrenceOverride]
    public var regularRestSeconds: Int?
    /// Where this date's session is planned, when not the usual gym.
    public var gymID: String?

    public init(
        slotOverrides: [String: WorkoutSlotOccurrenceOverride] = [:],
        regularRestSeconds: Int? = nil,
        gymID: String? = nil
    ) {
        self.gymID = gymID
        self.slotOverrides = slotOverrides.filter { !$0.value.isEmpty }
        self.regularRestSeconds = regularRestSeconds
    }

    /// Convenience for exercise-only occurrence construction.
    public init(slotSelections: [String: String]) {
        self.init(slotOverrides: slotSelections.mapValues { WorkoutSlotOccurrenceOverride(exerciseID: $0) })
    }

    public var slotSelections: [String: String] {
        slotOverrides.compactMapValues(\.exerciseID)
    }

    public var isEmpty: Bool { slotOverrides.isEmpty && regularRestSeconds == nil && gymID == nil }

    /// Captures a configure screen's picker state as the override that
    /// reproduces it — the inverse of `SessionPlan.applying(_:)`. Every
    /// slot whose pick differs from the rotation's own becomes one
    /// selection, including picks a bulk action (the home-variant swap)
    /// made: "home" is a configure-screen convenience, never a persisted
    /// mode. `configured` must be derived from `baseline` (same slots,
    /// only picks swapped) — the diff is positional by slot.
    public init(capturing configured: SessionPlan, against baseline: SessionPlan) {
        var overrides: [String: WorkoutSlotOccurrenceOverride] = [:]
        for (baseItem, configuredItem) in zip(baseline.stationLineup, configured.stationLineup)
        where baseItem.exerciseID != configuredItem.exerciseID || baseItem.prescription != configuredItem.prescription {
            guard let slotID = baseItem.slotID else { continue }
            overrides[slotID] = WorkoutSlotOccurrenceOverride(
                exerciseID: baseItem.exerciseID == configuredItem.exerciseID ? nil : configuredItem.exerciseID,
                prescription: baseItem.prescription == configuredItem.prescription ? nil : configuredItem.prescription
            )
        }
        self.init(slotOverrides: overrides, gymID: configured.gymID == baseline.gymID ? nil : configured.gymID)
    }

}

/// Where `WorkoutOccurrenceOverrideStore` reads/writes its dated overrides — same
/// split as `ProgramProgressBacking`: a real `UserDefaults` suite in
/// the app, a fresh in-memory instance in tests and `ScenarioDriver`
/// so scenario runs never touch persisted state.
public protocol WorkoutOccurrenceOverrideBacking: AnyObject, Sendable {
    func load() -> [String: WorkoutOccurrenceOverride]
    func save(_ overrides: [String: WorkoutOccurrenceOverride])
}

public final class UserDefaultsOccurrenceOverrideBacking: WorkoutOccurrenceOverrideBacking, @unchecked Sendable {
    private let fixedDefaults: UserDefaults?
    private var defaults: UserDefaults { fixedDefaults ?? AppGroup.defaults }
    private static let storageKey = "workoutOccurrenceOverrides.v2"
    private static let legacyStorageKey = "dayOverrides.v1"

    private struct LegacyDayOverride: Codable {
        var slotSelections: [String: String]
    }

    /// Defaults to the shared App Group suite for the same reason
    /// `UserDefaultsProgramProgressBacking` does: the home-screen widget
    /// resolves `ProgramLibrary.workout(on:)` too, and a per-target
    /// `.standard` would show the widget an unconfigured day the app
    /// knows is configured.
    public init(defaults: UserDefaults? = nil) {
        fixedDefaults = defaults
        migrateLegacyDataIfNeeded()
    }

    public func load() -> [String: WorkoutOccurrenceOverride] {
        guard let data = defaults.data(forKey: Self.storageKey),
              let decoded = try? JSONDecoder().decode([String: WorkoutOccurrenceOverride].self, from: data) else {
            return [:]
        }
        return decoded
    }

    public func save(_ overrides: [String: WorkoutOccurrenceOverride]) {
        guard let data = try? JSONEncoder().encode(overrides) else { return }
        defaults.set(data, forKey: Self.storageKey)
    }

    /// The only legacy-data seam. Once this succeeds, runtime models and
    /// plan application deal exclusively in stable slot IDs and the v2
    /// occurrence schema.
    private func migrateLegacyDataIfNeeded() {
        guard defaults.data(forKey: Self.storageKey) == nil,
              let data = defaults.data(forKey: Self.legacyStorageKey),
              let legacy = try? JSONDecoder().decode([String: LegacyDayOverride].self, from: data) else {
            return
        }

        let migrated = legacy.mapValues { old in
            let slotOverrides = old.slotSelections.reduce(into: [String: WorkoutSlotOccurrenceOverride]()) { result, selection in
                result[stableSlotID(forLegacyKey: selection.key, exerciseID: selection.value)] =
                    WorkoutSlotOccurrenceOverride(exerciseID: selection.value)
            }
            return WorkoutOccurrenceOverride(slotOverrides: slotOverrides)
        }
        guard let migratedData = try? JSONEncoder().encode(migrated) else { return }
        defaults.set(migratedData, forKey: Self.storageKey)
        defaults.removeObject(forKey: Self.legacyStorageKey)
    }

    private func stableSlotID(forLegacyKey key: String, exerciseID: String) -> String {
        let candidates = ContentRegistry.shared.snapshot.programs.flatMap(\.days).flatMap { day in
            (0..<8).flatMap { wave in
                day.plan(at: ProgramClock.Position(
                    macrocycle: 1,
                    wave: (wave % 4) + 1,
                    weekInWave: 1,
                    weekInCycle: (wave % 4) * 3 + 1,
                    absoluteWave: wave,
                    isTestWeek: false,
                    isMobilityDeloadWeek: false
                )).stationLineup
            }
        }
        if candidates.contains(where: { $0.slotID == key }) { return key }
        let matches = candidates.filter { item in
            guard let slotID = item.slotID, item.swapPool.contains(exerciseID) else { return false }
            if let currentID = item.exerciseID, Catalog.exercise(id: currentID)?.patternID == key { return true }
            return item.swapPool.contains { Catalog.exercise(id: $0)?.patternID == key }
                && !slotID.isEmpty
        }.compactMap { $0.slotID }
        return Array(Set(matches)).sorted().first ?? key
    }
}

public final class InMemoryWorkoutOccurrenceOverrideBacking: WorkoutOccurrenceOverrideBacking, @unchecked Sendable {
    private var overrides: [String: WorkoutOccurrenceOverride] = [:]

    public init() {}

    public func load() -> [String: WorkoutOccurrenceOverride] { overrides }
    public func save(_ overrides: [String: WorkoutOccurrenceOverride]) { self.overrides = overrides }
}

/// Dated one-occurrence overrides, keyed by calendar day. Overrides
/// for past dates are pruned on every read and physically removed on
/// every save — an unconsumed plan for a day that already passed
/// expires silently; it never becomes history.
@Observable
public final class WorkoutOccurrenceOverrideStore: @unchecked Sendable {
    public static let shared = WorkoutOccurrenceOverrideStore()

    private let backing: WorkoutOccurrenceOverrideBacking
    private let clock: WorkoutClock
    private let calendar: Calendar
    /// Which plan's overrides this store reads/writes — defaults to the
    /// live active plan so a program switch scopes configure-ahead state
    /// automatically.
    private let planIDProvider: @Sendable () -> String

    /// Bumped on every mutation — reads touch it so `@Observable` can
    /// track changes that happen through `backing`'s external storage
    /// rather than a stored property (the `ProgramProgressStore`
    /// pattern).
    private var revision = 0

    public init(
        backing: WorkoutOccurrenceOverrideBacking = UserDefaultsOccurrenceOverrideBacking(),
        clock: WorkoutClock = SystemClock(),
        calendar: Calendar = .mondayFirst,
        planIDProvider: @escaping @Sendable () -> String = { ProgramProgressStore.shared.activePlanID ?? ProgramLibrary.planID }
    ) {
        self.backing = backing
        self.clock = clock
        self.calendar = calendar
        self.planIDProvider = planIDProvider
    }

    public static func dateKey(for date: Date, calendar: Calendar = .mondayFirst) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    /// Recurring-series ID + occurrence date is the occurrence identity.
    private func key(for date: Date) -> String {
        "\(planIDProvider())|\(Self.dateKey(for: date, calendar: calendar))"
    }

    public func occurrence(for date: Date) -> WorkoutOccurrenceOverride? {
        _ = revision
        return pruned(backing.load())[key(for: date)]
    }

    public func save(_ override: WorkoutOccurrenceOverride, for date: Date) {
        var all = pruned(backing.load())
        let key = key(for: date)
        if override.isEmpty {
            all.removeValue(forKey: key)
        } else {
            all[key] = override
        }
        backing.save(all)
        revision += 1
    }

    public func clear(for date: Date) {
        var all = backing.load()
        all.removeValue(forKey: key(for: date))
        backing.save(all)
        revision += 1
    }

    /// Drops overrides for days strictly before the clock's current
    /// day — today's own override survives until the day ends, even if
    /// the session hasn't started yet. Applies across plans (a stale
    /// date is stale for every program).
    private func pruned(_ all: [String: WorkoutOccurrenceOverride]) -> [String: WorkoutOccurrenceOverride] {
        let todayKey = Self.dateKey(for: clock.now(), calendar: calendar)
        return all.filter { key, _ in
            let parts = key.split(separator: "|")
            let datePart = parts.count > 1 ? String(parts[1]) : key
            return datePart >= todayKey
        }
    }
}
