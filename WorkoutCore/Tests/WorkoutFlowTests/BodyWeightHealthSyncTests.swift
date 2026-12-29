import XCTest
@testable import WorkoutFlow
@testable import WorkoutCore

/// Task #24 — Apple Health bodyMass sync. These test the pure decision
/// layer (`BodyWeightHealthSyncEngine`, `bodyWeightSummary`) that
/// `BodyWeightHealthKitCoordinator` (WorkoutApp, untestable here without a
/// real `HKHealthStore`) delegates every dedup/filter/write-back/math
/// decision to.
final class BodyWeightHealthSyncTests: XCTestCase {
    private var utcCalendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }

    private func date(_ year: Int, _ month: Int, _ day: Int) -> Date {
        utcCalendar.date(from: DateComponents(year: year, month: month, day: day, hour: 12))!
    }

    // MARK: - Import filtering (dedup + own-source)

    func testOwnSourceSamplesAreNeverImported() {
        let sample = HealthBodyMassSample(uuid: UUID(), date: date(2026, 1, 1), kilograms: 80, sourceBundleIdentifier: "com.moshechen.workoutapp.WorkoutApp")
        let toImport = BodyWeightHealthSyncEngine.samplesToImport(
            from: [sample],
            ownBundleIdentifier: "com.moshechen.workoutapp.WorkoutApp",
            existingHealthKitUUIDs: []
        )
        XCTAssertTrue(toImport.isEmpty, "a sample this app wrote itself (write-back) must never be re-imported as if it were new external data")
    }

    func testExternalSourceSamplesAreImported() {
        let sample = HealthBodyMassSample(uuid: UUID(), date: date(2026, 1, 1), kilograms: 80, sourceBundleIdentifier: "com.apple.health")
        let toImport = BodyWeightHealthSyncEngine.samplesToImport(
            from: [sample],
            ownBundleIdentifier: "com.moshechen.workoutapp.WorkoutApp",
            existingHealthKitUUIDs: []
        )
        XCTAssertEqual(toImport.count, 1)
    }

    func testAlreadyImportedUUIDIsNotReimported() {
        let uuid = UUID()
        let sample = HealthBodyMassSample(uuid: uuid, date: date(2026, 1, 1), kilograms: 80, sourceBundleIdentifier: "com.apple.health")
        let toImport = BodyWeightHealthSyncEngine.samplesToImport(
            from: [sample],
            ownBundleIdentifier: "com.moshechen.workoutapp.WorkoutApp",
            existingHealthKitUUIDs: [uuid.uuidString]
        )
        XCTAssertTrue(toImport.isEmpty, "a sample whose UUID is already on a local entry must be idempotent against redundant delivery (background delivery, anchor reset)")
    }

    func testMixedBatchOnlyImportsTheGenuinelyNewExternalSample() {
        let alreadyImported = UUID()
        let samples = [
            HealthBodyMassSample(uuid: alreadyImported, date: date(2026, 1, 1), kilograms: 80, sourceBundleIdentifier: "com.apple.health"),
            HealthBodyMassSample(uuid: UUID(), date: date(2026, 1, 2), kilograms: 79.5, sourceBundleIdentifier: "com.moshechen.workoutapp.WorkoutApp"),
            HealthBodyMassSample(uuid: UUID(), date: date(2026, 1, 3), kilograms: 79, sourceBundleIdentifier: "com.apple.health"),
        ]
        let toImport = BodyWeightHealthSyncEngine.samplesToImport(
            from: samples,
            ownBundleIdentifier: "com.moshechen.workoutapp.WorkoutApp",
            existingHealthKitUUIDs: [alreadyImported.uuidString]
        )
        XCTAssertEqual(toImport.count, 1)
        XCTAssertEqual(toImport.first?.kilograms, 79)
    }

    // MARK: - Write-back gating

    func testLoggedHereEntryIsPendingWriteBackUntilMarkedComplete() {
        let entry = BodyWeightEntry(date: date(2026, 1, 1), weight: LoggedWeight(value: 80, unit: .kg), source: .loggedHere)
        XCTAssertEqual(BodyWeightHealthSyncEngine.entriesPendingWriteBack([entry]).count, 1)

        entry.healthKitWriteBackComplete = true
        XCTAssertTrue(BodyWeightHealthSyncEngine.entriesPendingWriteBack([entry]).isEmpty, "write-back must happen at most once per entry")
    }

    func testHealthSourcedEntryIsNeverAWriteBackCandidate() {
        let entry = BodyWeightEntry(date: date(2026, 1, 1), weight: LoggedWeight(value: 80, unit: .kg), source: .health, healthKitUUID: UUID().uuidString)
        XCTAssertTrue(BodyWeightHealthSyncEngine.entriesPendingWriteBack([entry]).isEmpty, "an entry imported FROM Health must never be written back to it — that would loop")
    }

    // MARK: - Unit conversion

    func testKilogramsConvertToDisplayUnit() {
        let lbWeight = BodyWeightHealthSyncEngine.loggedWeight(fromKilograms: 80, displayUnit: .lbs)
        XCTAssertEqual(lbWeight.unit, .lbs)
        XCTAssertEqual(lbWeight.value, 80 * 2.20462, accuracy: 0.001)

        let kgWeight = BodyWeightHealthSyncEngine.loggedWeight(fromKilograms: 80, displayUnit: .kg)
        XCTAssertEqual(kgWeight.value, 80, accuracy: 0.001)
    }

    // MARK: - Delta-since-start math

    func testDeltaSinceStartComparesCurrentAgainstNearestEntryToProgramStart() {
        let entries = [
            BodyWeightEntry(date: date(2026, 1, 1), weight: LoggedWeight(value: 82, unit: .kg)), // nearest to start
            BodyWeightEntry(date: date(2026, 3, 1), weight: LoggedWeight(value: 80, unit: .kg)), // current
        ]
        let summary = bodyWeightSummary(entries: entries, programStartDate: date(2026, 1, 2), unit: .kg)
        XCTAssertEqual(summary.current?.weight.value, 80)
        XCTAssertEqual(summary.deltaSinceStart ?? .nan, -2, accuracy: 0.001, "80 current - 82 at start = -2")
    }

    func testDeltaSinceStartIsNilWithOnlyOneEntry() {
        let entries = [BodyWeightEntry(date: date(2026, 1, 1), weight: LoggedWeight(value: 80, unit: .kg))]
        let summary = bodyWeightSummary(entries: entries, programStartDate: date(2026, 1, 1), unit: .kg)
        XCTAssertNotNil(summary.current)
        XCTAssertNil(summary.deltaSinceStart, "nothing to compare a single entry against yet")
    }

    func testDeltaSinceStartIsNilWithNoEntries() {
        let summary = bodyWeightSummary(entries: [], programStartDate: date(2026, 1, 1), unit: .kg)
        XCTAssertNil(summary.current)
        XCTAssertNil(summary.deltaSinceStart)
    }

    func testDeltaConvertsUnitsWhenEntriesWereLoggedInADifferentUnit() {
        let entries = [
            BodyWeightEntry(date: date(2026, 1, 1), weight: LoggedWeight(value: 80, unit: .kg)), // ~176.37 lb, nearest to start
            BodyWeightEntry(date: date(2026, 2, 1), weight: LoggedWeight(value: 180, unit: .lbs)), // current
        ]
        let summary = bodyWeightSummary(entries: entries, programStartDate: date(2025, 12, 31), unit: .lbs)
        XCTAssertEqual(summary.deltaSinceStart ?? .nan, 180 - WeightUnit.lbs.fromKg(80), accuracy: 0.001)
    }
}
