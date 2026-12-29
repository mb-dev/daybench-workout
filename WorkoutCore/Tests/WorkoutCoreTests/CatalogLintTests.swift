import XCTest
@testable import WorkoutCore

/// True structural invariant: duplicate day IDs would corrupt which
/// day a `WorkoutSession` is attributed to.
final class CatalogLintTests: XCTestCase {
    private var ownerExercises: [Exercise] {
        let ids = Set(ProgramBlueprints.all.flatMap { day in
            day.slots.flatMap(\.pool) + [day.restStretchID].compactMap { $0 }
        })
        return ids.sorted().compactMap(Catalog.exercise(id:))
    }

    private var ownerStrengthExercises: [Exercise] {
        ownerExercises.filter { $0.category == .strength }
    }

    private var ownerMobilityExercises: [Exercise] {
        ownerExercises.filter { $0.category == .mobility }
    }

    private func exercise(_ id: String, file: StaticString = #filePath, line: UInt = #line) throws -> Exercise {
        try XCTUnwrap(Catalog.exercise(id: id), "missing exercise \(id)", file: file, line: line)
    }

    func testProgramDayIDsAreUnique() {
        let ids = ProgramBlueprints.all.map(\.id)
        XCTAssertEqual(Set(ids).count, ids.count, "duplicate DayPlan id")
    }

    /// The owner's home inventory, stated explicitly so these lints never
    /// depend on the gyms held on this Mac.
    private let ownerInventory: Set<Equipment> = [.kettlebell, .plate, .rings, .bodyweight]

    /// Tracker #31: `ExerciseOption.equipment` is the structured source of
    /// truth `isHomeCompatible` derives from (`Equipment.isSubset(ofInventory:)`
    /// against the athlete's inventory) — no more hand-set flag
    /// to drift from reality. Two checks: every strength option is tagged
    /// at all (a bare `[]` would trivially read as "home compatible," which
    /// would silently defeat this whole lint), and every option the
    /// derivation actually marks home-compatible really is a subset of the
    /// real inventory (KB, plates, rings, bodyweight) — never barbell,
    /// cable, machine, keiser, or rack equipment that doesn't exist at
    /// home.
    func testEveryStrengthOptionHasTaggedEquipment() {
        let allOptions = ownerStrengthExercises
        XCTAssertFalse(allOptions.isEmpty, "sanity check")

        for option in allOptions {
            XCTAssertFalse(option.equipment.isEmpty, "\(option.id) (\(option.name)) has no equipment tagged")
        }
    }

    func testEveryLoadProgressionExerciseHasALoadField() {
        for exercise in ownerStrengthExercises
        where [.load, .assistance].contains(exercise.progressionType) {
            XCTAssertFalse(
                exercise.load.isEmpty,
                "\(exercise.id) declares \(exercise.progressionType.rawValue) progression but cannot log load"
            )
        }
    }

    func testEveryStrengthExerciseHasAnEntryProgressionContract() {
        let strength = Catalog.exercises.filter { $0.category == .strength }
        XCTAssertFalse(strength.isEmpty, "sanity check")
        for exercise in strength {
            XCTAssertNotEqual(
                exercise.progressionType,
                .none,
                "\(exercise.id) has no progression rule for its workout entry"
            )
            if [.load, .assistance].contains(exercise.progressionType) {
                XCTAssertFalse(exercise.load.isEmpty, "\(exercise.id) progresses load but exposes no load field")
            }
        }
    }

    func testExactCrossProgramMovementsUseOneCanonicalIdentity() {
        let aliases = [
            "bb-dumbbell-bench-press", "bb-incline-dumbbell-press", "bb-cable-chest-press",
            "bb-chest-supported-row", "bb-barbell-back-squat", "bb-dumbbell-romanian-deadlift",
            "bb-back-extension", "bb-leg-extension", "bb-hanging-knee-raise", "bb-seated-calf-raise",
            "bb-lat-pulldown", "bb-neutral-grip-pulldown",
        ]
        for alias in aliases {
            XCTAssertNil(Catalog.exercise(id: alias), "\(alias) should resolve through its canonical movement ID")
        }
        XCTAssertNotNil(Catalog.exercise(id: "incline-dumbbell-press"))
        XCTAssertNotNil(Catalog.exercise(id: "lat-pulldown"))
    }

    func testHomeCompatibleOptionsOnlyReferenceHomeEquipment() {
        let homeOptions = ownerStrengthExercises
            .filter { $0.isHomeCompatible(inventory: ownerInventory) }

        XCTAssertFalse(homeOptions.isEmpty, "sanity check — this test is meaningless if no home-compatible option exists yet")

        for option in homeOptions {
            XCTAssertTrue(
                option.equipment.isSubset(ofInventory: ownerInventory),
                "\(option.id) derives isHomeCompatible=true but its equipment \(option.equipment) isn't a subset of the home inventory"
            )
        }
    }

    /// The inverse of the check above: an option whose equipment includes
    /// something NOT in the home inventory (a barbell, a cable stack, a
    /// Keiser) must derive `isHomeCompatible == false`. Guards the
    /// derivation itself, not just its output on the options that already
    /// happen to pass.
    func testGymOnlyEquipmentOptionsAreNotHomeCompatible() {
        let gymOnlyOptions = ownerStrengthExercises
            .filter { option in
                option.equipment.contains { !ownerInventory.contains($0) }
            }

        XCTAssertFalse(gymOnlyOptions.isEmpty, "sanity check — this test is meaningless if every option is home-equipment-only")

        for option in gymOnlyOptions {
            XCTAssertFalse(
                option.isHomeCompatible(inventory: ownerInventory),
                "\(option.id) requires gym-only equipment \(option.equipment) but derives isHomeCompatible=true"
            )
        }
    }

    /// Coverage report for the mobility side of the tagging pass (task
    /// #31 item 2: "tag ALL catalog entries"). Not a pass/fail gate on its
    /// own beyond the sanity floor — a missing tag here is a content gap
    /// this print flags for follow-up, same shape as `testDemoURLCoverageReport`.
    func testEveryMobilitySpecHasTaggedEquipment() {
        XCTAssertFalse(ownerMobilityExercises.isEmpty, "sanity check")
        for spec in ownerMobilityExercises {
            XCTAssertFalse(spec.equipment.isEmpty, "\(spec.id) (\(spec.name)) has no equipment tagged")
        }
    }

    /// A `DayOverride` selection finds its slot by pattern id, matched
    /// against the slot's whole option pool. That lookup is only
    /// well-defined while no pattern id appears in two different slots of
    /// the same resolved day — a shared id would make the selection's
    /// target ambiguous and silently swap the wrong slot. Swept across
    /// enough waves to front every rotation variant, since the slot's own
    /// pattern id follows whichever exercise currently fronts it.
    func testNoPatternIDSpansTwoSlotsOfTheSameResolvedDay() {
        for blueprint in ProgramBlueprints.all {
            for absoluteWave in 0..<4 {
                let position = ProgramClock.Position(
                    macrocycle: 1,
                    wave: absoluteWave % 4 + 1,
                    weekInWave: 1,
                    weekInCycle: 1,
                    absoluteWave: absoluteWave,
                    isTestWeek: false,
                    isMobilityDeloadWeek: false
                )
                let plan = blueprint.plan(at: position)
                var patternOwners: [String: String] = [:]
                for item in plan.stationLineup {
                    guard let chosenID = item.exerciseID else { continue }
                    let pool = Set(([chosenID] + item.swapPool).compactMap { Catalog.exercise(id: $0)?.patternID })
                    for patternID in pool {
                        if let owner = patternOwners[patternID], owner != chosenID {
                            XCTFail("\(blueprint.id) wave \(absoluteWave): pattern \(patternID) appears in both \(owner)'s and \(chosenID)'s slots — a day-override selection could target either")
                        }
                        patternOwners[patternID] = chosenID
                    }
                }
            }
        }
    }

    // MARK: - Task #20: execution descriptions

    /// Every strength `ExerciseOption` the plan actually uses must carry
    /// real execution text — "how do I actually do this," the same
    /// content contract mobility drills already have via
    /// `ExerciseSpec.description`. A meaningful floor, not just
    /// "non-nil": long enough to be an actual instruction (a bare label
    /// repeat like the exercise name itself would technically be
    /// non-empty but useless), and distinct from every other exercise's
    /// text (copy-pasted placeholder text would pass a bare
    /// non-emptiness check but fail everyone equally).
    func testEveryStrengthOptionHasRealExecutionText() {
        let allOptions = ownerStrengthExercises
        XCTAssertFalse(allOptions.isEmpty, "sanity check")

        var seenDescriptions: [String: String] = [:]
        for option in allOptions {
            guard let description = option.howTo, !description.isEmpty else {
                XCTFail("\(option.id) (\(option.name)) has no execution description")
                continue
            }
            XCTAssertGreaterThan(description.count, 60, "\(option.id)'s description reads too short to be real execution guidance: \"\(description)\"")
            XCTAssertFalse(description.hasPrefix(option.name), "\(option.id)'s description shouldn't just restate the exercise name")

            if let existingID = seenDescriptions[description] {
                XCTFail("\(option.id) and \(existingID) share identical description text — each exercise needs its own execution guidance, not a duplicate")
            }
            seenDescriptions[description] = option.id
        }
    }

    // MARK: - Test-week benchmark anchor labels

    /// A benchmark's scale carries anchor text at both ends, so a logged
    /// number means the same thing next quarter.
    func testMappedTestWeekBenchmarksHaveAnchorLabels() throws {
        let benchmarkSpecs: [(id: String, spec: Exercise)] = [
            ("Stick turn", try exercise("practice-stick-turn")),
            ("Fold reach", try exercise("practice-fold-check")),
            ("Hip front", try exercise("practice-hip-front-hold")),
            ("Butterfly", try exercise("practice-butterfly-press")),
            ("Straddle", try exercise("practice-straddle-fold")),
        ]

        for (name, spec) in benchmarkSpecs {
            guard let measurement = spec.measurement else {
                XCTFail("\(name) (\(spec.id)) has no measurement spec at all")
                continue
            }
            XCTAssertNotNil(measurement.minLabel, "\(name) (\(spec.id)) is missing a min-end anchor label")
            XCTAssertNotNil(measurement.maxLabel, "\(name) (\(spec.id)) is missing a max-end anchor label")
        }
    }

    /// Unilateral drills with meaningful setup cost stay `.blocked` (all
    /// reps one side, then switch). Inherently bilateral movements such
    /// as the supine adductor fly do not belong in this list.
    func testSetupCostDrillsAreBlockedNotAlternating() {
        XCTAssertEqual(Catalog.exercise(id: "practice-post-side-stretch")?.sides, .blocked)
        XCTAssertEqual(Catalog.exercise(id: "practice-post-side-easy")?.sides, .blocked)
        XCTAssertEqual(Catalog.exercise(id: "practice-blade-raise")?.sides, .blocked)
        XCTAssertEqual(Catalog.exercise(id: "practice-blade-rest")?.sides, .blocked)
        XCTAssertEqual(Catalog.exercise(id: "practice-doorway-chest")?.sides, .blocked)
        XCTAssertEqual(Catalog.exercise(id: "practice-stick-turn")?.sides, .blocked)
        XCTAssertEqual(Catalog.exercise(id: "practice-fold-lift")?.sides, .blocked)
        XCTAssertEqual(Catalog.exercise(id: "practice-hip-front-pulse")?.sides, .blocked)
        XCTAssertEqual(Catalog.exercise(id: "practice-ankle-glide")?.sides, .blocked)
        XCTAssertEqual(Catalog.exercise(id: "practice-figure-four")?.sides, .blocked)
        XCTAssertEqual(Catalog.exercise(id: "practice-figure-four-easy")?.sides, .blocked)
    }

    /// Repeated unilateral work stays on one side so the athlete does not
    /// rebuild the setup between every rep. Single-hold drills may still
    /// use `.alternating` because they only switch once.
    func testMultiRepPerSideDrillsDoNotAlternateEveryRep() {
        let offenders = Catalog.exercises.filter {
            $0.sides == .alternating && ($0.tempo?.repetitions ?? 0) > 1
        }
        XCTAssertTrue(
            offenders.isEmpty,
            "multi-rep per-side drills must be blocked: \(offenders.map(\.id).joined(separator: ", "))"
        )
    }

    func testTuesdayWallPecDeloadAlternatesItsSingleHold() {
        XCTAssertEqual(Catalog.exercise(id: "practice-doorway-chest-easy")?.sides, .alternating)
    }

    /// Task #27(b): a `.blocked` drill runs all reps one side, then all
    /// reps the other — its cue/description text must never tell the
    /// athlete to "alternate sides," which is the OTHER ordering
    /// (`.alternating`) and would contradict what the engine actually
    /// walks them through. Guards every current `.blocked` spec
    /// (`planMobilitySpecs` is the enumeration every spec must appear
    /// in) so a future spec flipped to `.blocked` without updating its
    /// prose fails this instead of shipping a self-contradictory cue.
    func testBlockedOrderingSpecsNeverSayAlternateSides() {
        let blockedSpecs = ownerMobilityExercises.filter { $0.sides == .blocked }
        XCTAssertFalse(blockedSpecs.isEmpty, "sanity check — this test is meaningless if no .blocked spec exists")

        for spec in blockedSpecs {
            let haystack = [spec.cue ?? "", spec.howTo ?? "", spec.notePrompt ?? ""]
                .joined(separator: " ")
                .lowercased()
            XCTAssertFalse(
                haystack.contains("alternate side") || haystack.contains("alternating side"),
                "\(spec.id) is sideOrdering: .blocked but its text still says to alternate sides"
            )
        }
    }

    func testPerSideTempoExercisesSayPerSideInCue() {
        let perSideTempo = Catalog.exercises.filter { $0.tempo != nil && $0.sides.isPerSide }
        XCTAssertFalse(perSideTempo.isEmpty, "sanity check — this test is meaningless if no per-side tempo exercises exist")

        for spec in perSideTempo {
            let cue = spec.cue?.lowercased() ?? ""
            XCTAssertTrue(
                cue.contains("per side"),
                "\(spec.id) is a per-side tempo exercise, but its cue does not say \"per side\": \(spec.cue ?? "<missing cue>")"
            )
        }
    }

    /// A timer label saying only "Contract" is not enough to perform a
    /// mobility drill. Its working-card cue must immediately name the
    /// isometric action (push, pull, squeeze, rotate, and so on).
    func testContractRelaxExercisesCueTheContractionAction() {
        let contractRelax = Catalog.exercises.filter { exercise in
            exercise.tempo?.steps.contains { $0.label.caseInsensitiveCompare("Contract") == .orderedSame } == true
        }
        XCTAssertFalse(contractRelax.isEmpty, "sanity check — this test is meaningless if no contract-relax exercises exist")

        for exercise in contractRelax {
            XCTAssertTrue(
                exercise.cue?.hasPrefix("Contract: ") == true,
                "\(exercise.id) has a Contract phase, but its card cue does not say what to contract: \(exercise.cue ?? "<missing cue>")"
            )
        }
    }

    func testHipInternalRotationSupportsAdvertisedBandResistance() {
        for id in ["practice-hip-turn-lying", "practice-hip-turn-seated"] {
            let exercise = Catalog.exercise(id: id)
            let band = exercise?.load.first { $0.id == LoggedSetField.bandLoadID }
            XCTAssertEqual(band?.label, "band", "\(id) should expose a clearly labeled band-resistance field")
            XCTAssertEqual(band?.unit, .current)
            XCTAssertEqual(band?.step, 1)
            XCTAssertEqual(
                exercise?.progressionType,
                ExerciseProgressionType.none,
                "band resistance must not turn mobility into strength progression"
            )
        }
    }

    func testMobilityExercisesCiteOneSource() {
        let mobility = Catalog.exercises.filter { $0.category == .mobility }
        XCTAssertFalse(mobility.isEmpty, "sanity check — this test is meaningless if no mobility exercises exist")

        for spec in mobility {
            // The one drill that ships with the app; the rest are the fixture's.
            let source = spec.id == "tempo-slow-squat" ? "A plain slow squat, not taken from a published drill" : "made up"
            XCTAssertEqual(spec.evidence.sourceRefs, [source], "\(spec.id) should cite its exercise source, not generic background sources")
            XCTAssertEqual(spec.evidence.sourceText, source)
        }
    }

    // MARK: - Measurement scales

    /// A ladder benchmark keeps its rung count and polarity, and is
    /// reachable from the catalog like every other spec.
    func testFoldReachIsAFiveRungLadder() throws {
        let spec = try exercise("practice-fold-check")
        let measurement = try XCTUnwrap(spec.measurement)
        XCTAssertEqual(measurement.range, 1...5)
        XCTAssertEqual(measurement.higherIsBetter, true, "a further rung is the better outcome")
        XCTAssertTrue(Catalog.exercises.contains { $0.id == spec.id })
    }

    /// A positional scale where a higher level is better: a regression to
    /// the other polarity would invert every trend arrow.
    func testGlideScaleIsAPositionalTestWhereHigherIsBetter() throws {
        let measurement = try XCTUnwrap(exercise("practice-ankle-glide").measurement)
        XCTAssertEqual(measurement.range, 0...6)
        XCTAssertEqual(measurement.higherIsBetter, true)
    }

    // MARK: - Task #27 remainder: demo video coverage report

    /// Not a pass/fail gate — a missing demo video is a content gap, not
    /// a broken invariant. Prints a per-day/category coverage breakdown
    /// (counts, not names) so a future curation pass has a concrete
    /// punch list rather than grepping the catalog by hand. As of this
    /// pass every exercise has a verified demo video except three, left
    /// unset rather than forcing a weak match: Synergy 360 pull-through
    /// (no video of the movement on that station), Keiser single-arm
    /// shoulder press (only alternating or kneeling Keiser presses
    /// exist), and the forward-fold touch-point check (the only matching
    /// public lesson is a 26-minute talk, not a demo) — plus the pure
    /// cardio blocks (rides, walks, runs, Stairmaster), which need none.
    func testDemoURLCoverageReport() {
        struct Bucket { var withDemo = 0; var total = 0 }
        var buckets: [String: Bucket] = [:]
        func record(_ day: String, hasDemo: Bool) {
            var bucket = buckets[day, default: Bucket()]
            bucket.total += 1
            if hasDemo { bucket.withDemo += 1 }
            buckets[day] = bucket
        }

        let dayPools: [(String, [Exercise])] = [
            ("Monday", ProgramBlueprints.monday.slots.flatMap(\.pool).compactMap(Catalog.exercise(id:))),
            ("Wednesday", ProgramBlueprints.wednesday.slots.flatMap(\.pool).compactMap(Catalog.exercise(id:))),
            ("Friday", ProgramBlueprints.friday.slots.flatMap(\.pool).compactMap(Catalog.exercise(id:))),
        ]
        for (day, options) in dayPools {
            for option in options { record(day, hasDemo: option.demoURL != nil) }
        }
        for spec in ownerMobilityExercises {
            record("Mobility (Tue/Thu/Sat + limbering)", hasDemo: spec.demoURL != nil)
        }

        var lines = ["Demo video coverage report:"]
        var totalWith = 0, total = 0
        for day in ["Monday", "Wednesday", "Friday", "Mobility (Tue/Thu/Sat + limbering)"] {
            guard let bucket = buckets[day] else { continue }
            lines.append("  \(day): \(bucket.withDemo)/\(bucket.total)")
            totalWith += bucket.withDemo
            total += bucket.total
        }
        let percent = total > 0 ? Int((Double(totalWith) / Double(total) * 100).rounded()) : 0
        lines.append("  TOTAL: \(totalWith)/\(total) (\(percent)%)")
        print(lines.joined(separator: "\n"))

        XCTAssertGreaterThan(total, 0, "sanity check — this report is meaningless if the catalog is empty")
    }
}
