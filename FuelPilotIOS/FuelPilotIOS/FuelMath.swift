import Foundation

struct FuelCost: Equatable {
    let fill: Double
    let travel: Double
    var total: Double { fill + travel }
    var totalInCents: Double { (total * 100).rounded() }
    static func calculate(priceCents: Double, litres: Double, consumption: Double, metres: Double) -> FuelCost? {
        guard [priceCents, litres, consumption, metres].allSatisfy(\.isFinite), priceCents > 0, priceCents <= 1000,
              (1...200).contains(litres), (1...40).contains(consumption), metres >= 0 else { return nil }
        let cost = FuelCost(fill: priceCents / 100 * litres, travel: metres / 1000 * consumption / 100 * priceCents / 100)
        guard Int(exactly: cost.totalInCents) != nil else { return nil }
        return cost
    }
}

enum FuelFreshness {
    static func isUsable(retrievedAt: Date, now: Date) -> Bool {
        (-60..<900).contains(now.timeIntervalSince(retrievedAt))
    }
}
