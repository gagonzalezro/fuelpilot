import Foundation

import Testing
@testable import FuelMath

// Deterministic boundary fuzzing: no network, device, or random seed required.
// A cost accepted by FuelCost must remain representable when the app converts
// a comparison in cents to Int in comparisonDifferenceCents(for:reference:).
@Test func fuzzRouteDistancesKeepComparisonCentsRepresentable() {
    let baseline = FuelCost.calculate(priceCents: 200, litres: 50, consumption: 10, metres: 0)!
    let distances: [Double] = (0...308).map { pow(10.0, Double($0)) } + [Double.greatestFiniteMagnitude]

    for metres in distances {
        guard let cost = FuelCost.calculate(priceCents: 200, litres: 50, consumption: 10, metres: metres) else { continue }
        let difference = cost.totalInCents - baseline.totalInCents
        #expect(Int(exactly: difference) != nil, "Accepted distance \(metres) m produces an unrepresentable comparison: \(difference) cents")
        if Int(exactly: difference) == nil { break }
    }
}
