import XCTest
@testable import WorkoutFlow
@testable import WorkoutCore

/// How the shared walker fills a stations round.
enum StationWalkStrategy {
    /// Confirm each station's computed target as-is (Layer 1), stopwatch
    /// path for duration stations, plausible manual log when nothing is
    /// computed — the realistic walk a lifter tapping ✓ produces.
    case confirmTargets
    /// Log a flat, non-progressing load/reps every round — deliberately
    /// never beating the logbook, for stall-detector scenarios.
    case flat
}

/// The ONE driver-level workout walk. Every scenario test reuses this so
/// "how do we plausibly finish a workout" is answered once. Returns the
/// number of steps driven, purely as a sanity signal.
@MainActor
@discardableResult
func driveCurrentWorkout(
    _ driver: ScenarioDriver,
    stations: StationWalkStrategy,
    isTestWeek: Bool = false,
    maxSteps: Int = 500
) -> Int {
    var steps = 0
    while steps < maxSteps {
        let session = driver.currentSession()
        switch session.phase {
        case .notStarted, .complete:
            return steps
        case .superset:
            walkStationsRound(driver, session: session, strategy: stations)
            driver.completeRound()
        case .exercise:
            completeCurrentExercisePlausibly(driver, exercise: session.currentExercise, isTestWeek: isTestWeek)
        case .rest:
            driver.skipRest()
        case .timed:
            driver.completeTimedExercise(
                heartRateBPM: 128,
                watts: plausibleWatts(for: session.currentExercise),
                cadence: 85,
                resistance: 35
            )
        }
        steps += 1
    }
    return steps
}

@MainActor
private func walkStationsRound(_ driver: ScenarioDriver, session: ScenarioDriver.SessionSnapshot, strategy: StationWalkStrategy) {
    let items = session.stationItems
    for (index, item) in items.enumerated() {
        switch strategy {
        case .flat:
            driver.logSet(slot: index, load: plausibleLoad(for: item, in: driver), reps: 4)
        case .confirmTargets:
            if driver.engine.isStopwatchItem(item) {
                // Duration-effort stations (carries, hangs) are timed,
                // not confirmed — drive the same play/stop stopwatch path
                // the real row uses, deterministically via the injected
                // `ManualClock` (never wall time).
                let targetSeconds = driver.engine.target(for: item).effortValue ?? 30
                driver.performTimedEffort(slot: index, seconds: Int(targetSeconds))
                // First-exposure gap: day one has no target to prefill
                // the load from, so the stopwatch leaves it at 0 — top it
                // up plausibly rather than persisting a weightless carry.
                let entry = driver.engine.entry(for: item.id)
                let exercise = driver.engine.exercise(for: item)
                if exercise?.tracksWeight == true, entry.loads.values.allSatisfy({ $0 == 0 }),
                   let load = plausibleLoad(for: item, in: driver) {
                    driver.logSet(slot: index, load: load, reps: entry.effort)
                }
            } else {
                driver.confirmTarget(slot: index)
            }
            // An item with no logged history and no best-pattern fallback
            // has no computed target — `confirmTarget` no-ops rather than
            // fabricate one; fall back to a plausible manual log, same as
            // one pass through the Layer 3 sheet.
            if !driver.engine.isReadyToPersist(item) {
                driver.logSet(slot: index, load: plausibleLoad(for: item, in: driver), reps: 4)
            }
        }
    }
}

/// The realistic walk — see `StationWalkStrategy.confirmTargets`.
@MainActor
@discardableResult
func driveCurrentWorkoutToCompletion(_ driver: ScenarioDriver, isTestWeek: Bool = false, maxSteps: Int = 500) -> Int {
    driveCurrentWorkout(driver, stations: .confirmTargets, isTestWeek: isTestWeek, maxSteps: maxSteps)
}

/// The deliberately non-progressing walk — see `StationWalkStrategy.flat`.
@MainActor
@discardableResult
func driveCurrentWorkoutFlatly(_ driver: ScenarioDriver, maxSteps: Int = 500) -> Int {
    driveCurrentWorkout(driver, stations: .flat, maxSteps: maxSteps)
}

/// A watts figure that plausibly varies with the block's role — enough
/// that a driven ride's `CardioSessionLog.readings` aren't one flat
/// number, without needing per-block tuning. Every block still logs the
/// same synthetic HR (128bpm, within `wattsAtHeartRate`'s default
/// tolerance of the 130bpm target), so `wattsAtHeartRate(130)` averages
/// across whichever blocks a session actually walked.
@MainActor
func plausibleWatts(for spec: Exercise?) -> Int {
    switch spec?.id {
    case "base-ride-easy-start": 90
    case "base-ride-main-set": 140
    case "base-ride-cooldown": 80
    default: 110
    }
}

/// A load in a plausible strength range, or `nil` for an item with no
/// load field at all (a true bodyweight exercise like
/// `back-extension-bodyweight`, `load: []`) — `nil` here must mean
/// "there is no weight field to fill", mirroring `ScenarioDriver.logSet`,
/// which never fabricates a load input an exercise doesn't define.
@MainActor
func plausibleLoad(for item: PlannedItem, in driver: ScenarioDriver) -> Double? {
    let exercise = driver.engine.exercise(for: item)
    guard driver.engine.targets.loadFields(for: item, exercise: exercise).isEmpty == false else { return nil }
    let previous = driver.engine.target(for: item).loadValue ?? 95
    return max(previous, 45)
}

/// The measurement sweep asymmetry: a regular session never solicits a
/// mobility measurement (it's on-demand via the entry sheet only), so a
/// plausible walk-through of a regular week must not fabricate one
/// either — only a real test week (`ProgramClock.Position.isTestWeek`,
/// the plan's actual "measure everything" checkpoint) records one, the
/// same asymmetry the real UI has.
@MainActor
func completeCurrentExercisePlausibly(_ driver: ScenarioDriver, exercise: Exercise?, isTestWeek: Bool = false) {
    guard let exercise, let tempo = exercise.tempo else {
        driver.advanceExercise()
        return
    }
    let reps = tempo.repRange?.upperBound ?? tempo.repetitions

    if exercise.tracksWeight {
        driver.completeExercise(weight: 25, reps: reps)
        return
    }

    guard isTestWeek, let measurement = exercise.measurement else {
        driver.completeExercise(reps: reps)
        return
    }

    let midValue = (measurement.range.lowerBound + measurement.range.upperBound) / 2
    if exercise.sides.isPerSide {
        driver.completeExercise(leftMeasurement: midValue, rightMeasurement: midValue, reps: reps)
    } else {
        driver.completeExercise(measurement: midValue, reps: reps)
    }
}

/// Walks a day that runs all sets of one exercise before the next: every
/// set is logged by hand and every rest is skipped.
@MainActor
func driveSetsBySets(_ driver: ScenarioDriver, load: Double = 60, reps: Double = 8) throws {
    let engine = driver.engine
    for _ in 0..<200 {
        switch engine.phase {
        case .complete, .notStarted:
            return
        case .rest:
            engine.skipCurrentStep()
        default:
            let item = try XCTUnwrap(engine.currentItem)
            for field in engine.targets.loadFields(for: item, exercise: engine.exercise(for: item)) {
                engine.setLoad(load, field: field.id, for: item.id)
            }
            engine.setEffort(reps, for: item.id)
            engine.confirmEntry(for: item)
        }
    }
    XCTFail("the workout never ended")
}
