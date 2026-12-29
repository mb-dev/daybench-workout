import Foundation
import WorkoutCore

/// A coach workout checked the way the phone checks it on sync, against
/// the built-in content and the data folder's, then printed as the athlete
/// would see it. With `--log`, weights are compared with what was last
/// logged.
func checkWorkout(path: String, logPath: String?, dataFolder: DataFolder?, programID: String?) -> Never {
    let url = URL(fileURLWithPath: (path as NSString).expandingTildeInPath)
    guard let data = try? Data(contentsOf: url) else { fail("cannot read \(path)") }
    let workout: CoachWorkout
    do {
        workout = try JSONDecoder().decode(CoachWorkout.self, from: data)
    } catch {
        fail("\(url.lastPathComponent) is not a readable workout: \(error)")
    }

    let log = logPath.map { URL(fileURLWithPath: ($0 as NSString).expandingTildeInPath) }
    if let log, !FileManager.default.fileExists(atPath: log.path) { fail("no log folder at \(log.path)") }
    let sessions = log.map { jsonObjects(in: $0.appendingPathComponent("sessions")) } ?? []
    let newestFirst = sessions.sorted { ($0["date"] as? String ?? "") > ($1["date"] as? String ?? "") }

    let snapshot = ContentRegistry.shared.snapshot
    // The athlete's gyms, as the computer holds them, over the app's own.
    let athlete = AthleteStore()
    athlete.setUsualGym(id: dataFolder?.athlete?.usualGym)
    let gyms = GymStore(backing: InMemoryGymBacking(), builtIn: { snapshot.gyms }, athlete: athlete)
    gyms.adopt((log.map { jsonObjects(in: $0.appendingPathComponent("gyms")) } ?? []).compactMap { object in
        (try? JSONSerialization.data(withJSONObject: object)).flatMap { try? JSONDecoder().decode(Gym.self, from: $0) }
    })
    let id = programID
        ?? newestFirst.lazy.compactMap { $0["programID"] as? String }.first
        ?? dataFolder?.program(on: workout.day() ?? .now)
        ?? ProgramLibrary.planID
    guard let program = snapshot.program(id: id) else {
        fail("program \"\(id)\" is neither built in nor in the data folder")
    }

    do {
        try workout.validate(
            program: program,
            fileName: url.deletingPathExtension().lastPathComponent,
            lookup: { snapshot.exercisesByID[$0] },
            gyms: { gyms.gym(id: $0) }
        )
    } catch let error as CoachWorkout.ValidationError {
        fail(error.description)
    } catch {
        fail("\(error)")
    }

    guard let date = workout.day() else { fail("bad date") }
    // The program's own session for that date, from stores that touch
    // nothing on this machine.
    let store = ProgramProgressStore(backing: InMemoryProgramProgressBacking())
    store.activePlanID = program.id
    let firstLogged = newestFirst.last { $0["programID"] as? String == program.id }?["date"] as? String
    store.setStartDate(firstLogged.flatMap { ISO8601DateFormatter().date(from: $0) } ?? date, for: program.id)
    let weekPlans = WeekPlanStore(backing: InMemoryWeekPlanBacking())
    for object in log.map({ jsonObjects(in: $0.appendingPathComponent("week-plans")) }) ?? [] {
        guard let data = try? JSONSerialization.data(withJSONObject: object),
              let plan = try? JSONDecoder().decode(WeekPlan.self, from: data),
              plan.programID == program.id else { continue }
        _ = try? weekPlans.install(plan, program: program, now: .distantPast)
    }
    guard let plan = ProgramLibrary.plan(for: workout, on: date, store: store, weekPlans: weekPlans, gyms: gyms) else {
        fail("the workout could not be resolved")
    }

    var folders = [url.deletingLastPathComponent().standardizedFileURL]
    if let log { folders.append(log.appendingPathComponent("workouts").standardizedFileURL) }
    var others: [String: CoachWorkout] = [:]
    for folder in Set(folders) {
        for object in jsonObjects(in: folder) {
            guard let data = try? JSONSerialization.data(withJSONObject: object),
                  let other = try? JSONDecoder().decode(CoachWorkout.self, from: data),
                  other.kind == CoachWorkout.kind else { continue }
            others[other.id] = other
        }
    }

    let warnings = CoachWorkoutReview.warnings(
        for: workout,
        plan: plan,
        lastLogged: lastLogged(in: newestFirst),
        others: others.values.sorted { $0.id < $1.id },
        gym: gyms.gym(id: plan.gymID) ?? gyms.usualGym
    )
    print("ACCEPTED: workout \(workout.id) for program \(program.id)\n")
    print(CoachWorkoutReview.rendering(of: plan, date: workout.date))
    if !warnings.isEmpty {
        print("")
        warnings.forEach { print("WARNING: \($0)") }
    }
    exit(0)
}

private func jsonObjects(in folder: URL) -> [[String: Any]] {
    let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
    return files
        .filter { $0.pathExtension == "json" }
        .sorted { $0.lastPathComponent < $1.lastPathComponent }
        .compactMap { (try? Data(contentsOf: $0)).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } }
}

/// Per move and load field, the heaviest weight of the newest session that
/// logged it (the lightest, for assistance).
private func lastLogged(in newestFirst: [[String: Any]]) -> [String: [String: CoachWorkoutReview.LastLoad]] {
    var result: [String: [String: CoachWorkoutReview.LastLoad]] = [:]
    for session in newestFirst {
        var inSession: [String: [String: CoachWorkoutReview.LastLoad]] = [:]
        for set in session["sets"] as? [[String: Any]] ?? [] {
            guard let move = set["exerciseID"] as? String else { continue }
            for field in set["fields"] as? [[String: Any]] ?? [] {
                guard let fieldID = field["id"] as? String,
                      let weight = field["weightValue"] as? [String: Any],
                      let value = weight["value"] as? Double,
                      let unit = (weight["unit"] as? String).flatMap(WeightUnit.init(rawValue:)) else { continue }
                if let held = inSession[move]?[fieldID] {
                    let isHarder = fieldID == LoggedSetField.assistanceLoadID
                        ? unit.toKg(value) < held.unit.toKg(held.value)
                        : unit.toKg(value) > held.unit.toKg(held.value)
                    if !isHarder { continue }
                }
                inSession[move, default: [:]][fieldID] = CoachWorkoutReview.LastLoad(value: value, unit: unit)
            }
        }
        for (move, fields) in inSession {
            for (fieldID, load) in fields where result[move]?[fieldID] == nil {
                result[move, default: [:]][fieldID] = load
            }
        }
    }
    return result
}
