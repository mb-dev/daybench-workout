import Foundation
import HealthKit
import SwiftData
import Observation
import WorkoutCore
import WorkoutFlow

/// HR HealthKit machinery (`HeartRateMirroringCoordinator`,
/// `HeartRateSession`) is untouched; this is a second, independent
/// `HKHealthStore` consumer scoped to body weight alone.
///
/// Sync shape: `HKAnchoredObjectQuery` + `enableBackgroundDelivery` bring
/// in bodyMass samples logged in the Health app (or any other app that
/// writes to it) as `BodyWeightEntry(source: .health)` rows; entries
/// logged directly in this app (`source: .loggedHere`) get written back
/// to Health once. `BodyWeightHealthSyncEngine` (WorkoutFlow) owns the
/// dedup/filter/write-back decisions so they're unit-testable without
/// HealthKit; this type is the thin, untestable-without-a-device glue
/// around it.
@MainActor
@Observable
final class BodyWeightHealthKitCoordinator: NSObject {
    static let shared = BodyWeightHealthKitCoordinator()

    private let healthStore = HKHealthStore()
    private let bodyMassType = HKQuantityType(.bodyMass)
    private var query: HKAnchoredObjectQuery?
    private var modelContext: ModelContext?

    /// Durable anchor storage — the App Group suite (`AppGroup.identifier`),
    /// the same shared suite `ProgramProgressStore` uses, so the anchor
    /// survives app relaunches and isn't lost the way an in-memory-only
    /// anchor would be. Stored as the `HKQueryAnchor`'s
    /// `NSKeyedArchiver`-encoded `Data` under one fixed key.
    private static let anchorDefaultsKey = "bodyWeightHealthKitAnchor"
    private var defaults: UserDefaults { AppGroup.defaults }

    private var anchor: HKQueryAnchor? {
        get {
            guard let data = defaults.data(forKey: Self.anchorDefaultsKey) else { return nil }
            return try? NSKeyedUnarchiver.unarchivedObject(ofClass: HKQueryAnchor.self, from: data)
        }
        set {
            guard let newValue,
                  let data = try? NSKeyedArchiver.archivedData(withRootObject: newValue, requiringSecureCoding: true) else {
                defaults.removeObject(forKey: Self.anchorDefaultsKey)
                return
            }
            defaults.set(data, forKey: Self.anchorDefaultsKey)
        }
    }

    private override init() {
        super.init()
    }

    /// Call once at app launch (mirrors `HeartRateMirroringCoordinator
    /// .prepareForMirroring()`'s shape) — requests authorization, then
    /// starts the anchored query and arms background delivery. Best-effort:
    /// a denied/unavailable authorization just means no sync, with no
    /// user-facing retry path from here (Health's own Settings toggle is
    /// the retry).
    /// Set by the first body weight logged, or under Settings, Apple Health.
    /// Until then a launch asks for nothing.
    static var isSyncEnabled: Bool {
        get {
            AppGroup.defaults.bool(forKey: "bodyWeightHealthSync.enabled")
        }
        set {
            AppGroup.defaults.set(newValue, forKey: "bodyWeightHealthSync.enabled")
        }
    }

    /// Whether the person has switched it on or off themselves.
    static var isChosen: Bool { AppGroup.defaults.object(forKey: "bodyWeightHealthSync.enabled") != nil }

    func stop() {
        query.map(healthStore.stop)
        query = nil
        modelContext = nil
        Task { try? await healthStore.disableBackgroundDelivery(for: bodyMassType) }
    }

    func start(modelContext: ModelContext) {
        guard !SampleData.isActive else { return }
        self.modelContext = modelContext
        guard HKHealthStore.isHealthDataAvailable() else { return }
        Task {
            do {
                try await healthStore.requestAuthorization(toShare: [bodyMassType], read: [bodyMassType])
            } catch {
                return
            }
            runAnchoredQuery()
            try? await healthStore.enableBackgroundDelivery(for: bodyMassType, frequency: .immediate)
        }
    }

    /// Push any not-yet-written-back `.loggedHere` entries to Health —
    /// call after inserting a fresh manually-logged entry, and once at `start()` to catch entries logged while sync
    /// hadn't run yet (e.g. authorization was granted after those entries
    /// were created).
    func writeBackPendingEntries(entries: [BodyWeightEntry]) {
        guard !SampleData.isActive, HKHealthStore.isHealthDataAvailable(), let modelContext else { return }
        let pending = BodyWeightHealthSyncEngine.entriesPendingWriteBack(entries)
        guard !pending.isEmpty else { return }
        Task {
            for entry in pending {
                let quantity = HKQuantity(unit: .gramUnit(with: .kilo), doubleValue: entry.weight.value(in: .kg))
                let sample = HKQuantitySample(type: bodyMassType, quantity: quantity, start: entry.date, end: entry.date)
                do {
                    try await healthStore.save(sample)
                    entry.healthKitWriteBackComplete = true
                } catch {
                    continue
                }
            }
            try? modelContext.save()
        }
    }

    private func runAnchoredQuery() {
        query.map(healthStore.stop)
        let descriptor = HKAnchoredObjectQuery(
            type: bodyMassType,
            predicate: nil,
            anchor: anchor,
            limit: HKObjectQueryNoLimit
        ) { [weak self] _, samples, deletedObjects, newAnchor, _ in
            Task { @MainActor [weak self] in
                self?.handleResults(samples: samples, deletedObjects: deletedObjects, newAnchor: newAnchor)
            }
        }
        descriptor.updateHandler = { [weak self] _, samples, deletedObjects, newAnchor, _ in
            Task { @MainActor [weak self] in
                self?.handleResults(samples: samples, deletedObjects: deletedObjects, newAnchor: newAnchor)
            }
        }
        query = descriptor
        healthStore.execute(descriptor)
    }

    private func handleResults(samples: [HKSample]?, deletedObjects: [HKDeletedObject]?, newAnchor: HKQueryAnchor?) {
        defer { anchor = newAnchor }
        guard let modelContext else { return }
        guard let quantitySamples = samples as? [HKQuantitySample], !quantitySamples.isEmpty else { return }

        let existing = (try? modelContext.fetch(FetchDescriptor<BodyWeightEntry>())) ?? []
        let existingUUIDs = Set(existing.compactMap(\.healthKitUUID))
        let ownBundleIdentifier = Bundle.main.bundleIdentifier ?? ""

        let mapped = quantitySamples.map { sample in
            HealthBodyMassSample(
                uuid: sample.uuid,
                date: sample.startDate,
                kilograms: sample.quantity.doubleValue(for: .gramUnit(with: .kilo)),
                sourceBundleIdentifier: sample.sourceRevision.source.bundleIdentifier
            )
        }
        let toImport = BodyWeightHealthSyncEngine.samplesToImport(
            from: mapped,
            ownBundleIdentifier: ownBundleIdentifier,
            existingHealthKitUUIDs: existingUUIDs
        )
        guard !toImport.isEmpty else { return }

        let unit = WeightUnit.current
        for sample in toImport {
            let entry = BodyWeightEntry(
                date: sample.date,
                weight: BodyWeightHealthSyncEngine.loggedWeight(fromKilograms: sample.kilograms, displayUnit: unit),
                source: .health,
                healthKitUUID: sample.uuid.uuidString,
                healthKitWriteBackComplete: true // imported FROM Health — never a write-back candidate
            )
            modelContext.insert(entry)
        }
        try? modelContext.save()
    }
}

/// Opt-in import of completed running and stair-climbing workouts from
/// Apple Health. Imported workouts are actual dated sessions, never plan
/// projections. A Health workout either enriches the app session started
/// at the same time or becomes one standalone cardio history row.
@MainActor
final class HealthKitCardioImporter {
    static let shared = HealthKitCardioImporter()

    private let healthStore = HKHealthStore()
    private let workoutType = HKObjectType.workoutType()
    private let distanceType = HKQuantityType(.distanceWalkingRunning)
    private let energyType = HKQuantityType(.activeEnergyBurned)
    private let heartRateType = HKQuantityType(.heartRate)
    private var isSyncing = false

    static var isSyncEnabled: Bool {
        get {
            AppGroup.defaults.bool(forKey: "cardioHealthKitSync.enabled")
        }
        set {
            AppGroup.defaults.set(newValue, forKey: "cardioHealthKitSync.enabled")
        }
    }

    private init() {}

    func sync(modelContext: ModelContext) async {
        guard !SampleData.isActive, Self.isSyncEnabled, !isSyncing, HKHealthStore.isHealthDataAvailable() else { return }
        isSyncing = true
        defer { isSyncing = false }

        do {
            try await healthStore.requestAuthorization(
                toShare: [],
                read: [workoutType, distanceType, energyType, heartRateType]
            )
            let workouts = try await fetchWorkouts()
            try merge(workouts, into: modelContext)
        } catch {
            // Health authorization can be declined per type. An empty or
            // unavailable read is a valid no-sync state, not an app error.
        }
    }

    private func fetchWorkouts() async throws -> [HKWorkout] {
        let since = Calendar.current.date(byAdding: .month, value: -6, to: .now) ?? .distantPast
        let date = HKQuery.predicateForSamples(withStart: since, end: nil, options: [])
        let activities = NSCompoundPredicate(orPredicateWithSubpredicates: [
            HKQuery.predicateForWorkouts(with: .running),
            HKQuery.predicateForWorkouts(with: .stairClimbing),
        ])
        let predicate = NSCompoundPredicate(andPredicateWithSubpredicates: [date, activities])
        return try await withCheckedThrowingContinuation { continuation in
            let query = HKSampleQuery(
                sampleType: workoutType,
                predicate: predicate,
                limit: HKObjectQueryNoLimit,
                sortDescriptors: [NSSortDescriptor(key: HKSampleSortIdentifierStartDate, ascending: true)]
            ) { _, samples, error in
                if let error {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume(returning: samples as? [HKWorkout] ?? [])
                }
            }
            healthStore.execute(query)
        }
    }

    private func merge(_ workouts: [HKWorkout], into context: ModelContext) throws {
        let logs = try context.fetch(FetchDescriptor<CardioSessionLog>())
        var identifiers = Set(logs.compactMap(\.externalIdentifier))

        for workout in workouts {
            let identifier = workout.uuid.uuidString
            guard identifiers.insert(identifier).inserted else { continue }
            let kind: CardioActivityKind = workout.workoutActivityType == .running ? .running : .stairClimbing
            let duration = max(Int(workout.duration.rounded()), 1)
            let distance = workout.statistics(for: distanceType)?
                .sumQuantity()?
                .doubleValue(for: .meter())
            let energy = workout.statistics(for: energyType)?
                .sumQuantity()?
                .doubleValue(for: .kilocalorie())
            let averageHeartRate = workout.statistics(for: heartRateType)?
                .averageQuantity()?
                .doubleValue(for: HKUnit.count().unitDivided(by: .minute()))

            if let existing = logs.first(where: {
                abs($0.date.timeIntervalSince(workout.startDate)) < 10 * 60
                    && ($0.activityKind == kind || $0.activityKind == .other)
            }) {
                existing.externalIdentifier = identifier
                existing.activityKind = kind
                existing.distanceMeters = distance ?? existing.distanceMeters
                existing.activeEnergyKilocalories = energy ?? existing.activeEnergyKilocalories
                existing.averageHeartRate = averageHeartRate ?? existing.averageHeartRate
                continue
            }

            let log = CardioSessionLog(
                date: workout.startDate,
                planID: "healthkit-\(kind == .running ? "run" : "stairs")",
                workoutName: kind == .running ? "Run" : "Stair Climber",
                totalDurationSeconds: duration,
                mainPhaseDurationSeconds: duration,
                averageHeartRate: averageHeartRate,
                activityKind: kind,
                distanceMeters: distance,
                activeEnergyKilocalories: energy,
                source: .healthKit,
                externalIdentifier: identifier
            )
            context.insert(log)
        }
        if context.hasChanges { try context.save() }
    }
}
