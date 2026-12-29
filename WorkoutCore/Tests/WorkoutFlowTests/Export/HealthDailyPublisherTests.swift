import XCTest
@testable import WorkoutFlow

/// Which months are read and sent, and when. All data is made up.
@MainActor
final class HealthDailyPublisherTests: XCTestCase {
    private final class Clock: @unchecked Sendable {
        var now: Date
        var timeZone = TimeZone(identifier: "America/Los_Angeles")!
        init(_ now: Date) { self.now = now }
    }

    private var folder: URL!
    private var suiteName = ""
    private var defaults: UserDefaults!
    private var health: FakeHealth!
    private var laptop: FakeHealthLaptop!
    private var clock: Clock!
    private var address: String? = "http://100.64.0.1:8787"

    override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory.appending(path: "health-daily-\(UUID().uuidString)")
        suiteName = "health-daily-tests-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
        health = FakeHealth()
        laptop = FakeHealthLaptop()
        clock = Clock(day("2026-12-26", hour: 10))
        address = "http://100.64.0.1:8787"
    }

    override func tearDown() async throws {
        defaults.removePersistentDomain(forName: suiteName)
        try? FileManager.default.removeItem(at: folder)
    }

    private func day(_ day: String, hour: Double = 12) -> Date {
        HealthDailyCalendar(timeZone: TimeZone(identifier: "America/Los_Angeles")!)
            .start(ofDay: day).addingTimeInterval(hour * 3600)
    }

    /// A publisher as after a launch: everything it knows comes from disk.
    private func launch() -> HealthDailyPublisher {
        let clock = clock!
        return HealthDailyPublisher(
            source: health, transport: laptop, stateURL: folder.appending(path: "state.json"), defaults: defaults,
            endpoint: { [unowned self] in self.address.map { ProgressEndpoint(baseURL: $0) } },
            now: { clock.now }, timeZone: { clock.timeZone }
        )
    }

    /// Steps in September, October and December; nothing in November.
    private func seedAndTurnOn() async -> HealthDailyPublisher {
        await health.add(.steps, day("2026-09-10"), nil, 900)
        await health.add(.steps, day("2026-10-10"), nil, 1000)
        await health.add(.steps, day("2026-12-10"), nil, 1200)
        let publisher = launch()
        await publisher.setEnabled(true)
        return publisher
    }

    private func sentMonths() async -> [String] {
        let sent = await laptop.sent
        await laptop.resetSent()
        return sent
    }

    // MARK: - Switch

    func testNothingHappensUntilTheSwitchIsOnAndAnAddressIsSet() async {
        await health.add(.steps, day("2026-12-10"), nil, 5)
        await health.leaveUnanswered()
        let publisher = launch()
        XCTAssertFalse(publisher.isEnabled)
        await publisher.run(mayAsk: true)
        address = nil
        await publisher.setEnabled(true)
        let (sent, asked) = await (sentMonths(), health.asked)
        XCTAssertEqual(sent, [])
        XCTAssertEqual(asked, 0)
    }

    func testTurningItOnAsksForAccessAndTheSwitchIsRemembered() async {
        await health.leaveUnanswered()
        let publisher = await seedAndTurnOn()
        let asked = await health.asked
        XCTAssertEqual(asked, 1)
        XCTAssertEqual(publisher.lastResult?.sent, 4)
        XCTAssertTrue(launch().isEnabled)
    }

    func testIOSIsNotAskedDuringAWorkout() async {
        let publisher = await seedAndTurnOn()
        await health.leaveUnanswered()
        await publisher.run(mayAsk: false)
        var asked = await health.asked
        XCTAssertEqual(asked, 0)
        await publisher.run(mayAsk: true)
        asked = await health.asked
        XCTAssertEqual(asked, 1)
    }

    func testTurningItOffStopsARunAtTheNextMonth() async {
        await health.add(.steps, day("2026-01-10"), nil, 5)
        let publisher = launch()
        await health.duringFirstRead { [weak publisher] _ in await publisher?.setEnabled(false) }
        await publisher.setEnabled(true)
        let sent = await sentMonths()
        XCTAssertLessThanOrEqual(sent.count, 1)
        XCTAssertNil(publisher.lastResult)
        XCTAssertFalse(publisher.isRunning)
    }

    // MARK: - Backfill

    func testBackfillSendsEveryMonthNewestFirstAndEveryDayFromTheFirstWithData() async throws {
        let publisher = await seedAndTurnOn()
        let sent = await sentMonths()
        XCTAssertEqual(sent, ["2026-12", "2026-11", "2026-10", "2026-09"])
        XCTAssertEqual(publisher.lastResult?.summary, "Sent 4 months. Up to date, 4 months on the laptop.")

        let september = try await laptop.listedDays("2026-09")
        XCTAssertEqual(september.first, "2026-09-10")
        XCTAssertEqual(september.last, "2026-09-30")
        let november = try await laptop.listedDays("2026-11")
        XCTAssertEqual(november.count, 30, "a month without data is still listed")
        let december = try await laptop.listedDays("2026-12")
        XCTAssertEqual(december.last, "2026-12-26")
        let empty = try await laptop.value("steps", on: "2026-11-05")
        XCTAssertNil(empty)
        let september10 = try await laptop.value("steps", on: "2026-09-10")
        XCTAssertEqual(september10, 900)
    }

    func testTheFirstDayIsTheWakeDayWhenSleepComesFirst() async throws {
        await health.add(.sleep, day("2026-10-31", hour: 23), day("2026-11-01", hour: 7))
        let publisher = launch()
        await publisher.setEnabled(true)
        let sent = await sentMonths()
        XCTAssertEqual(sent, ["2026-12", "2026-11"], "October has no day with data")
        let first = try await laptop.listedDays("2026-11").first
        XCTAssertEqual(first, "2026-11-01")
    }

    func testClosingTheAppMidwayResumesWhereItStopped() async {
        await health.add(.steps, day("2026-07-10"), nil, 5)
        await laptop.goOffline(after: 2)
        let first = launch()
        await first.setEnabled(true)
        XCTAssertEqual(first.lastResult?.sent, 2)
        XCTAssertEqual(first.lastResult?.remaining, 4)
        XCTAssertTrue(first.lastResult?.summary.contains("4 months to go") ?? false)
        _ = await sentMonths()

        await laptop.comeBack()
        await launch().run(mayAsk: false)
        let sent = await sentMonths()
        XCTAssertEqual(sent, ["2026-10", "2026-09", "2026-08", "2026-07"])
    }

    func testAChangeMadeDuringTheBackfillIsNotMissed() async throws {
        let december = day("2026-12-11")
        await health.duringFirstRead { health in
            // Lands after December was asked for but before it is sent.
            _ = await health.add(.vo2Max, december, nil, 44)
            _ = await health.add(.steps, december, nil, 77)
        }
        let publisher = await seedAndTurnOn()
        await publisher.run(mayAsk: false)
        let steps = try await laptop.value("steps", on: "2026-12-11")
        XCTAssertEqual(steps, 77)
        let vo2Max = try await laptop.value("vo2Max", on: "2026-12-11")
        XCTAssertEqual(vo2Max, 44)
    }

    func testNoDataAtAllSendsNothingAndDoesNotGuessWhy() async {
        let publisher = launch()
        await publisher.setEnabled(true)
        let sent = await sentMonths()
        XCTAssertEqual(sent, [])
        XCTAssertEqual(publisher.lastResult?.summary, "No Apple Health data to send yet.")
    }

    // MARK: - Later changes

    func testNothingIsSentAgainWhenNothingChanged() async {
        let publisher = await seedAndTurnOn()
        _ = await sentMonths()
        await publisher.run(mayAsk: false)
        await launch().run(mayAsk: false)
        let sent = await sentMonths()
        XCTAssertEqual(sent, [])
    }

    func testALateAdditionInAnOldMonthSendsOnlyThatMonth() async throws {
        let publisher = await seedAndTurnOn()
        _ = await sentMonths()
        await health.add(.steps, day("2026-10-12"), nil, 50)
        await publisher.run(mayAsk: false)
        let sent = await sentMonths()
        XCTAssertEqual(sent, ["2026-10"])
        let steps = try await laptop.value("steps", on: "2026-10-12")
        XCTAssertEqual(steps, 50)
    }

    func testADeletionInAnOldMonthSendsOnlyThatMonth() async throws {
        let extra = await health.add(.steps, day("2026-10-15"), nil, 60)
        let publisher = await seedAndTurnOn()
        _ = await sentMonths()
        await health.delete(extra)
        await publisher.run(mayAsk: false)
        let sent = await sentMonths()
        XCTAssertEqual(sent, ["2026-10"])
        let steps = try await laptop.value("steps", on: "2026-10-15")
        XCTAssertNil(steps, "deleted is no data, not zero")
    }

    func testAnEditInAnOldMonthIsADeletionPlusAnAddition() async throws {
        let old = await health.add(.bodyWeight, day("2026-10-15"), nil, 80)
        let publisher = await seedAndTurnOn()
        _ = await sentMonths()
        await health.delete(old)
        await health.add(.bodyWeight, day("2026-10-15"), nil, 81.25)
        await publisher.run(mayAsk: false)
        let sent = await sentMonths()
        XCTAssertEqual(sent, ["2026-10"])
        let weight = try await laptop.value("bodyWeight", on: "2026-10-15")
        XCTAssertEqual(weight, 81.25)
    }

    func testLateSleepOverAMonthEdgeMovesTheNightToTheNextMonth() async throws {
        await health.add(.sleep, day("2026-09-30", hour: 22), day("2026-09-30", hour: 23.5))
        let publisher = await seedAndTurnOn()
        _ = await sentMonths()
        await health.add(.sleep, day("2026-10-01", hour: 0.25), day("2026-10-01", hour: 6))
        await publisher.run(mayAsk: false)
        let sent = await sentMonths()
        XCTAssertEqual(sent, ["2026-10", "2026-09"])
        let night = try await laptop.days("2026-10")["2026-10-01"]?["sleep"] as? [String: Any]
        XCTAssertEqual(night?["asleepMinutes"] as? Int, 435)
        XCTAssertEqual(night?["bedtime"] as? String, "2026-09-30T22:00:00-07:00")
        let before = try await laptop.days("2026-09")["2026-09-30"]?["sleep"] as? [String: Any]
        XCTAssertTrue(before?["asleepMinutes"] is NSNull)
    }

    func testOlderDataFoundLaterExtendsTheFilesBackwards() async throws {
        let publisher = await seedAndTurnOn()
        _ = await sentMonths()
        await health.add(.bodyWeight, day("2026-07-20"), nil, 80)
        await publisher.run(mayAsk: false)
        let sent = await sentMonths()
        XCTAssertEqual(sent, ["2026-09", "2026-08", "2026-07"])
        let september = try await laptop.listedDays("2026-09").count
        XCTAssertEqual(september, 30)
    }

    func testDeletingTheFirstDataEmptiesItsMonth() async throws {
        let first = await health.add(.steps, day("2026-08-10"), nil, 5)
        let publisher = await seedAndTurnOn()
        _ = await sentMonths()
        await health.delete(first)
        await publisher.run(mayAsk: false)
        let sent = await sentMonths()
        XCTAssertEqual(sent, ["2026-09", "2026-08"])
        let august = try await laptop.listedDays("2026-08")
        XCTAssertEqual(august, [])
    }

    func testAMonthLeftWithAPartialDayIsFinishedLater() async throws {
        clock.now = day("2026-10-20", hour: 9)
        await health.add(.steps, day("2026-10-20", hour: 8), nil, 10)
        await launch().setEnabled(true)
        let before = try await laptop.days("2026-10")["2026-10-20"]?["partial"] as? Bool
        XCTAssertEqual(before, true)

        clock.now = day("2026-12-26", hour: 9)
        await launch().run(mayAsk: false)
        let october = try await laptop.days("2026-10")
        XCTAssertEqual(october["2026-10-20"]?["partial"] as? Bool, false)
        XCTAssertEqual(october.count, 12)
    }

    // MARK: - Access

    func testAccessGrantedLaterFillsInTheOldMonths() async throws {
        await health.add(.heartRateVariability, day("2026-10-11"), nil, 40)
        await health.hide([.heartRateVariability])
        let publisher = await seedAndTurnOn()
        _ = await sentMonths()
        await health.hide([])
        await publisher.run(mayAsk: false)
        let sent = await sentMonths()
        XCTAssertEqual(sent, ["2026-10"])
        let variability = try await laptop.value("heartRateVariability", on: "2026-10-11")
        XCTAssertEqual(variability, 40)
    }

    func testWithdrawnAccessDoesNotEmptyOlderMonths() async throws {
        let publisher = await seedAndTurnOn()
        _ = await sentMonths()
        await health.hide(Set(HealthDailyMetric.allCases))
        await publisher.run(mayAsk: false)
        let sent = await sentMonths()
        XCTAssertEqual(sent, ["2026-12"], "only the days every run reads again")
        let september = try await laptop.value("steps", on: "2026-09-10")
        XCTAssertEqual(september, 900)
    }

    func testSharingOnlyRecentDataStartsAtTheFirstWholeDay() async throws {
        await health.share(from: day("2026-11-26", hour: 15))
        await health.add(.steps, day("2026-11-26", hour: 9), nil, 700)
        await health.add(.steps, day("2026-11-26", hour: 16), nil, 300)
        await health.add(.sleep, day("2026-11-26", hour: 22), day("2026-11-27", hour: 6))
        await health.add(.steps, day("2026-11-28"), nil, 900)
        let publisher = await seedAndTurnOn()
        let sent = await sentMonths()
        XCTAssertEqual(sent, ["2026-12", "2026-11"])
        let november = try await laptop.listedDays("2026-11")
        XCTAssertEqual(november, ["2026-11-27", "2026-11-28", "2026-11-29", "2026-11-30"], "never half a day's total")
        XCTAssertTrue(publisher.lastResult?.summary.hasSuffix("on.") ?? false)

        await health.share(from: nil)
        await publisher.run(mayAsk: false)
        let later = await sentMonths()
        XCTAssertEqual(later, ["2026-11", "2026-10", "2026-09"], "the rest follows once it is shared")
        let whole = try await laptop.value("steps", on: "2026-11-26")
        XCTAssertEqual(whole, 1000)
    }

    func testSharingLessLaterLeavesTheMonthsAlreadySentAlone() async throws {
        let extra = await health.add(.steps, day("2026-12-11"), nil, 60)
        let publisher = await seedAndTurnOn()
        _ = await sentMonths()
        await health.share(from: day("2026-11-26", hour: 15))
        await health.delete(extra)
        await publisher.run(mayAsk: false)
        var sent = await sentMonths()
        XCTAssertEqual(sent, ["2026-12"])
        let october = try await laptop.value("steps", on: "2026-10-10")
        XCTAssertEqual(october, 1000)

        await health.share(from: nil)
        await health.add(.steps, day("2026-10-12"), nil, 50)
        await publisher.run(mayAsk: false)
        sent = await sentMonths()
        XCTAssertEqual(sent, ["2026-10"])
    }

    func testGrantingOnlyRecentDataOfARefusedTypeFreezesNothing() async throws {
        await health.add(.heartRateVariability, day("2026-10-11"), nil, 40)
        await health.add(.heartRateVariability, day("2026-12-11"), nil, 42)
        await health.hide([.heartRateVariability])
        let publisher = await seedAndTurnOn()
        _ = await sentMonths()
        await health.hide([])
        await health.share([.heartRateVariability], from: day("2026-11-26", hour: 15))
        await health.add(.steps, day("2026-10-12"), nil, 50)
        await publisher.run(mayAsk: false)
        let sent = await sentMonths()
        XCTAssertEqual(sent, ["2026-12", "2026-10"])
    }

    func testWideningOneTypeDoesNotEmptyAnotherThatIsStillLimited() async throws {
        await health.add(.bodyWeight, day("2026-10-11"), nil, 80)
        let publisher = await seedAndTurnOn()
        let limit = day("2026-11-26", hour: 15)
        await health.share([.steps, .bodyWeight], from: limit)
        await publisher.run(mayAsk: false)
        _ = await sentMonths()
        await health.share([.bodyWeight], from: nil)
        await publisher.run(mayAsk: false)
        let sent = await sentMonths()
        XCTAssertEqual(sent, [])
        let steps = try await laptop.value("steps", on: "2026-10-10")
        XCTAssertEqual(steps, 1000)
    }

    // MARK: - Failures

    func testALockedPhoneChangesNothingAndTheNextRunCatchesUp() async throws {
        let publisher = await seedAndTurnOn()
        _ = await sentMonths()
        await health.add(.steps, day("2026-10-12"), nil, 50)
        // Locked at once, then partway through reading a month.
        for reads in [0, 3] {
            await health.fail(.locked, afterReads: reads)
            await publisher.run(mayAsk: false)
            let sent = await sentMonths()
            XCTAssertEqual(sent, [], "failing after \(reads) reads")
            XCTAssertEqual(
                publisher.lastResult?.failure, "Apple Health can't be read while the phone is locked"
            )
        }
        await health.fail(nil)
        await publisher.run(mayAsk: false)
        let sent = await sentMonths()
        XCTAssertEqual(sent, ["2026-10"])
        let kept = try await laptop.value("steps", on: "2026-12-10")
        XCTAssertEqual(kept, 1200)
    }

    func testAChangeSeenBeforeTheLaptopWentOfflineIsStillSentLater() async {
        let publisher = await seedAndTurnOn()
        _ = await sentMonths()
        await health.add(.steps, day("2026-10-12"), nil, 50)
        await laptop.goOffline(after: 0)
        await publisher.run(mayAsk: false)
        XCTAssertNotNil(publisher.lastResult?.failure)
        await laptop.comeBack()
        await launch().run(mayAsk: false)
        let sent = await sentMonths()
        XCTAssertEqual(sent, ["2026-10"])
    }

    func testAReceiverWithoutTheHealthRouteStopsAfterOneTry() async {
        await laptop.answer(404)
        let publisher = await seedAndTurnOn()
        let sent = await sentMonths()
        XCTAssertEqual(sent.count, 1)
        XCTAssertEqual(publisher.lastResult?.failure, "the laptop's receiver does not take Apple Health yet")
    }

    func testARefusedMonthDoesNotStopTheOthersAndIsTriedAgain() async {
        await laptop.answer(400)
        let publisher = await seedAndTurnOn()
        XCTAssertEqual(publisher.lastResult?.rejected, 4)
        _ = await sentMonths()
        await laptop.answer(201)
        await publisher.run(mayAsk: false)
        let sent = await sentMonths()
        XCTAssertEqual(sent.count, 4)
    }

    // MARK: - Address

    func testADifferentAddressStartsFromNothingAcknowledged() async {
        let publisher = await seedAndTurnOn()
        _ = await sentMonths()
        address = "http://100.64.0.2:8787"
        await publisher.run(mayAsk: false)
        let (sent, hosts) = await (sentMonths(), laptop.hosts)
        XCTAssertEqual(sent, ["2026-12", "2026-11", "2026-10", "2026-09"])
        XCTAssertEqual(hosts, ["100.64.0.1", "100.64.0.2"])
    }

    func testResendAllSendsEverythingAgain() async {
        let publisher = await seedAndTurnOn()
        _ = await sentMonths()
        await publisher.run(mayAsk: false, resendAll: true)
        let sent = await sentMonths()
        XCTAssertEqual(sent.count, 4)
    }

    func testTheRememberedStateStaysOutOfBackups() async throws {
        _ = await seedAndTurnOn()
        let values = try folder.appending(path: "state.json").resourceValues(forKeys: [.isExcludedFromBackupKey])
        XCTAssertEqual(values.isExcludedFromBackup, true)
    }
}
