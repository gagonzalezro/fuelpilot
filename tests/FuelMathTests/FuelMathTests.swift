import Testing
@testable import FuelMath
@Test func centsAndTravel() {
    let cost = FuelCost.calculate(priceCents: 200, litres: 50, consumption: 10, metres: 10000)
    #expect(cost?.fill == 100)
    #expect(cost?.travel == 2)
    #expect(cost?.total == 102)
}
@Test func invalidInputsAreNotFreeFuel() {
    #expect(FuelCost.calculate(priceCents: 0, litres: 50, consumption: 10, metres: 10000) == nil)
    #expect(FuelCost.calculate(priceCents: 200, litres: -1, consumption: 10, metres: 10000) == nil)
    #expect(FuelCost.calculate(priceCents: 200, litres: 50, consumption: 10, metres: -.infinity) == nil)
    #expect(FuelCost.calculate(priceCents: .nan, litres: 50, consumption: 10, metres: 10000) == nil)
}
@Test func fartherCanCostMore() {
    let near = FuelCost.calculate(priceCents: 200, litres: 50, consumption: 10, metres: 1000)!
    let far = FuelCost.calculate(priceCents: 199, litres: 50, consumption: 10, metres: 20000)!
    #expect(near.total < far.total)
}
