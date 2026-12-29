import XCTest
@testable import WorkoutFlow

/// The file format, day bucketing and sleep rules. All data is made up.
final class HealthDailyDocumentTests: XCTestCase {
    private let calendar = HealthDailyCalendar(timeZone: TimeZone(identifier: "America/Los_Angeles")!)

    private func at(_ text: String) -> Date {
        let formatter = DateFormatter()
        formatter.calendar = calendar.calendar
        formatter.timeZone = calendar.timeZone
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        return formatter.date(from: text)!
    }

    private func span(_ start: String, _ end: String) -> DateInterval { DateInterval(start: at(start), end: at(end)) }

    private func sleep(_ spans: DateInterval...) -> [String: HealthDailySleep] {
        HealthDailySleep.byWakeDay(asleep: spans, calendar: calendar)
    }

    private func json(_ days: [String], _ readings: HealthDailyReadings, today: String = "2026-12-26") throws -> String {
        let document = HealthDailyDocument(
            month: "2026-11", days: days, today: today, readings: readings, timeZone: calendar.timeZone
        )
        return String(bytes: try document.encoded(), encoding: .utf8)!
    }

    // MARK: - Format

    func testTheWholeFileLooksAsAgreed() throws {
        let readings = HealthDailyReadings(
            sleep: ["2026-11-03": HealthDailySleep(asleepMinutes: 431, bedtime: at("2026-11-02 23:12"), wakeTime: at("2026-11-03 06:48"))],
            values: [
                .restingHeartRate: ["2026-11-03": 58.04], .heartRateVariability: ["2026-11-03": 41.46],
                .steps: ["2026-11-03": 8041.7], .exerciseMinutes: ["2026-11-03": 36], .activeEnergy: ["2026-11-03": 512.44],
            ]
        )
        XCTAssertEqual(try json(["2026-11-03"], readings), """
        {
          "days" : [
            {
              "activeEnergy" : 512.4,
              "bodyWeight" : null,
              "date" : "2026-11-03",
              "exerciseMinutes" : 36,
              "heartRateVariability" : 41.5,
              "partial" : false,
              "restingHeartRate" : 58,
              "sleep" : {
                "asleepMinutes" : 431,
                "bedtime" : "2026-11-02T23:12:00-08:00",
                "wakeTime" : "2026-11-03T06:48:00-08:00"
              },
              "steps" : 8042,
              "timeZone" : "America/Los_Angeles",
              "vo2Max" : null
            }
          ],
          "id" : "2026-11",
          "kind" : "health-daily",
          "schemaVersion" : 1,
          "units" : {
            "activeEnergy" : "kcal",
            "bodyWeight" : "kg",
            "exerciseMinutes" : "min",
            "heartRateVariability" : "ms",
            "restingHeartRate" : "count/min",
            "steps" : "count",
            "vo2Max" : "mL/kg/min"
          }
        }
        """)
    }

    func testSleepIsAnObjectOfNullsWhenThereIsNoSleep() throws {
        let text = try json(["2026-11-03"], HealthDailyReadings())
        let document = try JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any]
        let day = try XCTUnwrap((document?["days"] as? [[String: Any]])?.first)
        let sleep = try XCTUnwrap(day["sleep"] as? [String: Any], "never \"sleep\": null")
        XCTAssertEqual(Set(sleep.keys), ["asleepMinutes", "bedtime", "wakeTime"])
        XCTAssertTrue(sleep.values.allSatisfy { $0 is NSNull })
        XCTAssertEqual(Set(day.keys), Set(["date", "timeZone", "partial"] + HealthDailyMetric.allCases.map(\.rawValue)))
    }

    func testZeroIsWrittenOnlyWhenHealthHoldsAZero() throws {
        let text = try json(["2026-11-03", "2026-11-04", "2026-11-05"], HealthDailyReadings(values: [
            .steps: ["2026-11-03": 0, "2026-11-04": 0.2],
        ]))
        XCTAssertEqual(text.components(separatedBy: "\"steps\" : 0").count - 1, 1)
        XCTAssertEqual(text.components(separatedBy: "\"steps\" : 1").count - 1, 1, "a trace is not a zero")
        XCTAssertEqual(text.components(separatedBy: "\"steps\" : null").count - 1, 1)
    }

    func testOnlyTheDayInProgressIsPartial() throws {
        let text = try json(["2026-11-03", "2026-11-04"], HealthDailyReadings(), today: "2026-11-04")
        XCTAssertEqual(text.components(separatedBy: "\"partial\" : true").count - 1, 1)
    }

    func testTheSameReadingsGiveTheSameBytes() throws {
        let days = calendar.days(inMonth: "2026-11")
        func readings(_ order: [String]) -> HealthDailyReadings {
            var values: [String: Double] = [:]
            for day in order { values[day] = Double(day.suffix(2))! * 1.1 }
            return HealthDailyReadings(values: [.activeEnergy: values, .bodyWeight: values])
        }
        XCTAssertEqual(try json(days, readings(days)), try json(days, readings(days.reversed())))
    }

    // MARK: - Calendar

    func testMonthsKnowTheirOwnLength() {
        XCTAssertEqual(calendar.days(inMonth: "2028-02").count, 29)
        XCTAssertEqual(calendar.days(inMonth: "2026-02").last, "2026-02-28")
        XCTAssertEqual(calendar.months(from: "2025-11-30", through: "2026-02-01"), ["2025-11", "2025-12", "2026-01", "2026-02"])
        XCTAssertEqual(calendar.day("2026-01-01", adding: -1), "2025-12-31")
    }

    func testClockChangeDaysAreListedOnceAndHaveTheirRealLength() {
        for (day, next, hours) in [("2026-03-08", "2026-03-09", 23.0), ("2026-11-01", "2026-11-02", 25.0)] {
            XCTAssertEqual(calendar.day(day, adding: 1), next)
            XCTAssertEqual(calendar.start(ofDay: next).timeIntervalSince(calendar.start(ofDay: day)), hours * 3600)
        }
        XCTAssertEqual(calendar.days(from: "2026-10-31", through: "2026-11-02").count, 3)
        // 23:30 local on the 25-hour day is still that day.
        XCTAssertEqual(calendar.day(of: at("2026-11-01 23:30")), "2026-11-01")
    }

    func testDaysWorkWhereMidnightDoesNotExist() {
        let santiago = HealthDailyCalendar(timeZone: TimeZone(identifier: "America/Santiago")!)
        XCTAssertEqual(santiago.days(from: "2026-09-05", through: "2026-09-07"), ["2026-09-05", "2026-09-06", "2026-09-07"])
        XCTAssertEqual(santiago.day(of: santiago.start(ofDay: "2026-09-06")), "2026-09-06")
    }

    // MARK: - Sleep

    func testSleepAcrossMidnightBelongsToTheWakeDay() {
        let result = sleep(span("2026-11-02 23:00", "2026-11-03 02:00"), span("2026-11-03 02:20", "2026-11-03 07:00"))
        XCTAssertEqual(result, ["2026-11-03": HealthDailySleep(
            asleepMinutes: 460, bedtime: at("2026-11-02 23:00"), wakeTime: at("2026-11-03 07:00")
        )])
    }

    func testANapAddsMinutesButDoesNotMoveBedtime() {
        let result = sleep(span("2026-11-02 23:00", "2026-11-03 06:00"), span("2026-11-03 14:00", "2026-11-03 14:30"))
        XCTAssertEqual(result["2026-11-03"]?.asleepMinutes, 450)
        XCTAssertEqual(result["2026-11-03"]?.wakeTime, at("2026-11-03 06:00"))
    }

    func testOverlappingPhoneAndWatchSleepCountsOnce() {
        let result = sleep(
            span("2026-11-02 23:00", "2026-11-03 06:00"),
            span("2026-11-02 23:30", "2026-11-03 01:00"), span("2026-11-03 01:00", "2026-11-03 06:30")
        )
        XCTAssertEqual(result["2026-11-03"]?.asleepMinutes, 450)
        XCTAssertEqual(result["2026-11-03"]?.bedtime, at("2026-11-02 23:00"))
        XCTAssertEqual(result["2026-11-03"]?.wakeTime, at("2026-11-03 06:30"))
    }

    func testAnHourAwakeStartsANewSleep() {
        let joined = sleep(span("2026-11-03 00:00", "2026-11-03 02:00"), span("2026-11-03 02:59", "2026-11-03 06:00"))
        XCTAssertEqual(joined["2026-11-03"]?.bedtime, at("2026-11-03 00:00"))
        let split = sleep(span("2026-11-03 00:00", "2026-11-03 02:00"), span("2026-11-03 03:00", "2026-11-03 06:00"))
        XCTAssertEqual(split["2026-11-03"]?.bedtime, at("2026-11-03 03:00"), "the longer part is the main sleep")
        XCTAssertEqual(split["2026-11-03"]?.asleepMinutes, 300)
    }

    func testSleepOverAClockChangeIsMeasuredInRealTime() throws {
        let result = sleep(span("2026-10-31 23:00", "2026-11-01 07:00"))
        XCTAssertEqual(result["2026-11-01"]?.asleepMinutes, 9 * 60)
        let text = try json(["2026-11-01"], HealthDailyReadings(sleep: result))
        XCTAssertTrue(text.contains("\"bedtime\" : \"2026-10-31T23:00:00-07:00\""), text)
        XCTAssertTrue(text.contains("\"wakeTime\" : \"2026-11-01T07:00:00-08:00\""), text)
    }

    func testNoAsleepStretchesMeansNoSleep() {
        XCTAssertEqual(sleep(), [:])
    }
}
