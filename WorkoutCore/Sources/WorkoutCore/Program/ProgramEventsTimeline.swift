import Foundation

/// One slot's old→new rotation, paired by `rotationID` so a diff row can
/// never mismatch a "from" of one station with the "to" of another —
/// both sides come from the exact same `RotationTimeline.trackedTimelines`
/// call `RotationTableCard` used to render directly, just evaluated at
/// two different `ProgramClock.Position`s (the wave before, the wave at
/// the boundary).
public struct RotationDiff: Identifiable, Sendable, Equatable {
    public var id: String { rotationID }
    public var rotationID: String
    public var label: String
    public var fromName: String
    public var toName: String
    /// Whether this specific slot actually changes at this boundary — a
    /// cadence-2+ rotation can hold across a wave boundary while its
    /// siblings advance, so the event still lists it (parity with the
    /// mockup's "all 7 tracked rotations" contract) but dims it in the UI.
    public var changes: Bool { fromName != toName }
}

/// One entry in the Program tab's "Changes ahead" list — a deload week,
/// a wave rotation (with the full 7-slot diff), or the test week. Pure
/// data over `ProgramClock`/`RotationTimeline`, no UI.
public struct ProgramTimelineEvent: Identifiable, Sendable {
    public enum Kind: Sendable {
        case deload
        case rotation(diffs: [RotationDiff])
        case testWeek(items: [String])
    }

    public var id: String
    public var date: Date
    public var kind: Kind

    public init(id: String, date: Date, kind: Kind) {
        self.id = id
        self.date = date
        self.kind = kind
    }
}

/// Builds the Program tab's merged chronological "Changes ahead" list —
/// deloads, rotations, and the test week, computed from the same
/// `ProgramClock`/`RotationTimeline` math `DayBlueprint.resolve` and the
/// old rotation table used, so the events list can never disagree with
/// what a resolved workout actually serves (`ProgramEventsTimelineTests`
/// cross-checks this the same way `RotationTimelineTests` does).
public enum ProgramEventsTimeline {
    public static let testWeekItems = [
        "Bodyweight chin-up singles",
        "Bodyweight dip singles",
        "Anchor station rep-max checks",
        "5 mobility benchmarks re-measured",
        "Results seed the next macrocycle's targets",
    ]

    /// Short display labels for the 7 tracked rotations — terser than
    /// `RotationTimeline.trackedTimelines`'s own "Mon · Squat Anchor"
    /// labels (which read fine in a single-rotation row, but repeat the
    /// weekday redundantly in a slot-by-slot diff list).
    private static let shortLabels: [String: String] = [
        "mon-a1": "Squat",
        "wed-a1": "Chin Grip",
        "fri-a1": "Hinge",
        "wed-a4": "Weak Link",
        "tue-m4": "Tue M4",
        "thu-m4": "Thu M4",
        "sat-m4": "Sat M4",
    ]

    public static func upcomingEvents(
        from referenceDate: Date,
        anchorDate: Date,
        structure: PeriodizationStructure = .classic,
        horizonWeeks: Int = 12,
        calendar: Calendar = .mondayFirst,
        rotationOffsets: [String: Int] = [:],
        program: ProgramDefinition? = ProgramLibrary.activeProgram()
    ) -> [ProgramTimelineEvent] {
        let clock = ProgramClock(anchorDate: anchorDate, structure: structure)

        // Walk the same Monday-start calendar week grid as
        // `ProgramClock.position`, so visible program position and
        // upcoming change dates cannot disagree.
        let anchorWeekStart = anchorDate.mondayWeekStart(using: calendar)
        let referenceWeekStart = referenceDate.mondayWeekStart(using: calendar)
        let daysSinceAnchor = calendar.dateComponents([.day], from: anchorWeekStart, to: referenceWeekStart).day ?? 0
        let referenceZeroBasedWeek = max(daysSinceAnchor, 0) / 7

        var events: [ProgramTimelineEvent] = []
        var seenRotationWaves = Set<Int>()

        for weekOffset in 0..<horizonWeeks {
            let zeroBasedWeek = referenceZeroBasedWeek + weekOffset
            guard let weekStart = calendar.date(byAdding: .day, value: zeroBasedWeek * 7, to: anchorWeekStart) else { continue }
            let position = clock.position(on: weekStart, calendar: calendar)

            if position.isTestWeek {
                events.append(ProgramTimelineEvent(id: "test-\(position.macrocycle)", date: weekStart, kind: .testWeek(items: testWeekItems)))
            } else if position.isMobilityDeloadWeek {
                events.append(ProgramTimelineEvent(id: "deload-\(position.macrocycle)-\(position.weekInCycle)", date: weekStart, kind: .deload))
            }

            // A rotation boundary: the first week of a wave, other than
            // the very first week in the horizon (nothing "changed" into
            // the wave already in progress).
            if position.weekInWave == 1, weekOffset > 0, !seenRotationWaves.contains(position.absoluteWave) {
                seenRotationWaves.insert(position.absoluteWave)
                let diffs = rotationDiffs(at: position, rotationOffsets: rotationOffsets, program: program)
                if diffs.contains(where: \.changes) {
                    events.append(ProgramTimelineEvent(id: "rotation-\(position.absoluteWave)", date: weekStart, kind: .rotation(diffs: diffs)))
                }
            }
        }

        return events.sorted { $0.date < $1.date }
    }

    /// The 7 tracked rotations' old→new names across the boundary into
    /// `position`'s wave — "old" is evaluated at `position.absoluteWave - 1`
    /// (only `absoluteWave` drives `RotationTimeline`'s name resolution,
    /// so the other `Position` fields on this synthetic "previous wave"
    /// value are unused placeholders, never read).
    public static func rotationDiffs(at position: ProgramClock.Position, rotationOffsets: [String: Int] = [:], program: ProgramDefinition? = ProgramLibrary.activeProgram()) -> [RotationDiff] {
        let previousPosition = ProgramClock.Position(
            macrocycle: position.macrocycle,
            wave: position.wave,
            weekInWave: 1,
            weekInCycle: position.weekInCycle,
            absoluteWave: position.absoluteWave - 1,
            isTestWeek: false,
            isMobilityDeloadWeek: false
        )
        let current = RotationTimeline.trackedTimelines(at: position, rotationOffsets: rotationOffsets, program: program)
        let previous = Dictionary(uniqueKeysWithValues: RotationTimeline.trackedTimelines(at: previousPosition, rotationOffsets: rotationOffsets, program: program).map { ($0.timeline.rotationID, $0.timeline) })

        return current.map { entry in
            let fromName = previous[entry.timeline.rotationID]?.currentName ?? entry.timeline.previousName
            return RotationDiff(
                rotationID: entry.timeline.rotationID,
                label: shortLabels[entry.timeline.rotationID] ?? entry.label,
                fromName: fromName,
                toName: entry.timeline.currentName
            )
        }
    }
}
