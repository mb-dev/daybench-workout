import Foundation
import WorkoutCore

/// A HealthKit `HKQuantitySample` (bodyMass) reduced to the fields this
/// app's sync logic actually needs — decoupled from `HealthKit` itself so
/// `BodyWeightHealthSyncEngine` below can be unit-tested with plain
/// fixtures, with no HealthKit entitlement/simulator dependency. The real
/// `HKQuantitySample` → `HealthBodyMassSample` mapping lives in
/// `WorkoutApp/Services/BodyWeightHealthKitCoordinator.swift`, the one
/// place that actually imports HealthKit.
public struct HealthBodyMassSample: Sendable, Equatable {
    public let uuid: UUID
    public let date: Date
    public let kilograms: Double
    /// `HKSourceRevision.source.bundleIdentifier` — used to recognize (and
    /// skip) samples this app itself wrote to Health, so a write-back
    /// never gets re-imported as if it were new external data.
    public let sourceBundleIdentifier: String

    public init(uuid: UUID, date: Date, kilograms: Double, sourceBundleIdentifier: String) {
        self.uuid = uuid
        self.date = date
        self.kilograms = kilograms
        self.sourceBundleIdentifier = sourceBundleIdentifier
    }
}

/// The dedup/filter/write-back rules HealthKit bodyMass sync
/// runs on — pure functions over plain data so they're testable without
/// ever touching `HKHealthStore`. The HealthKit-facing coordinator is
/// responsible for fetching samples and calling these; this file owns
/// only the "what do we do with them" decision.
public enum BodyWeightHealthSyncEngine {
    /// Of the samples HealthKit reports since the last anchor, which ones
    /// are genuinely new external data to import as `BodyWeightEntry`
    /// rows:
    /// - never a sample whose source is this app's own bundle identifier
    ///   (our own write-back would otherwise loop straight back in)
    /// - never a sample whose UUID we've already imported (the anchor
    ///   itself mostly prevents re-delivery, but background delivery and
    ///   an anchor reset both make a redundant delivery possible — the
    ///   UUID check is what makes import idempotent regardless)
    public static func samplesToImport(
        from samples: [HealthBodyMassSample],
        ownBundleIdentifier: String,
        existingHealthKitUUIDs: Set<String>
    ) -> [HealthBodyMassSample] {
        samples.filter {
            $0.sourceBundleIdentifier != ownBundleIdentifier
                && !existingHealthKitUUIDs.contains($0.uuid.uuidString)
        }
    }

    /// Locally-logged entries that still need to be pushed to HealthKit —
    /// anything logged in this app (`.loggedHere`) that hasn't already
    /// been written back. Once the coordinator's write succeeds it sets
    /// `healthKitWriteBackComplete = true`, which removes the entry from
    /// this list for good — write-back happens exactly once per entry,
    /// never on every sync pass.
    public static func entriesPendingWriteBack(_ entries: [BodyWeightEntry]) -> [BodyWeightEntry] {
        entries.filter { $0.source == .loggedHere && !$0.healthKitWriteBackComplete }
    }

    /// A HealthKit bodyMass sample (always internally in kilograms) as a
    /// `LoggedWeight` in the app's display unit — the one conversion seam
    /// both the importer and its tests go through, rather than each
    /// caller re-deriving `WeightUnit.fromKg` inline.
    public static func loggedWeight(fromKilograms kilograms: Double, displayUnit: WeightUnit) -> LoggedWeight {
        LoggedWeight(value: displayUnit.fromKg(kilograms), unit: displayUnit)
    }
}

/// The ONE nearest-entry-for-date convention: the latest entry on or
/// before `date`, else the earliest entry at all. Every place a
/// bodyweight is resolved for a historical date (relative-strength
/// scoring, progress charts, the published documents) reads through this —
/// previously three private copies.
public struct BodyWeightLookup {
    private let sortedEntries: [BodyWeightEntry]

    public init(entries: [BodyWeightEntry]) {
        self.sortedEntries = entries.sorted { $0.date < $1.date }
    }

    public func weight(for date: Date) -> LoggedWeight? {
        sortedEntries.last { $0.date <= date }?.weight ?? sortedEntries.first?.weight
    }
}

/// The body weight page's "current value + delta since program start" math
/// ("▼ 3 since start"). Pulled out of
/// any view so it's directly unit-testable against fixed dates/entries.
public struct BodyWeightSummary {
    /// Most recent entry by date, or `nil` with no entries logged at all.
    public let current: BodyWeightEntry?
    /// `current − nearest-to-program-start`, in `unit` — `nil` when there
    /// isn't a distinct second entry to compare against (a single entry
    /// has nothing to take a delta against yet).
    public let deltaSinceStart: Double?
    public let unit: WeightUnit
}

/// - Parameters:
///   - entries: all logged body-weight entries, any order.
///   - programStartDate: the anchor the delta is measured against — the
///     entry whose date is closest to this (either direction) stands in
///     for "weight at program start," matching `BodyWeightLookup`'s
///     nearest-entry convention used everywhere else bodyweight is
///     resolved for a date.
///   - unit: the unit both the current value and the delta are expressed in.
public func bodyWeightSummary(
    entries: [BodyWeightEntry],
    programStartDate: Date,
    unit: WeightUnit
) -> BodyWeightSummary {
    let sorted = entries.sorted { $0.date < $1.date }
    guard let current = sorted.last else {
        return BodyWeightSummary(current: nil, deltaSinceStart: nil, unit: unit)
    }
    guard sorted.count > 1,
          let nearestToStart = sorted.min(by: {
              abs($0.date.timeIntervalSince(programStartDate)) < abs($1.date.timeIntervalSince(programStartDate))
          }),
          nearestToStart.id != current.id else {
        return BodyWeightSummary(current: current, deltaSinceStart: nil, unit: unit)
    }
    let delta = current.weight.value(in: unit) - nearestToStart.weight.value(in: unit)
    return BodyWeightSummary(current: current, deltaSinceStart: delta, unit: unit)
}
