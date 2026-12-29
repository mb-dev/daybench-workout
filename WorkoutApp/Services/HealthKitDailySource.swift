import Foundation
import HealthKit
import WorkoutFlow

extension HealthDailyPublisher {
    static let shared = HealthDailyPublisher(source: HealthKitDailySource())
}

/// Reads Apple Health for the daily summaries: read-only, and only the
/// metrics in `HealthDailyMetric`. Totals and averages come from Health's
/// own statistics, which merge phone and watch, so raw samples are never
/// added up here.
struct HealthKitDailySource: HealthDailySource {
    private let store = HKHealthStore()

    /// Samples read per page of the change query. A long absence can leave
    /// hundreds of thousands; only their dates are kept.
    private static let changePage = 5000

    // MARK: - Access

    func needsToAsk() async throws -> Bool {
        // Without Health the reads below fail with a reason.
        guard HKHealthStore.isHealthDataAvailable() else { return false }
        return try await store.statusForAuthorizationRequest(toShare: [], read: Self.readTypes) == .shouldRequest
    }

    func ask() async throws {
        try await store.requestAuthorization(toShare: [], read: Self.readTypes)
    }

    func sharedFrom() async throws -> [HealthDailyMetric: Date] {
        guard #available(iOS 27.0, *) else { return [:] }
        let dates = try await reading { try await store.earliestAuthorizedSampleDate(for: Self.readTypes) }
        return Dictionary(uniqueKeysWithValues: HealthDailyMetric.allCases.compactMap { metric in
            dates[Self.type(of: metric)].map { (metric, $0) }
        })
    }

    // MARK: - Changes

    /// An anchor is the position of the last sample a query returned, so a
    /// query that returns nothing gives a useless one. The latest samples
    /// are enough to get close to the end without reading years of history;
    /// an anchor slightly behind only means a few months are checked again.
    func currentAnchor(of metric: HealthDailyMetric) async throws -> Data {
        try await reading {
            for days in [2.0, 90, nil] {
                let recent = days.map {
                    HKQuery.predicateForSamples(withStart: .now.addingTimeInterval(-$0 * 86_400), end: nil, options: .strictStartDate)
                }
                var position: HKQueryAnchor?
                var isEmpty = true
                while true {
                    let page = try await HKAnchoredObjectQueryDescriptor(
                        predicates: [.sample(type: Self.type(of: metric), predicate: recent)], anchor: position, limit: Self.changePage
                    ).result(for: store)
                    position = page.newAnchor
                    if page.addedSamples.isEmpty, page.deletedObjects.isEmpty { break }
                    isEmpty = isEmpty && page.addedSamples.isEmpty
                }
                if let position, !isEmpty || days == nil { return try Self.data(from: position) }
            }
            throw HealthDailyReadError.failed("no change anchor")
        }
    }

    func changes(of metric: HealthDailyMetric, since anchor: Data) async throws -> HealthDailyChanges {
        try await reading {
            var position = try NSKeyedUnarchiver.unarchivedObject(ofClass: HKQueryAnchor.self, from: anchor)
            var changes = HealthDailyChanges(anchor: anchor, added: [], hasDeletions: false)
            while true {
                let page = try await HKAnchoredObjectQueryDescriptor(
                    predicates: [.sample(type: Self.type(of: metric))], anchor: position, limit: Self.changePage
                ).result(for: store)
                position = page.newAnchor
                changes.added += page.addedSamples.map { DateInterval(start: $0.startDate, end: $0.endDate) }
                changes.hasDeletions = changes.hasDeletions || !page.deletedObjects.isEmpty
                if page.addedSamples.isEmpty, page.deletedObjects.isEmpty {
                    changes.anchor = try Self.data(from: page.newAnchor)
                    return changes
                }
            }
        }
    }

    func earliestSample(of metric: HealthDailyMetric) async throws -> Date? {
        let predicate = metric == .sleep ? Self.asleep : nil
        return try await reading {
            try await HKSampleQueryDescriptor(
                predicates: [.sample(type: Self.type(of: metric), predicate: predicate)],
                sortDescriptors: [SortDescriptor(\.startDate)], limit: 1
            ).result(for: store).first?.startDate
        }
    }

    // MARK: - Values

    func dailyValues(
        of metric: HealthDailyMetric, in interval: DateInterval, calendar: Calendar
    ) async throws -> [Date: Double] {
        guard let quantity = Self.quantity(of: metric) else { return [:] }
        var day = DateComponents(day: 1)
        day.calendar = calendar
        day.timeZone = calendar.timeZone
        return try await reading {
            let collection = try await HKStatisticsCollectionQueryDescriptor(
                predicate: .quantitySample(
                    type: HKQuantityType(quantity.identifier),
                    predicate: HKQuery.predicateForSamples(withStart: interval.start, end: interval.end)
                ),
                options: quantity.isTotal ? .cumulativeSum : .discreteAverage,
                anchorDate: interval.start,
                intervalComponents: day
            ).result(for: store)
            var values: [Date: Double] = [:]
            for statistics in collection.statistics() {
                let value = quantity.isTotal ? statistics.sumQuantity() : statistics.averageQuantity()
                values[statistics.startDate] = value?.doubleValue(for: quantity.unit)
            }
            return values
        }
    }

    func asleepIntervals(in interval: DateInterval) async throws -> [DateInterval] {
        let inRange = HKQuery.predicateForSamples(withStart: interval.start, end: interval.end)
        return try await reading {
            try await HKSampleQueryDescriptor(
                predicates: [.sample(
                    type: Self.type(of: .sleep),
                    predicate: NSCompoundPredicate(andPredicateWithSubpredicates: [inRange, Self.asleep])
                )],
                sortDescriptors: [SortDescriptor(\.startDate)]
            ).result(for: store).map { DateInterval(start: $0.startDate, end: $0.endDate) }
        }
    }

    // MARK: - HealthKit types

    private static var asleep: NSPredicate {
        HKCategoryValueSleepAnalysis.predicateForSamples(equalTo: HKCategoryValueSleepAnalysis.allAsleepValues)
    }

    private static let readTypes = Set(HealthDailyMetric.allCases.map { type(of: $0) as HKObjectType })

    private static func type(of metric: HealthDailyMetric) -> HKSampleType {
        quantity(of: metric).map { HKQuantityType($0.identifier) } ?? HKCategoryType(.sleepAnalysis)
    }

    /// `nil` for sleep, which Health stores as stages rather than amounts.
    static func quantity(
        of metric: HealthDailyMetric
    ) -> (identifier: HKQuantityTypeIdentifier, unit: HKUnit, isTotal: Bool)? {
        switch metric {
        case .sleep: nil
        case .restingHeartRate: (.restingHeartRate, .count().unitDivided(by: .minute()), false)
        case .heartRateVariability: (.heartRateVariabilitySDNN, .secondUnit(with: .milli), false)
        case .steps: (.stepCount, .count(), true)
        case .exerciseMinutes: (.appleExerciseTime, .minute(), true)
        case .activeEnergy: (.activeEnergyBurned, .kilocalorie(), true)
        case .vo2Max: (.vo2Max, HKUnit(from: "ml/kg*min"), false)
        case .bodyWeight: (.bodyMass, .gramUnit(with: .kilo), false)
        }
    }

    // MARK: - Failures

    private static func data(from anchor: HKQueryAnchor) throws -> Data {
        try NSKeyedArchiver.archivedData(withRootObject: anchor, requiringSecureCoding: true)
    }

    private func reading<Value>(_ body: () async throws -> Value) async throws -> Value {
        do {
            return try await body()
        } catch let error as HealthDailyReadError {
            throw error
        } catch {
            throw Self.readError(from: error)
        }
    }

    /// The Health database is encrypted while the phone is locked.
    static func readError(from error: any Error) -> HealthDailyReadError {
        (error as? HKError)?.code == .errorDatabaseInaccessible ? .locked : .failed(error.localizedDescription)
    }
}
