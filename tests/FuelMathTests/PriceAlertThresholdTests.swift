import Foundation
import Testing
@testable import FuelMath

@Test func legacyAlertThresholdRoundTripsAndTriggersAtExactly199Cents() {
    let persistedThreshold = 1990
    let editValue = PriceAlertThreshold.centsInput(persistedThreshold, locale: Locale(identifier: "es"))
    #expect(editValue == "199,0")
    #expect(PriceAlertThreshold.parseCents(editValue) == persistedThreshold)
    #expect(PriceAlertThreshold.parseCents("199.0") == persistedThreshold)
    #expect(PriceAlertThreshold.parseCents("199,01") == nil)
    #expect(PriceAlertThreshold.parseCents(String(Int.max)) == nil)

    let now = Date()
    for (price, fresh, expected) in [(1990, true, true), (1991, true, false), (1990, false, false)] {
        let result = PriceAlertEvaluator.evaluate(targetTenths: persistedThreshold, observedTenths: price,
                                                  observedAt: now, isFresh: fresh, state: PriceAlertState())
        #expect(result.shouldNotify == expected)
    }
}
