import Foundation
import XCTest
@testable import WorkoutCore
@testable import WorkoutFlow

/// "Same plan": what every installed program resolves to on every date of its
/// year, at the usual gym and at home, with the load choices offered. A saved
/// copy lives outside the repository; a change that moves definitions or
/// equipment around must leave it identical.
///
///     WORKOUT_PLAN_BASELINE=<folder> swift test --filter PlanBaselineTests
///
/// Add `WORKOUT_PLAN_BASELINE_WRITE=1` to save a new copy. Skipped when no
/// folder is named.
@MainActor
final class PlanBaselineTests: XCTestCase {
    private struct Manifest: Codable {
        /// `yyyy-MM-dd` each program's year starts on.
        var anchors: [String: String]
        var homeEquipment: [String]
        var unit: String
    }

    private struct Dump: Codable, Equatable {
        struct Day: Codable, Equatable {
            var plan: String
            var home: String
        }
        struct DateEntry: Codable, Equatable {
            var scheduled: String
            var days: [String: Day]
        }
        var dates: [String: DateEntry]
        /// Plan JSON by hash.
        var plans: [String: String]
        /// Load choices by exercise, then place.
        var loads: [String: [String: String]]
    }

    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        calendar.firstWeekday = 2
        return calendar
    }

    func testEveryDateResolvesAsSaved() throws {
        let environment = ProcessInfo.processInfo.environment
        guard let path = environment["WORKOUT_PLAN_BASELINE"] else {
            throw XCTSkip("WORKOUT_PLAN_BASELINE is not set")
        }
        let folder = URL(fileURLWithPath: path, isDirectory: true)
        let writing = environment["WORKOUT_PLAN_BASELINE_WRITE"] == "1"
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .prettyPrinted]
        let manifestURL = folder.appendingPathComponent("manifest.json")

        let manifest: Manifest
        if writing {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let saved = (try? Data(contentsOf: manifestURL))
                .flatMap { try? JSONDecoder().decode(Manifest.self, from: $0) }
            var anchors: [String: String] = [:]
            for program in ContentRegistry.shared.snapshot.programs {
                anchors[program.id] = saved?.anchors[program.id] ?? "2026-01-05"
            }
            manifest = Manifest(
                anchors: anchors,
                homeEquipment: (environment["WORKOUT_HOME_EQUIPMENT"] ?? "dumbbell,kettlebell,plate,rings")
                    .split(separator: ",").map(String.init),
                unit: WeightUnit.current.rawValue
            )
            try encoder.encode(manifest).write(to: manifestURL)
        } else {
            manifest = try JSONDecoder().decode(Manifest.self, from: Data(contentsOf: manifestURL))
        }
        XCTAssertEqual(WeightUnit.current.rawValue, manifest.unit, "run with the unit the baseline was saved in")

        // Home as the old home-equipment switches carry over to it.
        let home = Gym(id: Gym.homeID, name: "Home", equipment: manifest.homeEquipment.compactMap(Equipment.init(rawValue:)))

        for (programID, anchor) in manifest.anchors.sorted(by: { $0.key < $1.key }) {
            let dump = try dump(programID: programID, anchor: anchor, home: home)
            let url = folder.appendingPathComponent("\(programID).json")
            if writing {
                try encoder.encode(dump).write(to: url)
            } else {
                let saved = try JSONDecoder().decode(Dump.self, from: Data(contentsOf: url))
                report(dump, against: saved, programID: programID)
            }
        }
    }

    private func report(_ now: Dump, against saved: Dump, programID: String) {
        var differences: [String] = []
        for date in Set(now.dates.keys).union(saved.dates.keys).sorted() {
            let old = saved.dates[date]
            let new = now.dates[date]
            if old?.scheduled != new?.scheduled { differences.append("\(date): scheduled day") }
            for day in Set(old?.days.keys.map { $0 } ?? []).union(new?.days.keys.map { $0 } ?? []).sorted() {
                if old?.days[day]?.plan != new?.days[day]?.plan { differences.append("\(date) \(day): plan") }
                if old?.days[day]?.home != new?.days[day]?.home { differences.append("\(date) \(day): plan at home") }
            }
        }
        for exercise in Set(now.loads.keys).union(saved.loads.keys).sorted() {
            for place in ["gym", "home"] where now.loads[exercise]?[place] != saved.loads[exercise]?[place] {
                differences.append("\(exercise) at \(place): load choices")
            }
        }
        XCTAssertTrue(
            differences.isEmpty,
            "\(programID): \(differences.count) differences, first \(differences.prefix(20))"
        )
    }

    private func dump(programID: String, anchor: String, home: Gym) throws -> Dump {
        let parts = anchor.split(separator: "-").compactMap { Int($0) }
        let start = try XCTUnwrap(calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2])))
        let driver = ScenarioDriver(anchorDate: start, calendar: calendar, programID: programID)
        driver.gyms.save(home)
        let program = try XCTUnwrap(ContentRegistry.shared.snapshot.program(id: programID))
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]

        var dump = Dump(dates: [:], plans: [:], loads: [:])
        var items: [String: PlannedItem] = [:]
        func keep(_ plan: SessionPlan) throws -> String {
            var plan = plan
            plan.gymID = nil
            let data = try encoder.encode(plan)
            let hash = ContentHash.hex(data)
            dump.plans[hash] = String(decoding: data, as: UTF8.self)
            for item in plan.items {
                for id in item.swapPool + [item.exerciseID].compactMap({ $0 }) where items[id] == nil {
                    items[id] = item
                }
            }
            return hash
        }

        for offset in 0..<364 {
            let date = try XCTUnwrap(calendar.date(byAdding: .day, value: offset, to: start))
            let key = WorkoutOccurrenceOverrideStore.dateKey(for: date, calendar: calendar)
            let scheduled = ProgramLibrary.scheduledDay(
                on: date, calendar: calendar, store: driver.programStore, weekPlans: nil, moves: nil, coach: nil
            )
            var entry = Dump.DateEntry(scheduled: scheduled?.id ?? "", days: [:])
            for day in program.days {
                let plan = try XCTUnwrap(ProgramLibrary.plan(
                    dayID: day.id, on: date, calendar: calendar, store: driver.programStore,
                    weekPlans: nil, overrides: nil, moves: nil, coach: nil
                ))
                entry.days[day.id] = Dump.Day(plan: try keep(plan), home: try keep(plan.adapted(to: home, day: day)))
            }
            dump.dates[key] = entry
        }

        for (id, item) in items {
            guard let exercise = Catalog.exercise(id: id) else { continue }
            let usual = driver.gyms.usualGym
            driver.engine.targets.gym = { usual }
            let atGym = loadChoices(for: exercise, item: item, driver: driver)
            driver.engine.targets.gym = { home }
            dump.loads[id] = [
                "gym": atGym,
                "home": home.canDo(exercise) ? loadChoices(for: exercise, item: item, driver: driver) : "not possible",
            ]
        }
        return dump
    }

    /// Everything that decides which weights are offered for one exercise.
    private func loadChoices(for exercise: Exercise, item: PlannedItem, driver: ScenarioDriver) -> String {
        var item = item
        if item.exerciseID != exercise.id {
            item.exerciseID = exercise.id
            item.loadOverride = nil
        }
        let input = driver.engine.targets.progressionInput(for: item, exercise: exercise)
        var lines = [
            "options \(input.loadOptions ?? [])",
            "step \(input.loadStep) round \(input.roundLoadStep) minimum \(input.minimumLoad)",
            "ramp \(input.minimumRampStep.map(String.init(describing:)) ?? "-")",
        ]
        let gym = driver.engine.targets.gym()
        for field in exercise.load {
            let options = gym.machines(forExerciseID: exercise.id)
                .lazy.compactMap { $0.loadOptions(fieldID: field.id, in: field.unit) }.first
            lines.append("machine \(field.id) \(options ?? [])")
        }
        if exercise.equipment.contains(.barbell), let bar = gym.barInventory(for: exercise.id, unit: .lbs) {
            lines.append("bar \(bar.barWeight) plates \(bar.plates)")
        }
        return lines.joined(separator: "; ")
    }
}
