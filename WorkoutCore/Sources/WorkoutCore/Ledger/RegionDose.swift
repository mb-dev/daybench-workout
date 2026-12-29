import Foundation

public extension BodyRegion {
    /// Goal regions are what the program exists to improve (the toe touch
    /// and the overhead reach); the rest are support work.
    var isGoal: Bool {
        switch self {
        case .hamstrings, .latsShoulders: true
        case .calves, .hipFlexors, .hipRotators, .adductors: false
        }
    }

    /// Minutes per week the v3 plan prescribes: 10 for a goal region, 4
    /// for a support region. The dose research finds no benefit beyond
    /// about 10 minutes per muscle group per week.
    var weeklyTargetSeconds: Int { isGoal ? 600 : 240 }

    var displayName: String {
        switch self {
        case .hamstrings: "Hamstrings"
        case .latsShoulders: "Lats & shoulders"
        case .calves: "Calves"
        case .hipFlexors: "Hip flexors"
        case .hipRotators: "Hip rotators"
        case .adductors: "Adductors"
        }
    }

    /// Goal regions first, then the fixed declaration order. Used to
    /// sort the dose list and to break ties when choosing a break.
    static let doseOrder: [BodyRegion] =
        allCases.filter(\.isGoal) + allCases.filter { !$0.isGoal }
}

/// One region's logged time for one week, in the shape a view renders
/// directly.
public struct RegionDose: Sendable, Equatable, Identifiable {
    public let region: BodyRegion
    /// Measured hold seconds logged in the week; never inferred.
    public let secondsLogged: Int

    public var id: String { region.rawValue }
    public var displayName: String { region.displayName }
    public var isGoal: Bool { region.isGoal }
    public var targetSeconds: Int { region.weeklyTargetSeconds }
    /// Progress toward the weekly target, capped at 1: time past the
    /// target earns nothing more.
    public var fraction: Double { min(Double(secondsLogged) / Double(targetSeconds), 1) }
    public var isMet: Bool { secondsLogged >= targetSeconds }

    public init(region: BodyRegion, secondsLogged: Int) {
        self.region = region
        self.secondsLogged = secondsLogged
    }
}

public extension WeeklyHold {
    /// Every region, goal regions first, regions with nothing logged
    /// included at zero. Region IDs this build does not know are ignored.
    var doses: [RegionDose] {
        BodyRegion.doseOrder.map {
            RegionDose(region: $0, secondsLogged: secondsByRegion[$0.rawValue] ?? 0)
        }
    }
}

public extension ExposureLedger {
    /// Logged hold time per region for the Monday-first week containing
    /// `date`, goal regions first.
    func regionDoses(inWeekOf date: Date) -> [RegionDose] {
        weeklyHold(inWeekOf: date).doses
    }
}

extension ExposureLedger {
    func weeklyHold(inWeekOf date: Date) -> WeeklyHold {
        WeeklyHold(weekStart: weekStart(containing: date), secondsByRegion: heldSeconds(inWeekOf: date))
    }
}
