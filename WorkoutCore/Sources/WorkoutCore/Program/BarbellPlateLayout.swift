import Foundation

/// A barbell loading, expressed from the sleeve inward. The UI
/// mirrors `platesPerSide` around the bar so a 105 lb load on the rack reads
/// `[25] [5] [bar] [5] [25]`. What can be loaded depends on where the bar
/// is: see `Inventory`.
public struct BarbellPlateLayout: Equatable, Sendable {
    public static let standardBarWeight: Double = 45

    /// The plates at one loading station and the totals they can build.
    public struct Inventory: Equatable, Sendable {
        public let plates: [Double]
        public let barWeight: Double
        /// How many of a plate there are, where that limits a loading.
        public let counts: [String: Int]?
        /// Every selectable total: the bar, then each loadable step above it.
        public let loadOptions: [Double]
        /// Grid that computed targets round to.
        public let roundingIncrement: Double
        /// Load added when a lift earns its next weight: the smallest jump
        /// this station can build.
        public var progressionIncrement: Double { roundingIncrement }
        /// Smallest total-weight step that can always be reached by only
        /// adding plates: one smallest plate on each side.
        public var minimumAddableStep: Double { 2 * (plates.min() ?? 0) }

        /// The most any bar is loaded to per side.
        fileprivate static let maximumPerSide = 480.0

        public init(plates: [Double], barWeight: Double = BarbellPlateLayout.standardBarWeight, counts: [String: Int]? = nil) {
            let plates = plates.filter { $0 > 0 }.sorted(by: >)
            self.plates = plates
            self.barWeight = barWeight
            self.counts = counts
            // Totals in hundredths, so small plates stay exact.
            let limit = Int(Self.maximumPerSide * 100)
            var sides = [Bool](repeating: false, count: limit + 1)
            sides[0] = true
            for plate in plates {
                let step = Int((plate * 100).rounded())
                guard step > 0, step <= limit else { continue }
                // One sleeve takes half of what there is.
                let most = WeightRack.plateCount(plate, in: counts).map { $0 / 2 } ?? limit / step
                var used = [Int](repeating: 0, count: limit + 1)
                for total in step...limit where !sides[total] && sides[total - step] && used[total - step] < most {
                    sides[total] = true
                    used[total] = used[total - step] + 1
                }
            }
            loadOptions = sides.indices.filter { sides[$0] }.map { barWeight + 2 * Double($0) / 100 }
            // Both sleeves take the same, in multiples of what the plates share.
            let shared = plates.reduce(0) { Self.commonDivisor($0, Int(($1 * 100).rounded())) }
            roundingIncrement = 2 * Double(shared) / 100
        }

        fileprivate static func commonDivisor(_ a: Int, _ b: Int) -> Int {
            b == 0 ? a : commonDivisor(b, a % b)
        }

        /// A standard rack: 5s and 2.5s make every 5 lb total.
        public static let rack = Inventory(plates: [45, 35, 25, 10, 5, 2.5])
    }

    public let totalWeight: Double
    public let barWeight: Double
    /// Plates on one sleeve, ordered from the bar outward.
    public let platesPerSide: [Double]

    public var leftPlates: [Double] { platesPerSide.reversed() }
    public var rightPlates: [Double] { platesPerSide }

    public init?(
        totalWeight: Double,
        barWeight: Double = standardBarWeight,
        availablePlates: [Double],
        counts: [String: Int]? = nil
    ) {
        guard totalWeight >= barWeight else { return nil }
        let remaining = (totalWeight - barWeight) / 2
        guard let plates = Self.fewestPlates(for: remaining, availablePlates: availablePlates, counts: counts) else { return nil }

        self.totalWeight = totalWeight
        self.barWeight = barWeight
        self.platesPerSide = plates
    }

    /// Builds a heavier target without removing plates that are already
    /// on the bar. This is intentionally separate from the canonical
    /// fewest-plate initializer: between sets, fewer plate changes matter
    /// more than using the mathematically shortest stack.
    public init?(
        totalWeight: Double,
        barWeight: Double = standardBarWeight,
        retaining retainedPlatesPerSide: [Double],
        availablePlates: [Double],
        counts: [String: Int]? = nil
    ) {
        guard totalWeight >= barWeight,
              retainedPlatesPerSide.allSatisfy({ $0 > 0 }) else { return nil }
        let remaining = (totalWeight - barWeight) / 2 - retainedPlatesPerSide.reduce(0, +)
        guard remaining >= -0.000_001 else { return nil }
        // What is already on the bar is not there to add again.
        let left = counts.map { counts in
            retainedPlatesPerSide.reduce(into: counts) { left, plate in
                left[Format.weight(plate)] = WeightRack.plateCount(plate, in: left).map { max(0, $0 - 2) }
            }
        }
        guard let addedPlates = Self.fewestPlates(for: remaining, availablePlates: availablePlates, counts: left) else { return nil }
        let plates = retainedPlatesPerSide + addedPlates

        self.totalWeight = totalWeight
        self.barWeight = barWeight
        self.platesPerSide = plates
    }

    public static func roundedTarget(_ totalWeight: Double, inventory: Inventory) -> Double {
        LoadOptionSelector.nearest(
            to: max(inventory.barWeight, totalWeight),
            options: inventory.loadOptions
        )
    }

    /// Finds an exact, fewest-plate solution. A greedy largest-first pass is
    /// insufficient for this inventory: 60 lb per side is a 35 and a 25,
    /// while taking a 45 first needs a 10 and a 5 as well.
    private static func fewestPlates(
        for weight: Double,
        availablePlates: [Double],
        counts: [String: Int]?
    ) -> [Double]? {
        let options = Array(Set(availablePlates.filter { $0 > 0 })).sorted(by: >)
        guard weight >= -0.000_001 else { return nil }
        if abs(weight) < 0.000_001 { return [] }
        // A mistyped 1358 is no bar. Neither is a weight off the plates' own
        // grid, and looking through every combination for it takes forever.
        guard weight <= Inventory.maximumPerSide else { return nil }
        let grid = options.map { Int(($0 * 100).rounded()) }.reduce(0, Inventory.commonDivisor)
        guard grid > 0, abs((weight * 100 / Double(grid)).rounded() * Double(grid) - weight * 100) < 0.01 else { return nil }

        var best: [Double]?
        func search(optionIndex: Int, remaining: Double, chosen: [Double]) {
            if abs(remaining) < 0.000_001 {
                if best == nil || chosen.count < best?.count ?? .max {
                    best = chosen
                }
                return
            }
            guard optionIndex < options.count,
                  remaining > 0,
                  chosen.count < best?.count ?? .max else { return }

            let plate = options[optionIndex]
            // Even in this plate alone it would take no fewer.
            guard chosen.count + Int((remaining / plate - 0.000_001).rounded(.up)) < best?.count ?? .max else { return }
            let fits = Int(floor((remaining + 0.000_001) / plate))
            let maximumCount = WeightRack.plateCount(plate, in: counts).map { min(fits, $0 / 2) } ?? fits
            for count in stride(from: maximumCount, through: 0, by: -1) {
                let nextCount = chosen.count + count
                if nextCount >= best?.count ?? .max { continue }
                search(
                    optionIndex: optionIndex + 1,
                    remaining: remaining - Double(count) * plate,
                    chosen: chosen + Array(repeating: plate, count: count)
                )
            }
        }
        search(optionIndex: 0, remaining: weight, chosen: [])
        return best
    }
}
