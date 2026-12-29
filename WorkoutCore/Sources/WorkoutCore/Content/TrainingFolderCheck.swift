import Foundation

/// The files that make up someone's training on their computer (`athlete.json`
/// with the programs, packs, gyms, week plans and workouts it goes with),
/// checked together before a phone is offered them. `ContentImporter` says
/// whether each file is well formed; this adds what a phone would otherwise
/// drop or show without a word: a start day that is no date, a program that
/// is not there, equipment the app does not know, a lift the gym cannot do.
public struct TrainingFolderCheck {
    public private(set) var problems: [String] = []
    /// The athlete's programs with their files, in start order.
    public private(set) var programs: [(file: ProgramFile, definition: ProgramDefinition, start: String)] = []
    public private(set) var exercisesByID: [String: Exercise] = [:]

    public init(folder: URL) {
        let set: ContentSet
        do {
            set = try ContentImporter.load(files: BundledContent.files(withDataFolder: folder))
        } catch {
            problems.append((error as? ContentValidationError)?.description ?? "\(error)")
            return
        }
        exercisesByID = set.exercisesByID
        let gyms = Dictionary(set.gyms.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        checkGymFiles(in: folder)

        let athlete: AthleteFile
        do {
            athlete = try JSONDecoder().decode(
                AthleteFile.self, from: Data(contentsOf: folder.appendingPathComponent("athlete.json"))
            )
        } catch {
            problems.append("athlete.json cannot be read: \(error)")
            return
        }
        let usualGym = checkAthlete(athlete, gyms: gyms)
        let files = Self.objects(in: folder.appendingPathComponent("definitions/programs"))
            .compactMap { try? JSONDecoder().decode(ProgramFile.self, from: $0.data) }
        for entry in athlete.programs.sorted(by: { $0.startDate < $1.startDate }) {
            guard let definition = set.programs.first(where: { $0.id == entry.program }) else {
                problems.append("athlete.json starts program \"\(entry.program)\", which is not in definitions/programs.")
                continue
            }
            if let file = files.first(where: { $0.id == entry.program }) {
                programs.append((file, definition, entry.startDate))
            }
            checkPlaces(of: definition, gyms: gyms, usualGym: usualGym)
        }
        checkWeekPlans(in: folder, programs: set.programs, gyms: gyms, usualGym: usualGym)
        checkWorkouts(in: folder, athlete: athlete, programs: set.programs, gyms: gyms)
    }

    // MARK: - Parts

    private static func objects(in folder: URL) -> [(name: String, data: Data)] {
        ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.pathExtension == "json" }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
            .compactMap { url in (try? Data(contentsOf: url)).map { (url.deletingPathExtension().lastPathComponent, $0) } }
    }

    /// The server offers a gym only under its own name, and the app leaves
    /// out equipment it does not know.
    private mutating func checkGymFiles(in folder: URL) {
        for (name, data) in Self.objects(in: folder.appendingPathComponent("gyms")) {
            guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { continue }
            if object["id"] as? String != name {
                problems.append("gyms/\(name).json must be named after its id \"\(object["id"] ?? "")\".")
            }
            for item in object["equipment"] as? [String] ?? [] where Equipment(rawValue: item) == nil {
                let known = Equipment.allCases.map(\.rawValue).joined(separator: ", ")
                problems.append("gyms/\(name).json: the app does not know the equipment \"\(item)\" (it knows \(known)).")
            }
        }
    }

    private mutating func checkAthlete(_ athlete: AthleteFile, gyms: [String: Gym]) -> Gym? {
        if athlete.kind != AthleteFile.kind || athlete.schemaVersion != AthleteFile.currentSchemaVersion {
            problems.append("athlete.json is not a version \(AthleteFile.currentSchemaVersion) athlete file.")
        }
        if athlete.programs.isEmpty { problems.append("athlete.json names no program.") }
        for entry in athlete.programs where entry.start().map({ AthleteFile.Entry.dayText($0) }) != entry.startDate {
            problems.append("athlete.json: start date \"\(entry.startDate)\" is not a yyyy-MM-dd date.")
        }
        guard let id = athlete.usualGym else { return nil }
        guard let gym = gyms[id], gym.deleted != true else {
            problems.append("athlete.json: usual gym \"\(id)\" is not in gyms.")
            return nil
        }
        return gym
    }

    private func gym(for day: DayPlan, gyms: [String: Gym], usualGym: Gym?) -> Gym? {
        day.gymID.flatMap { gyms[$0] } ?? usualGym
    }

    private mutating func checkPlaces(of program: ProgramDefinition, gyms: [String: Gym], usualGym: Gym?) {
        for day in program.days {
            if let id = day.gymID, gyms[id] == nil {
                problems.append("\(program.id): day \"\(day.id)\" is for gym \"\(id)\", which is not in gyms.")
            }
            guard let gym = gym(for: day, gyms: gyms, usualGym: usualGym) else { continue }
            for slot in day.slots {
                for id in slot.rotation.variants {
                    guard let exercise = exercisesByID[id], !gym.canDo(exercise) else { continue }
                    let needs = exercise.equipment.map(\.rawValue).joined(separator: ", ")
                    problems.append("\(program.id): \(exercise.name) (\(slot.rotation.id)) cannot be done at \(gym.name); it needs \(needs).")
                }
            }
        }
    }

    private mutating func checkWeekPlans(
        in folder: URL, programs: [ProgramDefinition], gyms: [String: Gym], usualGym: Gym?
    ) {
        for (name, data) in Self.objects(in: folder.appendingPathComponent("week-plans")) {
            do {
                let plan = try JSONDecoder().decode(WeekPlan.self, from: data)
                let program = programs.first { $0.id == plan.programID }
                try plan.validate(against: program, lookup: { exercisesByID[$0] })
                for (dayID, assignment) in plan.days.sorted(by: { $0.key < $1.key }) {
                    guard let day = program?.day(id: dayID),
                          let gym = gym(for: day, gyms: gyms, usualGym: usualGym) else { continue }
                    for (slotID, slot) in assignment.slots.sorted(by: { $0.key < $1.key }) {
                        let planned = day.slots.first { $0.rotation.id == slotID }?.rotation.variants ?? []
                        let moves = (slot.exerciseID.map { [$0] } ?? planned).compactMap { exercisesByID[$0] }
                        if slot.exerciseID != nil, let move = moves.first, !gym.canDo(move) {
                            problems.append("week-plans/\(name).json: \(move.name) (\(slotID)) cannot be done at \(gym.name).")
                        }
                        guard let load = slot.load, let fieldID = load.loadFieldID else { continue }
                        let fits = moves.contains { move in
                            guard move.loadFieldIDs.contains(fieldID) else { return false }
                            guard let options = gym.loadOptions(for: move, fieldID: fieldID, unit: load.unit) else { return true }
                            return options.contains { abs($0 - load.value) < 0.01 }
                        }
                        if !fits {
                            problems.append(
                                "week-plans/\(name).json: \(gym.name) cannot load "
                                    + "\(Format.compact(load.value)) \(load.unit.label) for \(slotID)."
                            )
                        }
                    }
                }
            } catch {
                problems.append("week-plans/\(name).json: \((error as? WeekPlan.ValidationError)?.description ?? "\(error)")")
            }
        }
    }

    private mutating func checkWorkouts(
        in folder: URL, athlete: AthleteFile, programs: [ProgramDefinition], gyms: [String: Gym]
    ) {
        for (name, data) in Self.objects(in: folder.appendingPathComponent("workouts")) {
            do {
                let workout = try JSONDecoder().decode(CoachWorkout.self, from: data)
                // The program in effect on the workout's date.
                let entries = athlete.programs.sorted { $0.startDate < $1.startDate }
                let id = (entries.last { $0.startDate <= workout.date } ?? entries.first)?.program
                try workout.validate(
                    program: programs.first { $0.id == id },
                    fileName: name,
                    lookup: { exercisesByID[$0] },
                    gyms: { gyms[$0] }
                )
            } catch {
                problems.append("workouts/\(name).json: \((error as? CoachWorkout.ValidationError)?.description ?? "\(error)")")
            }
        }
    }
}
