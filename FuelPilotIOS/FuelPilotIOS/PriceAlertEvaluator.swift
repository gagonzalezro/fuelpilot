import Foundation

public struct PriceAlertState: Codable, Equatable {
    public var lastObservedAt: Date?
    public var notifiedInCurrentCycle: Bool

    public init() {
        lastObservedAt = nil
        notifiedInCurrentCycle = false
    }
}

public enum PriceAlertEvaluator {
    public static func evaluate(
        targetTenths: Int,
        observedTenths: Int?,
        observedAt: Date,
        isFresh: Bool,
        state: PriceAlertState
    ) -> (shouldNotify: Bool, nextState: PriceAlertState) {
        guard targetTenths > 0, let observedTenths, observedTenths > 0, isFresh,
              state.lastObservedAt.map({ observedAt >= $0 }) ?? true else {
            return (false, state)
        }
        var next = state
        next.lastObservedAt = observedAt
        if observedTenths > targetTenths {
            next.notifiedInCurrentCycle = false
            return (false, next)
        }
        let shouldNotify = !state.notifiedInCurrentCycle
        if shouldNotify { next.notifiedInCurrentCycle = true }
        return (shouldNotify, next)
    }
}
