import SwiftData
import WorkoutCore
import XCTest
@testable import WorkoutFlow

@MainActor
final class SessionExportTests: XCTestCase {
    private func makeContext() -> ModelContext {
        ModelContext(makeInMemoryModelContainer())
    }

    func testSetsJoinToTheirSlotAndSessionCarriesItsOwnTargets() throws {
        let context = makeContext()
        let session = ExportFixtures.insertSession(id: "s1", in: context, sets: [
            ExportFixtures.set(id: "a", at: 10, plannedItemID: "item-squat"),
            ExportFixtures.set(id: "b", at: 20, plannedItemID: "item-row", exerciseID: "cable-row"),
        ])
        ExportFixtures.insertSession(id: "s2", in: context, startedAt: 86_400, sets: [])
        let mine = SessionTargetSnapshot(
            sessionID: "s1", plannedItemID: "item-squat", exerciseID: "barbell-back-squat",
            loadValue: 102.5, effortValue: 5, loadFieldID: LoggedSetField.totalLoadID,
            loadUnit: .kg, effortUnitLabel: "reps", source: .doubleProgression
        )
        let other = SessionTargetSnapshot(
            sessionID: "s2", plannedItemID: "item-squat", exerciseID: "barbell-back-squat",
            loadValue: 50, effortValue: 5, loadFieldID: nil,
            loadUnit: .kg, effortUnitLabel: "reps", source: .empty
        )

        let export = SessionExport.make(session: session, targets: [other, mine])

        XCTAssertEqual(export.sets.map(\.slotID), ["mon-a1", "mon-a2"])
        XCTAssertEqual(export.sets[1].exerciseID, "cable-row", "the logged exercise is kept even when it differs from the plan's")
        XCTAssertEqual(export.targets.map(\.plannedItemID), ["item-squat"], "another session's targets must not leak in")
        XCTAssertEqual(export.targets.first?.slotID, "mon-a1")
        XCTAssertEqual(export.targets.first?.loadValue, 102.5)
        XCTAssertEqual(export.dayID, "priority-a", "the session's planID is exported as dayID")
        XCTAssertEqual(export.planItems?.map(\.id), ["item-squat", "item-row"])
    }

    func testWatchConnectionLogRidesWithItsSession() throws {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("watch-log-\(UUID().uuidString).json")
        let store = WatchConnectionLogStore(url: url)
        let start = Date(timeIntervalSince1970: 1_000)
        var log = WatchConnectionLog(startedAt: start)
        log.launchAttempts = 2
        log.automaticRetries = 1
        log.launchTimeouts = 1
        log.observeReading(at: start.addingTimeInterval(21))
        log.observeReading(at: start.addingTimeInterval(90))
        log.observeSecond(freshness: .acquiring)
        log.observeSecond(freshness: .recent)
        log.observeSecond(freshness: .delayed)
        log.observeSecond(freshness: .unavailable)
        store.save(log, for: "s1")

        XCTAssertEqual(log.secondsToFirstReading, 21, "only the first reading sets it")
        XCTAssertEqual([log.secondsRecent, log.secondsDelayed, log.secondsWithoutReading], [1, 1, 2])

        let context = makeContext()
        let logged = ExportFixtures.insertSession(id: "s1", in: context, sets: [])
        let other = ExportFixtures.insertSession(id: "s2", in: context, startedAt: 86_400, sets: [])
        XCTAssertEqual(SessionExport.make(session: logged, targets: [], connectionLogs: store).watchConnection, log)
        XCTAssertNil(SessionExport.make(session: other, targets: [], connectionLogs: store).watchConnection)
        try? FileManager.default.removeItem(at: url)
    }

    func testUnjoinableSetsHaveNilSlotButAreStillExported() {
        let context = makeContext()
        let session = ExportFixtures.insertSession(id: "s1", in: context, sets: [
            ExportFixtures.set(id: "legacy", at: 10, plannedItemID: nil),
            ExportFixtures.set(id: "orphan", at: 20, plannedItemID: "item-that-was-swapped-out"),
        ])

        let export = SessionExport.make(session: session, targets: [])

        XCTAssertEqual(export.sets.count, 2)
        XCTAssertEqual(export.sets.map(\.slotID), [nil, nil])
        XCTAssertEqual(export.sets[1].plannedItemID, "item-that-was-swapped-out")
    }

    func testSessionWithoutPlanFallsBackToItsOwnFields() {
        let context = makeContext()
        let session = ExportFixtures.insertSession(id: "s1", in: context, plan: nil, sets: [
            ExportFixtures.set(id: "a", at: 10, plannedItemID: "item-squat"),
        ])

        let export = SessionExport.make(session: session, targets: [])

        XCTAssertNil(export.planItems)
        XCTAssertNil(export.purpose)
        XCTAssertEqual(export.dayName, "Legacy Day")
        XCTAssertEqual(export.dayID, "legacy-day")
        XCTAssertNil(export.sets.first?.slotID, "with no plan there is nothing to join to")
    }

    func testFetchExportsOnlyClosedSessionsAndStandaloneCardio() throws {
        let context = makeContext()
        ExportFixtures.insertSession(id: "closed", in: context, sets: [])
        ExportFixtures.insertSession(id: "in-flight", in: context, startedAt: 100, isComplete: false, sets: [])
        let attached = CardioSessionLog(date: ExportFixtures.at(5), planID: "ride", workoutName: "Ride")
        attached.id = "attached"
        let standalone = CardioSessionLog(date: ExportFixtures.at(6), planID: "ride", workoutName: "Ride")
        standalone.id = "standalone"
        let closed = try XCTUnwrap(try context.fetch(FetchDescriptor<WorkoutSession>()).first { $0.id == "closed" })
        attached.session = closed
        closed.cardioLogs.append(attached)
        context.insert(attached)
        context.insert(standalone)
        context.insert(BodyWeightEntry(date: ExportFixtures.at(7), weight: LoggedWeight(value: 80, unit: .kg)))
        try context.save()

        let bundle = try ExportBundle.fetch(from: context)

        XCTAssertEqual(bundle.sessions.map(\.id), ["closed"])
        XCTAssertEqual(bundle.sessions.first?.cardioLogs.map(\.id), ["attached"])
        XCTAssertEqual(bundle.cardioLogs.map(\.id), ["standalone"])
        XCTAssertEqual(bundle.bodyWeights.count, 1)
        XCTAssertEqual(try bundle.documents().map(\.kind), [.sessions, .cardio, .bodyweight])
    }

    func testEncodingIsByteStableRegardlessOfInsertionOrder() throws {
        func documentBytes(insertionOrder: [String]) throws -> Data {
            let context = makeContext()
            let times: [String: TimeInterval] = ["a": 10, "b": 20]
            let sets = insertionOrder.map {
                ExportFixtures.set(id: $0, at: times[$0]!, plannedItemID: "item-squat")
            }
            ExportFixtures.insertSession(id: "s1", in: context, sets: sets)
            return try XCTUnwrap(try ExportBundle.fetch(from: context).documents().first).data
        }

        let forward = try documentBytes(insertionOrder: ["a", "b"])
        XCTAssertEqual(forward, try documentBytes(insertionOrder: ["a", "b"]))
        XCTAssertEqual(forward, try documentBytes(insertionOrder: ["b", "a"]))
    }

    func testEncodedDatesCarryAnExplicitTimeZone() throws {
        let context = makeContext()
        ExportFixtures.insertSession(id: "s1", in: context, sets: [])
        let data = try XCTUnwrap(try ExportBundle.fetch(from: context).documents().first).data
        let json = try XCTUnwrap(String(data: data, encoding: .utf8))
        XCTAssertTrue(json.contains("\"date\" : \"2026-11-06T21:20:00Z\""), json)
    }

    func testDocumentsDecodeBackToTheSameValues() throws {
        let context = makeContext()
        ExportFixtures.insertSession(id: "s1", in: context, sets: [
            ExportFixtures.set(id: "a", at: 10, plannedItemID: "item-squat"),
        ])
        let session = try XCTUnwrap(try ExportBundle.fetch(from: context).sessions.first)

        let decoded = try ExportCoding.decode(SessionExport.self, from: ExportCoding.encode(session))

        XCTAssertEqual(decoded, session)
        XCTAssertEqual(decoded.schemaVersion, ExportCoding.schemaVersion)
    }

    func testChangingASessionChangesItsHash() throws {
        let context = makeContext()
        let session = ExportFixtures.insertSession(id: "s1", in: context, sets: [])
        let before = try XCTUnwrap(try ExportBundle.fetch(from: context).documents().first).sha256
        session.note = "edited after the fact"
        let after = try XCTUnwrap(try ExportBundle.fetch(from: context).documents().first).sha256
        XCTAssertNotEqual(before, after)
    }
}
