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


enum PriceAlertThreshold {
    static func parseCents(_ input: String) -> Int? {
        let normalized = input.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: ",", with: ".")
        guard normalized.range(of: #"^[0-9]+(?:\.[0-9])?$"#, options: .regularExpression) != nil else { return nil }
        let parts = normalized.split(separator: ".")
        guard let whole = Int(parts[0]) else { return nil }
        let (baseTenths, overflow) = whole.multipliedReportingOverflow(by: 10)
        guard !overflow else { return nil }
        let fraction = parts.dropFirst().first.flatMap { Int($0) } ?? 0
        let (tenths, additionOverflow) = baseTenths.addingReportingOverflow(fraction)
        return !additionOverflow && tenths > 0 ? tenths : nil
    }

    static func centsInput(_ tenths: Int, locale: Locale = .current) -> String {
        "\(tenths / 10)\(locale.decimalSeparator ?? ".")\(tenths % 10)"
    }
}
