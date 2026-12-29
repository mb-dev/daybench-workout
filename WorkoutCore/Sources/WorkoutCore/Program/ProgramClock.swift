import Foundation

/// Where "now" (or any date) sits inside the repeating wave/macrocycle
/// structure the fixed weekly plan runs on — see
/// `proposal-overall-program-year-01.md` §6: a 3-week wave, 4 waves per
/// 12-week macrocycle, week 12 is a test week, every 6th week is a
/// mobility deload. `ProgramLibrary` resolves every weekday's
/// `DayBlueprint` against a `Position` from this clock, anchored to one
/// shared start date (`ProgramLibrary.anchorDate`).
/// The periodization calendar's SHAPE — how long a wave is, how many
/// waves make a cycle, whether extra pivot weeks trail the waves, and
/// which weeks-in-cycle are deloads/tests. Program files carry one; the
/// owner's classic 3-week-wave/12-week-cycle shape is the default for
/// files that don't.
public struct PeriodizationStructure: Codable, Equatable, Sendable {
    public var weeksPerWave: Int
    public var wavesPerCycle: Int
    /// Extra weeks appended AFTER the waves (a program's quarter-ending
    /// pivot week) — they read as the last wave with deload semantics.
    public var pivotWeeks: Int
    /// Weeks-in-cycle that run reduced (mobility deload / pivot).
    public var deloadWeeks: [Int]
    /// Weeks-in-cycle that run the test battery.
    public var testWeeks: [Int]

    public init(weeksPerWave: Int, wavesPerCycle: Int, pivotWeeks: Int = 0, deloadWeeks: [Int] = [], testWeeks: [Int] = []) {
        self.weeksPerWave = max(1, weeksPerWave)
        self.wavesPerCycle = max(1, wavesPerCycle)
        self.pivotWeeks = max(0, pivotWeeks)
        self.deloadWeeks = deloadWeeks
        self.testWeeks = testWeeks
    }

    /// The owner program's shape — and the default for every program
    /// file that doesn't declare its own.
    public static let classic = PeriodizationStructure(
        weeksPerWave: 3, wavesPerCycle: 4, pivotWeeks: 0,
        deloadWeeks: [6, 12], testWeeks: [12]
    )

    /// The shape of a program that has no cycle of its own: the same week
    /// again and again, with no easier weeks and no test weeks.
    public static let steady = PeriodizationStructure(
        weeksPerWave: classic.weeksPerWave, wavesPerCycle: classic.wavesPerCycle
    )

    public var weeksPerCycle: Int { weeksPerWave * wavesPerCycle + pivotWeeks }
}

public struct ProgramClock: Sendable {
    /// Explicit program start date; elapsed time never changes this anchor.
    public var anchorDate: Date
    public var structure: PeriodizationStructure

    public init(anchorDate: Date, structure: PeriodizationStructure = .classic) {
        self.anchorDate = anchorDate
        self.structure = structure
    }

    /// A fully resolved point in the periodization calendar for one date.
    public struct Position: Equatable, Sendable {
        /// 1-based — "macrocycle 3", the way a lifter would say it.
        public var macrocycle: Int
        /// 1...4 within the current macrocycle.
        public var wave: Int
        /// 1...3 within the current wave.
        public var weekInWave: Int
        /// 1...12 within the current macrocycle.
        public var weekInCycle: Int
        /// 1-based count of calendar weeks since the program began.
        public var programWeek: Int
        /// 0-based, monotonically increasing across macrocycles — the
        /// stable counter `SlotRotation` advances on, so a rotation never
        /// resets or repeats a variant early just because a new
        /// macrocycle started.
        public var absoluteWave: Int
        /// Week 12 of every macrocycle: bodyweight chin/dip and anchor
        /// rep-max checks, full mobility assessment battery.
        public var isTestWeek: Bool
        /// Weeks 6 and 12: mobility sessions drop contract-relax/loaded
        /// drills and run passive holds only, at the same stations.
        public var isMobilityDeloadWeek: Bool
        /// The cycle shape this position was computed under — display
        /// ("wave 2/4") and scheme lookups read it.
        public var wavesPerCycle: Int

        public init(
            macrocycle: Int,
            wave: Int,
            weekInWave: Int,
            weekInCycle: Int,
            absoluteWave: Int,
            isTestWeek: Bool,
            isMobilityDeloadWeek: Bool,
            wavesPerCycle: Int = PeriodizationStructure.classic.wavesPerCycle,
            programWeek: Int? = nil
        ) {
            self.programWeek = programWeek ?? weekInCycle
            self.macrocycle = macrocycle
            self.wave = wave
            self.weekInWave = weekInWave
            self.weekInCycle = weekInCycle
            self.absoluteWave = absoluteWave
            self.isTestWeek = isTestWeek
            self.isMobilityDeloadWeek = isMobilityDeloadWeek
            self.wavesPerCycle = wavesPerCycle
        }
    }

    /// Resolves `date` (default `.now`) into a `Position`. Program weeks
    /// are calendar weeks: the anchor's Monday-start week is week 1, and
    /// the counter advances at each following Monday boundary. Dates
    /// before `anchorDate` clamp to week 1 rather than going negative.
    public func position(on date: Date? = nil, calendar: Calendar = .mondayFirst) -> Position {
        let date = date ?? SystemClock().now()
        let anchorWeekStart = anchorDate.mondayWeekStart(using: calendar)
        let dateWeekStart = date.mondayWeekStart(using: calendar)
        let daysSinceAnchor = calendar.dateComponents([.day], from: anchorWeekStart, to: dateWeekStart).day ?? 0
        // 0-based week index, clamped so a date before the anchor reads as week 1.
        let zeroBasedWeek = max(daysSinceAnchor, 0) / 7

        let macrocycleIndex = zeroBasedWeek / structure.weeksPerCycle
        let weekInCycleZero = zeroBasedWeek % structure.weeksPerCycle
        // Pivot weeks trail the waves and read as the LAST wave, so
        // rotation holds its variant through the pivot.
        let waveIndexInCycle = min(weekInCycleZero / structure.weeksPerWave, structure.wavesPerCycle - 1)
        let weekInCycle = weekInCycleZero + 1
        let absoluteWave = macrocycleIndex * structure.wavesPerCycle + waveIndexInCycle

        return Position(
            macrocycle: macrocycleIndex + 1,
            wave: waveIndexInCycle + 1,
            weekInWave: weekInCycleZero - waveIndexInCycle * structure.weeksPerWave + 1,
            weekInCycle: weekInCycle,
            absoluteWave: absoluteWave,
            isTestWeek: structure.testWeeks.contains(weekInCycle),
            isMobilityDeloadWeek: structure.deloadWeeks.contains(weekInCycle),
            wavesPerCycle: structure.wavesPerCycle,
            programWeek: zeroBasedWeek + 1
        )
    }
}
