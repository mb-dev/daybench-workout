import Foundation

/// The exercise-pack file format — the "definitions are files" half of
/// the Obsidian split, for content. Hand-written DTOs with documented,
/// human-writable field names (never Swift's synthesized encodings).
/// Every field has a runtime consumer; unknown keys in a file are
/// ignored. Mapping runs BOTH directions: decode builds runtime
/// `Exercise` values; encode serializes them back out (equivalence tests
/// round-trip it).
public struct ExercisePackFile: Codable, Equatable, Sendable {
    public var schemaVersion: Int
    public var kind: String
    public var id: String
    /// Dotted-number edition of this file ("1.1"); `nil` is "1". See
    /// `DefinitionVersion`.
    public var version: String?
    /// Ids of packs this one takes over.
    public var replaces: [String]?
    public var exercises: [ExerciseFileDTO]

    public static let expectedKind = "exercise-pack"
    public static let supportedSchemaVersion = 2

    enum CodingKeys: String, CodingKey {
        case schemaVersion = "schema_version"
        case kind, id, version, replaces, exercises
    }

    public init(id: String, version: String? = nil, exercises: [ExerciseFileDTO]) {
        self.schemaVersion = Self.supportedSchemaVersion
        self.kind = Self.expectedKind
        self.id = id
        self.version = version
        self.exercises = exercises
    }
}

public struct ExerciseFileDTO: Codable, Equatable, Sendable {
    public var id: String
    public var name: String
    public var patternId: String?
    public var pattern: String
    public var category: String
    public var equipment: [String]?
    public var movesBodyweight: Bool?
    public var demoUrl: String?
    public var howTo: String?
    public var authorNote: String?
    public var cue: String?
    public var notePrompt: String?
    public var effortUnit: String?
    public var progressionType: String?
    public var load: [LoadFieldDTO]?
    public var progressionOptions: [ProgressionOptionDTO]?
    public var tempo: TempoDTO?
    public var durationSeconds: Int?
    public var targetHeartRate: String?
    public var targetCadence: String?
    public var targetWatts: String?
    public var metrics: [String]?
    public var sides: String?
    public var measurement: MeasurementDTO?
    public var setRange: String?
    public var evidence: EvidenceDTO
    public var roundVariations: [String]?
    /// A `BodyRegion` raw value; unknown values fail validation.
    public var region: String?
    public var benchmark: ExerciseBenchmark?
}

/// A load field by semantic name — `"total"`, `"added"`, `"iron"`,
/// `"air"`, `"assistance"` — mapping to the `ExerciseLoadInput`
/// factories. Unit is deliberately NOT in the file: it resolves to
/// `WeightUnit.current` at decode, preserving locale behavior.
public struct LoadFieldDTO: Codable, Equatable, Sendable {
    public var field: String
    public var step: Double?
    public var optional: Bool?

    public init(field: String, step: Double? = nil, optional: Bool? = nil) {
        self.field = field
        self.step = step
        self.optional = optional
    }
}

public struct ProgressionOptionDTO: Codable, Equatable, Sendable {
    public var id: String
    public var label: String
    public var load: LoadFieldDTO?

    public init(id: String, label: String, load: LoadFieldDTO? = nil) {
        self.id = id
        self.label = label
        self.load = load
    }
}

public struct TempoDTO: Codable, Equatable, Sendable {
    public var steps: [TempoStepDTO]
    public var repetitions: Int
    public var repRange: String?
}

/// Exactly one of `seconds` / `adjustable` / `spoken` per step.
public struct TempoStepDTO: Codable, Equatable, Sendable {
    public var label: String
    public var seconds: Int?
    public var adjustable: String?
    public var spoken: Bool?
    public var betweenRepsOnly: Bool?
    /// Fixed steps only: lines spoken once, `after` seconds into the step.
    public var callouts: [TempoCalloutDTO]?
}

public struct TempoCalloutDTO: Codable, Equatable, Sendable {
    public var after: Int
    public var say: String
}

public struct MeasurementDTO: Codable, Equatable, Sendable {
    public var id: String?
    public var label: String
    public var unit: String
    public var prompt: String
    /// Numeric min/max, not a "lo-hi" string — measurement ranges can be
    /// negative ("-24" would make the string form ambiguous).
    public var min: Double
    public var max: Double
    public var higherIsBetter: Bool?
    public var step: Double?
    public var minLabel: String?
    public var maxLabel: String?
    public var everySession: Bool?
}

public struct EvidenceDTO: Codable, Equatable, Sendable {
    public var usefulness: Int
    public var functionalArea: String
    public var programRole: String
    public var station: String
    public var sources: [String]
    public var trackingRule: String

    public init(
        usefulness: Int,
        functionalArea: String,
        programRole: String,
        station: String,
        sources: [String],
        trackingRule: String
    ) {
        self.usefulness = usefulness
        self.functionalArea = functionalArea
        self.programRole = programRole
        self.station = station
        self.sources = sources
        self.trackingRule = trackingRule
    }
}

// MARK: - Range strings

/// `"4-6"` / `"5"` ⇄ `ClosedRange<Int>` — the file format's one range
/// spelling for positive integer ranges (reps, HR, cadence, watts,
/// set ranges).
public enum RangeText {
    public static func parse(_ text: String) throws -> ClosedRange<Int> {
        let parts = text.split(separator: "-", omittingEmptySubsequences: false)
        if parts.count == 1, let single = Int(parts[0]) {
            return single...single
        }
        guard parts.count == 2, let lo = Int(parts[0]), let hi = Int(parts[1]), lo <= hi else {
            throw ContentValidationError.malformedRange(text)
        }
        return lo...hi
    }

    public static func text(_ range: ClosedRange<Int>) -> String {
        range.lowerBound == range.upperBound ? "\(range.lowerBound)" : "\(range.lowerBound)-\(range.upperBound)"
    }

    /// The same range as screens print it ("8–12"); `text` is the file form.
    public static func display(_ range: ClosedRange<Int>) -> String {
        text(range).replacingOccurrences(of: "-", with: "–")
    }
}

// MARK: - DTO ⇄ runtime mapping

public extension ExerciseFileDTO {
    init(exercise: Exercise) {
        self.id = exercise.id
        self.name = exercise.name
        self.patternId = exercise.patternID == exercise.pattern.slug ? nil : exercise.patternID
        self.pattern = exercise.pattern
        self.category = exercise.category.rawValue.lowercased()
        self.equipment = exercise.equipment.isEmpty ? nil : exercise.equipment.map(\.rawValue)
        self.movesBodyweight = exercise.movesBodyweight ? true : nil
        self.demoUrl = exercise.demoURL
        self.howTo = exercise.howTo
        self.authorNote = exercise.authorNote
        self.cue = exercise.cue
        self.notePrompt = exercise.notePrompt
        self.effortUnit = exercise.effortUnit == .reps ? nil : exercise.effortUnit.rawValue
        self.progressionType = exercise.progressionType == .none ? nil : exercise.progressionType.rawValue
        self.load = exercise.load.isEmpty ? nil : exercise.load.map(LoadFieldDTO.init(input:))
        self.progressionOptions = exercise.progressionOptions.isEmpty
            ? nil
            : exercise.progressionOptions.map(ProgressionOptionDTO.init(option:))
        self.tempo = exercise.tempo.map(TempoDTO.init(tempo:))
        self.durationSeconds = exercise.durationSeconds
        self.targetHeartRate = exercise.target?.heartRateRange.map(RangeText.text)
        self.targetCadence = exercise.target?.cadenceRange.map(RangeText.text)
        self.targetWatts = exercise.target?.wattsRange.map(RangeText.text)
        self.metrics = exercise.metrics.isEmpty ? nil : exercise.metrics.map(\.rawValue)
        self.sides = exercise.sides == .bilateral ? nil : exercise.sides.rawValue
        self.measurement = exercise.measurement.map(MeasurementDTO.init(spec:))
        self.setRange = exercise.setRange.map(RangeText.text)
        self.evidence = EvidenceDTO(evidence: exercise.evidence)
        self.roundVariations = exercise.roundVariations
        self.region = exercise.region?.rawValue
        self.benchmark = exercise.benchmark
    }

    func exercise() throws -> Exercise {
        guard let category = WorkoutCategory(fileValue: category) else {
            throw ContentValidationError.unknownValue(field: "category", value: category, context: id)
        }
        let effort: ExerciseEffortUnit
        if let effortUnit {
            guard let parsed = ExerciseEffortUnit(rawValue: effortUnit) else {
                throw ContentValidationError.unknownValue(field: "effortUnit", value: effortUnit, context: id)
            }
            effort = parsed
        } else {
            effort = .reps
        }
        let sideMode: SideMode
        if let sides {
            guard let parsed = SideMode(rawValue: sides) else {
                throw ContentValidationError.unknownValue(field: "sides", value: sides, context: id)
            }
            sideMode = parsed
        } else {
            sideMode = .bilateral
        }
        let bodyRegion: BodyRegion?
        if let region {
            guard let parsed = BodyRegion(rawValue: region) else {
                throw ContentValidationError.unknownValue(field: "region", value: region, context: id)
            }
            bodyRegion = parsed
        } else {
            bodyRegion = nil
        }
        let progression: ExerciseProgressionType
        if let progressionType {
            guard let parsed = ExerciseProgressionType(rawValue: progressionType) else {
                throw ContentValidationError.unknownValue(field: "progressionType", value: progressionType, context: id)
            }
            progression = parsed
        } else {
            progression = .none
        }
        return Exercise(
            id: id,
            name: name,
            patternID: patternId,
            pattern: pattern,
            category: category,
            equipment: try (equipment ?? []).map { raw in
                guard let value = Equipment(rawValue: raw) else {
                    throw ContentValidationError.unknownValue(field: "equipment", value: raw, context: id)
                }
                return value
            },
            movesBodyweight: movesBodyweight ?? false,
            demoURL: demoUrl,
            howTo: howTo,
            authorNote: authorNote,
            cue: cue,
            notePrompt: notePrompt,
            effortUnit: effort,
            progressionType: progression,
            load: try (load ?? []).map { try $0.input(context: id) },
            progressionOptions: try (progressionOptions ?? []).map { try $0.option(context: id) },
            tempo: try tempo.map { try $0.tempo(context: id) },
            durationSeconds: durationSeconds,
            target: try target(),
            metrics: try (metrics ?? []).map { raw in
                guard let metric = ExerciseMetric(rawValue: raw) else {
                    throw ContentValidationError.unknownValue(field: "metrics", value: raw, context: id)
                }
                return metric
            },
            sides: sideMode,
            measurement: measurement.map { $0.spec() },
            setRange: try setRange.map(RangeText.parse),
            evidence: evidence.evidence(),
            roundVariations: roundVariations,
            region: bodyRegion,
            benchmark: benchmark
        )
    }

    private func target() throws -> ExerciseTarget? {
        guard targetHeartRate != nil || targetCadence != nil || targetWatts != nil else { return nil }
        return ExerciseTarget(
            heartRateRange: try targetHeartRate.map(RangeText.parse),
            cadenceRange: try targetCadence.map(RangeText.parse),
            wattsRange: try targetWatts.map(RangeText.parse)
        )
    }
}

public extension EvidenceDTO {
    init(evidence: ExerciseEvidence) {
        self.usefulness = evidence.usefulnessScore
        self.functionalArea = evidence.functionalArea
        self.programRole = evidence.programRole
        self.station = evidence.stationID
        self.sources = evidence.sourceRefs
        self.trackingRule = evidence.trackingRule
    }

    func evidence() -> ExerciseEvidence {
        ExerciseEvidence(
            usefulnessScore: usefulness,
            functionalArea: functionalArea,
            programRole: programRole,
            stationID: station,
            sourceRefs: sources,
            trackingRule: trackingRule
        )
    }
}

public extension LoadFieldDTO {
    init(input: ExerciseLoadInput) {
        switch (input.id, input.label) {
        case (LoggedSetField.totalLoadID, "added"): self.field = "added"
        case (LoggedSetField.totalLoadID, _): self.field = "total"
        case (LoggedSetField.ironLoadID, _): self.field = "iron"
        case (LoggedSetField.airLoadID, _): self.field = "air"
        case (LoggedSetField.bandLoadID, _): self.field = "band"
        case (LoggedSetField.assistanceLoadID, _): self.field = "assistance"
        default: self.field = "total"
        }
        let defaultStep = LoadFieldDTO.defaultStep(forField: self.field)
        self.step = input.step == defaultStep ? nil : input.step
        let defaultOptional = self.field == "assistance" || self.field == "added"
        self.optional = input.isOptional == defaultOptional ? nil : input.isOptional
    }

    func input(context: String) throws -> ExerciseLoadInput {
        var input: ExerciseLoadInput
        switch field {
        case "total": input = .total()
        case "added": input = .added()
        case "iron": input = .iron()
        case "air": input = .air()
        case "band": input = .band()
        case "assistance": input = .assistance()
        default:
            throw ContentValidationError.unknownValue(field: "load.field", value: field, context: context)
        }
        if let step {
            input.step = step
        }
        if let optional {
            input.isOptional = optional
        }
        return input
    }

    private static func defaultStep(forField field: String) -> Double {
        switch field {
        case "iron", "assistance": 5
        case "air", "band": 1
        default: 2.5
        }
    }
}

public extension ProgressionOptionDTO {
    init(option: ExerciseProgressionOption) {
        self.id = option.id
        self.label = option.label
        self.load = option.load.map(LoadFieldDTO.init(input:))
    }

    func option(context: String) throws -> ExerciseProgressionOption {
        ExerciseProgressionOption(
            id: id,
            label: label,
            load: try load.map { try $0.input(context: "\(context).progressionOptions.\(id)") }
        )
    }
}

public extension TempoDTO {
    init(tempo: ExerciseTempo) {
        self.steps = tempo.steps.map(TempoStepDTO.init(step:))
        self.repetitions = tempo.repetitions
        self.repRange = tempo.repRange.map(RangeText.text)
    }

    func tempo(context: String) throws -> ExerciseTempo {
        ExerciseTempo(
            steps: try steps.map { try $0.step(context: context) },
            repetitions: repetitions,
            repRange: try repRange.map(RangeText.parse)
        )
    }
}

public extension TempoStepDTO {
    init(step: TempoStep) {
        self.label = step.label
        self.betweenRepsOnly = step.betweenRepsOnly ? true : nil
        self.callouts = step.callouts.isEmpty ? nil : step.callouts.map { TempoCalloutDTO(after: $0.afterSeconds, say: $0.text) }
        switch step.timing {
        case .fixed(let seconds):
            self.seconds = seconds
        case .adjustable(let min, let max):
            self.adjustable = RangeText.text(min...max)
        case .spoken:
            self.spoken = true
        }
    }

    func step(context: String) throws -> TempoStep {
        let variants = [seconds != nil, adjustable != nil, spoken == true].filter { $0 }.count
        guard variants == 1 else {
            throw ContentValidationError.malformedTempoStep(label: label, context: context)
        }
        // A callout needs a fixed length to sit inside, clear of the
        // closing 3-2-1 count, and something to say.
        let callouts = callouts ?? []
        guard callouts.allSatisfy({ callout in
            guard let seconds else { return false }
            return callout.after > 0 && callout.after < seconds - 3
                && !callout.say.trimmingCharacters(in: .whitespaces).isEmpty
        }) else {
            throw ContentValidationError.malformedTempoStep(label: label, context: context)
        }
        if let seconds {
            return .fixed(
                label,
                seconds: seconds,
                betweenRepsOnly: betweenRepsOnly == true,
                callouts: callouts.map { TempoCallout(afterSeconds: $0.after, text: $0.say) }
            )
        }
        if let adjustable {
            let range = try RangeText.parse(adjustable)
            return .adjustable(
                label,
                min: range.lowerBound,
                max: range.upperBound,
                betweenRepsOnly: betweenRepsOnly == true
            )
        }
        return .spoken(label, betweenRepsOnly: betweenRepsOnly == true)
    }
}

public extension MeasurementDTO {
    init(spec: MeasurementSpec) {
        self.id = spec.id == spec.label.slug ? nil : spec.id
        self.label = spec.label
        self.unit = spec.unit
        self.prompt = spec.prompt
        self.min = spec.range.lowerBound
        self.max = spec.range.upperBound
        self.higherIsBetter = spec.higherIsBetter
        let defaultStep = MeasurementSpec(label: spec.label, unit: spec.unit, prompt: spec.prompt).step
        self.step = spec.step == defaultStep ? nil : spec.step
        self.minLabel = spec.minLabel
        self.maxLabel = spec.maxLabel
        self.everySession = spec.everySession ? true : nil
    }

    func spec() -> MeasurementSpec {
        MeasurementSpec(
            id: id,
            label: label,
            unit: unit,
            prompt: prompt,
            range: min...max,
            higherIsBetter: higherIsBetter,
            step: step,
            minLabel: minLabel,
            maxLabel: maxLabel,
            everySession: everySession ?? false
        )
    }
}

public extension WorkoutCategory {
    /// Files spell categories lowercase ("strength"); the enum's raw
    /// values are display-cased.
    init?(fileValue: String) {
        self.init(rawValue: fileValue.prefix(1).uppercased() + fileValue.dropFirst())
    }

    var fileValue: String { rawValue.lowercased() }
}
