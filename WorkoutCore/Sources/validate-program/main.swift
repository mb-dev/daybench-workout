import Foundation
import WorkoutCore

// Validates program and exercise-pack files exactly the way the app does
// when it activates them from GitHub: the given files are laid over the
// built-in content and the whole set goes through `ContentImporter`.
//
//     swift run validate-program [--expect-id <program-id>] <file.json>...
//     swift run validate-program --week-plan <file.json> [--log <folder>]
//     swift run validate-program --workout <file.json> [--log <folder>] [--program <id>]
//
// The athlete's own programs are not built in: they are read from the data
// folder, `--log` or else `~/workout-progress`.
//
// Exit 0 and a summary of each program when the app would accept the
// files; exit 1 and the reason when it would refuse them.

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data(("REFUSED: " + message + "\n").utf8))
    exit(1)
}

var expectedID: String?
var logPath: String?
var paths: [String] = []
var arguments = Array(CommandLine.arguments.dropFirst())
while !arguments.isEmpty {
    let argument = arguments.removeFirst()
    if argument == "--log" {
        guard !arguments.isEmpty else { fail("--log needs a folder") }
        logPath = arguments.removeFirst()
    } else if argument == "--expect-id" {
        guard !arguments.isEmpty else { fail("--expect-id needs a program id") }
        expectedID = arguments.removeFirst()
    } else {
        paths.append(argument)
    }
}
if paths == ["--vocabulary"] {
    // The value lists the JSON Schema is generated from.
    guard let vocabulary = try? ProgramVocabulary.bundled(),
          let data = try? JSONSerialization.data(withJSONObject: vocabulary, options: [.prettyPrinted, .sortedKeys])
    else { fail("the built-in content did not load") }
    print(String(decoding: data, as: UTF8.self))
    exit(0)
}
let dataFolder = DataFolder.open(logPath)
dataFolder?.activate()
if paths.first == "--week-plan" {
    // A week plan (coach notes, days off, slot picks) checked the way the
    // phone checks it on install.
    guard paths.count == 2, let data = try? Data(contentsOf: URL(fileURLWithPath: paths[1])) else {
        fail("usage: swift run validate-program --week-plan <file.json>")
    }
    do {
        let plan = try JSONDecoder().decode(WeekPlan.self, from: data)
        let snapshot = ContentRegistry.shared.snapshot
        try plan.validate(against: snapshot.program(id: plan.programID), lookup: { snapshot.exercisesByID[$0] })
        let notes = plan.days.values.reduce(0) { $0 + ($1.note == nil ? 0 : 1) + $1.slots.values.filter { $0.note != nil }.count }
        print("ACCEPTED: week plan \(plan.id), \(notes) coach notes, days off: \((plan.daysOff ?? [:]).keys.sorted())")
        exit(0)
    } catch let error as WeekPlan.ValidationError {
        fail(error.description)
    } catch {
        fail("\(error)")
    }
}
if paths.first == "--workout" {
    var options = Array(paths.dropFirst())
    var program: String?
    if let index = options.firstIndex(of: "--program") {
        guard index + 1 < options.count else { fail("--program needs a value") }
        program = options[index + 1]
        options.removeSubrange(index...(index + 1))
    }
    guard options.count == 1 else {
        fail("usage: swift run validate-program --workout <file.json> [--log <folder>] [--program <id>]")
    }
    checkWorkout(path: options[0], logPath: logPath, dataFolder: dataFolder, programID: program)
}
guard !paths.isEmpty else {
    fail("usage: swift run validate-program [--expect-id <program-id>] <file.json>...")
}

var files: [ContentActivation.File] = []
for path in paths {
    let url = URL(fileURLWithPath: path)
    guard let data = try? Data(contentsOf: url) else { fail("cannot read \(path)") }
    do {
        _ = try JSONSerialization.jsonObject(with: data)
    } catch {
        fail("\(url.lastPathComponent) is not valid JSON: \(error.localizedDescription)")
    }
    files.append((name: url.lastPathComponent, data: data))
}

let set: ContentSet
do {
    // The files under check stand in for the data folder's copies.
    let held = try dataFolder.map { try BundledContent.files(withDataFolder: $0.url) }
    let merged = held.map { held in
        let names = Set(files.map(\.name))
        let ids = Set(files.compactMap { try? DefinitionHeader(data: $0.data, fileName: $0.name)?.key })
        return files + held.filter { file in
            !names.contains(file.name)
                && !((try? DefinitionHeader(data: file.data, fileName: file.name)?.key).map(ids.contains) ?? false)
        }
    }
    set = try ContentImporter.load(files: merged ?? ContentActivation.mergingBundledFiles(into: files))
} catch let error as ContentValidationError {
    fail(error.description)
} catch {
    fail("\(error)")
}

let decoder = JSONDecoder()
let givenPrograms = files.compactMap { try? decoder.decode(ProgramFile.self, from: $0.data) }
    .filter { $0.kind == ProgramFile.expectedKind }
if let expectedID, !givenPrograms.contains(where: { $0.id == expectedID }) {
    fail("expected a program with id \"\(expectedID)\"; found \(givenPrograms.map(\.id)). "
        + "The id ties the program to logged history and must not change.")
}

let exercises = set.exercisesByID
func name(_ variant: ProgramVariantDTO) -> String {
    let base = exercises[variant.exerciseId]?.name ?? variant.exerciseId
    return variant.grip.map { "\(base) (\($0))" } ?? base
}
func schemeText(_ scheme: SchemeDTO) -> String {
    if let sets = scheme.sets { return sets.map(\.reps).joined(separator: " / ") }
    return scheme.rounds.map { "\($0) x \(scheme.reps)" } ?? scheme.reps
}
func describe(_ item: DayItemDTO, indent: String) {
    if let count = item.count, let inner = item.items {
        print("\(indent)\(count) rounds:")
        inner.forEach { describe($0, indent: indent + "  ") }
        for between in item.betweenRounds ?? [] { describe(between, indent: indent + "  between: ") }
        return
    }
    if let exerciseID = item.exerciseId {
        let seconds = item.seconds.map { " · \($0)s" } ?? ""
        print("\(indent)\(exercises[exerciseID]?.name ?? exerciseID)\(seconds)")
        return
    }
    if let variants = item.variants {
        let label = item.role ?? item.id ?? "slot"
        print("\(indent)\(label): \(variants.map(name).joined(separator: " → "))")
        if let byWave = item.schemeByWave, !byWave.isEmpty {
            let waves = byWave.keys.compactMap(Int.init).sorted()
                .map { "w\($0) \(schemeText(byWave[String($0)]!))" }
            print("\(indent)  \(waves.joined(separator: ", "))")
        } else if let scheme = item.scheme {
            print("\(indent)  \(schemeText(scheme))")
        }
        return
    }
    if let seconds = item.seconds {
        print("\(indent)\(item.type ?? "rest") · \(seconds)s")
    }
}

let weekdays = ["sunday", "monday", "tuesday", "wednesday", "thursday", "friday", "saturday"]
for file in givenPrograms {
    guard let program = set.programs.first(where: { $0.id == file.id }) else { continue }
    print("ACCEPTED: \(program.id) version \(program.version) · \(program.name)")
    let structure = program.periodization
    print("\nWeek")
    for (index, weekday) in weekdays.enumerated() {
        let dayNames = (program.weekdayDayIDs[index + 1] ?? [])
            .map { program.day(id: $0)?.name ?? $0 }
        print("  \(weekday.capitalized): \(dayNames.isEmpty ? "—" : dayNames.joined(separator: " / "))")
    }
    let deload = structure.deloadWeeks.isEmpty ? "none" : structure.deloadWeeks.map(String.init).joined(separator: ", ")
    print("\nCycle: \(structure.wavesPerCycle) waves of \(structure.weeksPerWave) week(s); deload weeks: \(deload)")
    for day in file.days {
        print("\n\(day.name) [\(day.id), \(day.category)]")
        (day.items ?? []).forEach { describe($0, indent: "  ") }
    }
}
if givenPrograms.isEmpty {
    print("ACCEPTED: \(files.map(\.name).joined(separator: ", ")) (\(set.exercises.count) exercises in the full set)")
}
