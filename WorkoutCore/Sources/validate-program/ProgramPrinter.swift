import WorkoutCore

/// Prints a program the way a person reads it: the week, then each day.
struct ProgramPrinter {
    let exercises: [String: Exercise]

    func show(_ file: ProgramFile, as program: ProgramDefinition) {
        let weekdays = ["sunday", "monday", "tuesday", "wednesday", "thursday", "friday", "saturday"]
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

    private func name(_ variant: ProgramVariantDTO) -> String {
        let base = exercises[variant.exerciseId]?.name ?? variant.exerciseId
        return variant.grip.map { "\(base) (\($0))" } ?? base
    }

    private func schemeText(_ scheme: SchemeDTO) -> String {
        if let sets = scheme.sets { return sets.map(\.reps).joined(separator: " / ") }
        return scheme.rounds.map { "\($0) x \(scheme.reps)" } ?? scheme.reps
    }

    private func describe(_ item: DayItemDTO, indent: String) {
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
}
