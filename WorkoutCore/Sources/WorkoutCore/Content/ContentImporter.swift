import Foundation

/// Everything that can be wrong with a definition-file set. Validation
/// is all-or-nothing: one error anywhere and NOTHING imports — a partial
/// content world never exists.
public enum ContentValidationError: Error, Equatable, CustomStringConvertible {
    case unsupportedSchemaVersion(found: Int, supported: Int, file: String)
    case wrongKind(found: String, expected: String, file: String)
    case undecodableFile(name: String, detail: String)
    case malformedRange(String)
    case malformedTempoStep(label: String, context: String)
    case unknownValue(field: String, value: String, context: String)
    case duplicateID(kind: String, id: String)
    case unresolvedExercise(id: String, referencedBy: String)
    case incompleteWeekdayMap(program: String, missing: [String])
    case unknownDay(id: String, referencedBy: String)
    case poolMissingVariants(slot: String, missing: [String])
    case progressingExerciseMissingLoad(id: String)
    case invalidMachineLoad(machine: String, detail: String)
    case noProgramFiles

    public var description: String {
        switch self {
        case .unsupportedSchemaVersion(let found, let supported, let file):
            return "\(file): schema_version \(found) is newer than this app supports (\(supported)) — update the app."
        case .wrongKind(let found, let expected, let file):
            return "\(file): kind \"\(found)\" where \"\(expected)\" was expected."
        case .undecodableFile(let name, let detail):
            return "\(name): not valid JSON for its kind — \(detail)"
        case .malformedRange(let text):
            return "Range \"\(text)\" is not \"lo\" or \"lo-hi\" with lo ≤ hi."
        case .malformedTempoStep(let label, let context):
            return "\(context): tempo step \"\(label)\" needs exactly one of seconds/adjustable/spoken."
        case .unknownValue(let field, let value, let context):
            return "\(context): unknown \(field) \"\(value)\"."
        case .duplicateID(let kind, let id):
            return "Duplicate \(kind) id \"\(id)\"."
        case .unresolvedExercise(let id, let referencedBy):
            return "\(referencedBy) references exercise \"\(id)\", which no pack defines."
        case .incompleteWeekdayMap(let program, let missing):
            return "\(program): schedule.days is missing \(missing.joined(separator: ", "))."
        case .unknownDay(let id, let referencedBy):
            return "\(referencedBy) references day \"\(id)\", which the program does not define."
        case .poolMissingVariants(let slot, let missing):
            return "Slot \(slot): pool must contain every rotation variant — missing \(missing.joined(separator: ", "))."
        case .progressingExerciseMissingLoad(let id):
            return "Exercise \(id): load/assistance progression requires at least one load field."
        case .invalidMachineLoad(let machine, let detail):
            return "Machine \(machine): \(detail)."
        case .noProgramFiles:
            return "No program file found in the content set."
        }
    }
}

/// A validated, decoded content set — programs plus the merged exercise
/// catalog, with its version identity. The only way to get one is
/// through `ContentImporter.load`, so holding a `ContentSet` IS the
/// proof it validated.
public struct ContentSet: Sendable {
    public let programs: [ProgramDefinition]
    public let exercises: [Exercise]
    public let gyms: [Gym]
    public let version: ContentVersion

    public var exercisesByID: [String: Exercise] {
        Dictionary(exercises.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    }
}

/// Decode → cross-validate → hash. One pipeline for every source:
/// bundled resources, a directory on disk, files fetched from GitHub.
public enum ContentImporter {
    /// `files` are (fileName, bytes) pairs — programs and packs are told
    /// apart by their `kind` field, not their path.
    public static func load(files: [(name: String, data: Data)]) throws -> ContentSet {
        struct KindProbe: Codable {
            var schemaVersion: Int
            var kind: String
            enum CodingKeys: String, CodingKey {
                case schemaVersion = "schema_version"
                case kind
            }
        }

        let decoder = JSONDecoder()
        var programFiles: [ProgramFile] = []
        var programFileHashes: [String: String] = [:]
        var packFiles: [ExercisePackFile] = []
        var gyms: [Gym] = []

        for file in files.sorted(by: { $0.name < $1.name }) {
            let probe: KindProbe
            do {
                probe = try decoder.decode(KindProbe.self, from: file.data)
            } catch {
                throw ContentValidationError.undecodableFile(name: file.name, detail: "missing schema_version/kind")
            }
            do {
                switch probe.kind {
                case ProgramFile.expectedKind:
                    guard probe.schemaVersion <= ProgramFile.supportedSchemaVersion else {
                        throw ContentValidationError.unsupportedSchemaVersion(
                            found: probe.schemaVersion,
                            supported: ProgramFile.supportedSchemaVersion,
                            file: file.name
                        )
                    }
                    let programFile = try decoder.decode(ProgramFile.self, from: file.data)
                    programFiles.append(programFile)
                    programFileHashes[programFile.id] = ContentHash.hex(file.data)
                case ExercisePackFile.expectedKind:
                    guard probe.schemaVersion <= ExercisePackFile.supportedSchemaVersion else {
                        throw ContentValidationError.unsupportedSchemaVersion(
                            found: probe.schemaVersion,
                            supported: ExercisePackFile.supportedSchemaVersion,
                            file: file.name
                        )
                    }
                    let packFile = try decoder.decode(ExercisePackFile.self, from: file.data)
                    _ = try DefinitionVersion.declared(packFile.version, context: "pack \(packFile.id)")
                    packFiles.append(packFile)
                case Gym.kind:
                    guard probe.schemaVersion <= Gym.currentSchemaVersion else {
                        throw ContentValidationError.unsupportedSchemaVersion(
                            found: probe.schemaVersion,
                            supported: Gym.currentSchemaVersion,
                            file: file.name
                        )
                    }
                    gyms.append(try decoder.decode(Gym.self, from: file.data))
                // The file gyms replaced; a version activated before them
                // still holds one.
                case "machine-collection":
                    break
                default:
                    throw ContentValidationError.wrongKind(
                        found: probe.kind,
                        expected: "\(ProgramFile.expectedKind)|\(ExercisePackFile.expectedKind)|\(Gym.kind)",
                        file: file.name
                    )
                }
            } catch let error as ContentValidationError {
                throw error
            } catch {
                throw ContentValidationError.undecodableFile(name: file.name, detail: "\(error)")
            }
        }

        guard !programFiles.isEmpty else {
            throw ContentValidationError.noProgramFiles
        }

        // A pack that took over another's exercises leaves any copy of it out.
        let replaced = Set(packFiles.flatMap { $0.replaces ?? [] })
        packFiles.removeAll { replaced.contains($0.id) }

        // Exercises: unique IDs across all packs, then one merged catalog.
        var exercises: [Exercise] = []
        var seenExerciseIDs = Set<String>()
        for pack in packFiles {
            for dto in pack.exercises {
                guard seenExerciseIDs.insert(dto.id).inserted else {
                    throw ContentValidationError.duplicateID(kind: "exercise", id: dto.id)
                }
                exercises.append(try dto.exercise())
            }
        }
        let exerciseIDs = seenExerciseIDs

        for exercise in exercises
        where exercise.load.isEmpty && [.load, .assistance].contains(exercise.progressionType) {
            throw ContentValidationError.progressingExerciseMissingLoad(id: exercise.id)
        }

        let exercisesByID = Dictionary(exercises.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })

        // Gyms: unique ids, valid selectors, and only references to
        // exercises in this same content world.
        var seenGymIDs = Set<String>()
        for gym in gyms {
            guard seenGymIDs.insert(gym.id).inserted else {
                throw ContentValidationError.duplicateID(kind: "gym", id: gym.id)
            }
            var seenMachineIDs = Set<String>()
            for machine in gym.machines {
                guard seenMachineIDs.insert(machine.id).inserted else {
                    throw ContentValidationError.duplicateID(kind: "machine", id: machine.id)
                }
                for exerciseID in machine.exerciseIds where !exerciseIDs.contains(exerciseID) {
                    throw ContentValidationError.unresolvedExercise(
                        id: exerciseID,
                        referencedBy: "machine \(machine.id)"
                    )
                }
                guard !machine.loads.isEmpty else {
                    throw ContentValidationError.invalidMachineLoad(machine: machine.id, detail: "needs at least one load selector")
                }
                for load in machine.loads {
                    guard let loadFieldID = load.loadFieldID else {
                        throw ContentValidationError.invalidMachineLoad(machine: machine.id, detail: "unknown load field \"\(load.field)\"")
                    }
                    guard !load.stackValues.isEmpty,
                          load.stackValues.allSatisfy({ $0 > 0 }),
                          (load.addOnValues ?? []).allSatisfy({ $0 > 0 }) else {
                        throw ContentValidationError.invalidMachineLoad(machine: machine.id, detail: "load values must be positive and the stack cannot be empty")
                    }
                    for exerciseID in machine.exerciseIds {
                        guard exercisesByID[exerciseID]?.load.contains(where: { $0.id == loadFieldID }) == true else {
                            throw ContentValidationError.invalidMachineLoad(
                                machine: machine.id,
                                detail: "exercise \"\(exerciseID)\" does not use load field \"\(load.field)\""
                            )
                        }
                    }
                }
            }
        }

        // Programs: decode days, then cross-check every reference.
        var programs: [ProgramDefinition] = []
        var seenProgramIDs = Set<String>()
        for file in programFiles {
            guard seenProgramIDs.insert(file.id).inserted else {
                throw ContentValidationError.duplicateID(kind: "program", id: file.id)
            }
            var program = try ProgramDefinition(file: file)
            program.contentHash = programFileHashes[file.id]
            try validate(program, against: exerciseIDs, exercisesByID: exercisesByID)
            programs.append(program)
        }

        return ContentSet(
            programs: programs,
            exercises: exercises,
            gyms: gyms,
            version: ContentVersion(files: files)
        )
    }

    private static func validate(
        _ program: ProgramDefinition,
        against exerciseIDs: Set<String>,
        exercisesByID: [String: Exercise]
    ) throws {
        let missingWeekdays = (1...7).filter { program.weekdayDayIDs[$0] == nil }
        guard missingWeekdays.isEmpty else {
            throw ContentValidationError.incompleteWeekdayMap(
                program: program.id,
                missing: missingWeekdays.map { ScheduleDTO.weekdayNames[$0 - 1] }
            )
        }

        var dayIDs = Set<String>()
        for day in program.days {
            guard dayIDs.insert(day.id).inserted else {
                throw ContentValidationError.duplicateID(kind: "day", id: day.id)
            }
        }
        if let visitOrder = program.visitOrder {
            let ordered = [visitOrder.priorityDayID] + visitOrder.bonusDayIDs
            guard !visitOrder.bonusDayIDs.isEmpty, Set(ordered).count == ordered.count else {
                throw ContentValidationError.unknownValue(
                    field: "schedule.visitOrder",
                    value: ordered.joined(separator: ","),
                    context: "\(program.id): needs a priority day and at least one distinct bonus day"
                )
            }
            for dayID in ordered {
                guard let day = program.day(id: dayID) else {
                    throw ContentValidationError.unknownValue(
                        field: "schedule.visitOrder", value: dayID, context: "\(program.id): no such day"
                    )
                }
                guard day.purpose == DayPlan.primaryPurpose, day.category == .strength else {
                    throw ContentValidationError.unknownValue(
                        field: "schedule.visitOrder", value: dayID, context: "\(program.id): must be a primary strength day"
                    )
                }
            }
        }
        try validateDateOverrides(of: program, dayIDs: dayIDs)
        for (weekday, assignedIDs) in program.weekdayDayIDs {
            for dayID in assignedIDs where !dayIDs.contains(dayID) {
                throw ContentValidationError.unknownDay(
                    id: dayID,
                    referencedBy: "\(program.id) schedule.\(ScheduleDTO.weekdayNames[weekday - 1])"
                )
            }
        }
        for pillar in program.pillars {
            for dayID in pillar.dayIds where !dayIDs.contains(dayID) {
                throw ContentValidationError.unknownDay(id: dayID, referencedBy: "\(program.id) pillar \(pillar.name)")
            }
        }
        for tracked in program.trackedRotations where !dayIDs.contains(tracked.dayId) {
            throw ContentValidationError.unknownDay(id: tracked.dayId, referencedBy: "\(program.id) trackedRotations")
        }

        var slotIDs = Set<String>()
        for day in program.days {
            var fixedItemIDs = Set<String>()
            for item in day.items {
                try validate(
                    item,
                    dayID: day.id,
                    exerciseIDs: exerciseIDs,
                    exercisesByID: exercisesByID,
                    slotIDs: &slotIDs,
                    fixedItemIDs: &fixedItemIDs
                )
            }
            if let restStretchID = day.restStretchID, !exerciseIDs.contains(restStretchID) {
                throw ContentValidationError.unresolvedExercise(id: restStretchID, referencedBy: "day \(day.id) restStretch")
            }
        }
    }

    /// Every override names real days, stands in for a day other than
    /// itself, and offers a primary day that is off the weekly schedule and
    /// out of the visit order — an override day that was also scheduled
    /// would count twice.
    private static func validateDateOverrides(of program: ProgramDefinition, dayIDs: Set<String>) throws {
        let scheduledIDs = Set(program.weekdayDayIDs.values.flatMap { $0 })
        let visitIDs = program.visitOrder.map { Set([$0.priorityDayID] + $0.bonusDayIDs) } ?? []
        for (date, override) in program.dateOverrides.sorted(by: { $0.key < $1.key }) {
            let context = "\(program.id) schedule.dateOverrides.\(date)"
            for dayID in [override.dayID, override.replacesDayID] where !dayIDs.contains(dayID) {
                throw ContentValidationError.unknownDay(id: dayID, referencedBy: context)
            }
            guard override.dayID != override.replacesDayID,
                  !scheduledIDs.contains(override.dayID),
                  !visitIDs.contains(override.dayID),
                  program.day(id: override.dayID)?.purpose == DayPlan.primaryPurpose else {
                throw ContentValidationError.unknownValue(
                    field: "schedule.dateOverrides.day",
                    value: override.dayID,
                    context: "\(context): must be a primary day that is not on the weekly schedule or in the visit order, and not the day it replaces"
                )
            }
        }
    }

    private static func validate(
        _ item: DayPlanItem,
        dayID: String,
        exerciseIDs: Set<String>,
        exercisesByID: [String: Exercise],
        slotIDs: inout Set<String>,
        fixedItemIDs: inout Set<String>
    ) throws {
        switch item {
        case .slot(let slot):
            guard slotIDs.insert(slot.rotation.id).inserted else {
                throw ContentValidationError.duplicateID(kind: "slot", id: slot.rotation.id)
            }
            let missing = slot.rotation.variants.filter { !slot.pool.contains($0) }
            guard missing.isEmpty else {
                throw ContentValidationError.poolMissingVariants(slot: slot.rotation.id, missing: missing)
            }
            for exerciseID in slot.pool where !exerciseIDs.contains(exerciseID) {
                throw ContentValidationError.unresolvedExercise(id: exerciseID, referencedBy: "slot \(slot.rotation.id)")
            }
            for (from, to) in slot.deloadVariantByExerciseID {
                for exerciseID in [from, to] where !exerciseIDs.contains(exerciseID) {
                    throw ContentValidationError.unresolvedExercise(id: exerciseID, referencedBy: "slot \(slot.rotation.id) deloadVariants")
                }
            }
        case .exercise(let exercise):
            guard fixedItemIDs.insert(exercise.id).inserted else {
                throw ContentValidationError.duplicateID(kind: "day item", id: "\(dayID).\(exercise.id)")
            }
            try validateFixedExercise(id: exercise.exerciseID, referencedBy: "day \(dayID) item \(exercise.id)", exercisesByID: exercisesByID)
        case .rest(let rest):
            if rest.seconds < 0 {
                throw ContentValidationError.unknownValue(field: "seconds", value: "\(rest.seconds)", context: "day \(dayID) rest")
            }
        case .rounds(let group):
            if group.count < 1 {
                throw ContentValidationError.unknownValue(field: "count", value: "\(group.count)", context: "day \(dayID) rounds")
            }
            for child in group.items + group.betweenRounds {
                try validate(
                    child,
                    dayID: dayID,
                    exerciseIDs: exerciseIDs,
                    exercisesByID: exercisesByID,
                    slotIDs: &slotIDs,
                    fixedItemIDs: &fixedItemIDs
                )
            }
        }
    }

    private static func validateFixedExercise(
        id: String,
        referencedBy: String,
        exercisesByID: [String: Exercise]
    ) throws {
        guard let exercise = exercisesByID[id] else {
            throw ContentValidationError.unresolvedExercise(id: id, referencedBy: referencedBy)
        }
        guard exercise.durationSeconds != nil || exercise.tempo != nil else {
            throw ContentValidationError.unknownValue(field: "exercise", value: id, context: "\(referencedBy) needs durationSeconds or tempo")
        }
    }
}
