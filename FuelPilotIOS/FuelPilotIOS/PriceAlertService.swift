import Foundation
import Combine
import BackgroundTasks
import UserNotifications

struct PriceAlertRule: Codable, Identifiable, Equatable {
    var id: String { "\(station.id)|\(fuel)" }
    var revision: UUID = UUID()
    var station: FuelStation
    var fuel: String
    var targetTenths: Int
    var state = PriceAlertState()
    var lastPriceTenths: Int?
    var lastPriceAt: Date?
}

@MainActor
final class PriceAlertService: ObservableObject {
    static let shared = PriceAlertService(defaults: FuelPilotStore.fixtureDefaults)
    @Published private(set) var rules: [PriceAlertRule]
    @Published private(set) var isReviewing = false
    @Published private(set) var status = "Las revisiones en segundo plano dependen de iOS."
    @Published private(set) var reviewResult: String?
    @Published var openedRuleID: String?
    private let defaults: UserDefaults
    private let key = "price-alerts.v1"
    private var reviewTask: Task<Void, Never>?
    private var reviewAgain = false
    private var notificationsDenied = false
    private let center = UNUserNotificationCenter.current()

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        rules = defaults.data(forKey: key).flatMap { try? JSONDecoder().decode([PriceAlertRule].self, from: $0) } ?? []
    }

    func rule(stationID: String, fuel: String) -> PriceAlertRule? {
        rules.first { $0.station.id == stationID && $0.fuel == fuel }
    }

    func upsert(station: FuelStation, fuel: String, targetTenths: Int) async {
        guard targetTenths > 0 else { return }
        let isFirstRule = rules.isEmpty
        var updated = PriceAlertRule(station: station, fuel: fuel, targetTenths: targetTenths)
        if let previous = rule(stationID: station.id, fuel: fuel) {
            updated.lastPriceTenths = previous.lastPriceTenths
            updated.lastPriceAt = previous.lastPriceAt
            if previous.targetTenths == targetTenths { updated.state = previous.state }
        }
        rules.removeAll { $0.id == updated.id }
        rules.append(updated)
        center.removePendingNotificationRequests(withIdentifiers: [updated.id])
        persist()
        if isFirstRule { await requestPermission() }
        guard rules.contains(where: { $0.id == updated.id && $0.revision == updated.revision }) else { return }
        scheduleBackgroundRefresh()
        review()
    }

    func remove(stationID: String, fuel: String? = nil) {
        let matches: (PriceAlertRule) -> Bool = { $0.station.id == stationID && (fuel == nil || $0.fuel == fuel) }
        let removedIDs = rules.filter(matches).map(\.id)
        rules.removeAll(where: matches)
        removedIDs.forEach { center.removePendingNotificationRequests(withIdentifiers: [$0]) }
        persist()
        if rules.isEmpty {
            reviewResult = "No hay reglas para revisar."
            BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: BGPriceAlertRefresh.identifier)
            cancelReview()
        } else {
            scheduleBackgroundRefresh()
        }
    }

    func review() {
        guard !rules.isEmpty else { reviewResult = "No hay reglas para revisar."; return }
        if isReviewing { reviewAgain = true; return }
        isReviewing = true
        reviewTask = Task { await performReview() }
    }

    func reviewForBackgroundTask() async { review(); await reviewTask?.value }
    func cancelReview() { reviewAgain = false; reviewTask?.cancel() }

    private func performReview() async {
        defer {
            isReviewing = false
            if reviewAgain, !rules.isEmpty {
                reviewAgain = false
                Task { self.review() }
            }
        }
        await refreshPermissionStatus()
        var checked: [String: UUID] = [:]
        let requests = Dictionary(grouping: rules, by: { "\($0.station.latitude),\($0.station.longitude)|\($0.fuel)" })
        for group in requests.values {
            guard let sample = group.first, !Task.isCancelled else { return }
            do {
                let snapshot = try await FuelPilotStore.shared.stationPriceSnapshot(near: sample.station, fuel: sample.fuel)
                for candidate in group {
                    guard !Task.isCancelled else { return }
                    // Ignore deleted/replaced rules and any response for a different station/fuel.
                    guard let observation = snapshot.observation(stationID: candidate.station.id, fuel: candidate.fuel),
                          observation.isFresh, let observedAt = observation.consultedAt,
                          let priceTenths = Int(exactly: (observation.station.priceCents * 10).rounded()),
                          priceTenths > 0,
                          let currentIndex = rules.firstIndex(where: { $0.id == candidate.id && $0.revision == candidate.revision }),
                          observedAt >= (rules[currentIndex].lastPriceAt ?? .distantPast) else { continue }
                    checked[candidate.id] = candidate.revision
                    rules[currentIndex].lastPriceTenths = priceTenths
                    rules[currentIndex].lastPriceAt = observedAt
                    let baseline = rules[currentIndex].state
                    let evaluation = PriceAlertEvaluator.evaluate(targetTenths: candidate.targetTenths, observedTenths: priceTenths, observedAt: observedAt, isFresh: true, state: baseline)
                    guard evaluation.nextState != baseline || evaluation.shouldNotify else { continue }
                    let revision = candidate.revision
                    guard let liveIndex = rules.firstIndex(where: { $0.id == candidate.id && $0.revision == revision }) else { continue }
                    if evaluation.shouldNotify {
                        var failedDeliveryState = baseline
                        failedDeliveryState.lastObservedAt = evaluation.nextState.lastObservedAt
                        rules[liveIndex].state = failedDeliveryState
                        persist()
                        let accepted = await scheduleNotification(rule: candidate, priceTenths: priceTenths)
                        guard let acceptedIndex = rules.firstIndex(where: { $0.id == candidate.id && $0.revision == revision }) else { continue }
                        if accepted { rules[acceptedIndex].state = evaluation.nextState }
                    } else {
                        rules[liveIndex].state = evaluation.nextState
                    }
                    persist()
                }
                persist()
            } catch {
                // A failed or incomplete request leaves every alert cycle unchanged.
            }
        }
        guard !Task.isCancelled else { return }
        let unchecked = rules.filter { checked[$0.id] != $0.revision }.count
        if rules.isEmpty {
            reviewResult = "No hay reglas para revisar."
        } else {
            let result = unchecked == 0 ? "completa" : unchecked == rules.count ? "fallida" : "parcial"
            let count = unchecked == 1 ? "1 regla" : "\(unchecked) reglas"
            reviewResult = "Revisión \(result) · \(count) sin comprobar"
        }
        updateStatus()
    }

    private func refreshPermissionStatus() async {
        let settings = await center.notificationSettings()
        notificationsDenied = settings.authorizationStatus == .denied || settings.authorizationStatus == .notDetermined
        updateStatus()
    }

    private func updateStatus() {
        status = notificationsDenied ? "Las notificaciones están desactivadas. Puedes activarlas en Ajustes." : "Las revisiones en segundo plano dependen de iOS."
    }

    private func requestPermission() async {
        do { let allowed = try await center.requestAuthorization(options: [.alert, .sound]); notificationsDenied = !allowed }
        catch { notificationsDenied = true }
        if notificationsDenied { status = "Las notificaciones están desactivadas. Puedes activarlas en Ajustes." }
    }

    private func scheduleNotification(rule: PriceAlertRule, priceTenths: Int) async -> Bool {
        let settings = await center.notificationSettings()
        guard rules.contains(where: { $0.id == rule.id && $0.revision == rule.revision }) else { return false }
        guard settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional else {
            notificationsDenied = true
            status = "Las notificaciones están desactivadas. Puedes activarlas en Ajustes."
            return false
        }
        let content = UNMutableNotificationContent()
        content.title = rule.station.name
        content.body = "\(FuelType(rawValue: rule.fuel)?.title ?? rule.fuel) a \(FuelDisplay.centsPerLitre(Double(priceTenths) / 10)) · objetivo: \(FuelDisplay.centsPerLitre(Double(rule.targetTenths) / 10))."
        content.sound = .default
        content.userInfo = ["ruleID": rule.id]
        #if DEBUG
        let trigger = ProcessInfo.processInfo.environment["FUELPILOT_FIXTURE_DELAY_NOTIFICATION"] == "1"
            ? UNTimeIntervalNotificationTrigger(timeInterval: 8, repeats: false) : nil
        #else
        let trigger: UNNotificationTrigger? = nil
        #endif
        let request = UNNotificationRequest(identifier: rule.id, content: content, trigger: trigger)
        do {
            try await center.add(request)
            guard rules.contains(where: { $0.id == rule.id && $0.revision == rule.revision }) else {
                center.removePendingNotificationRequests(withIdentifiers: [rule.id])
                return false
            }
            return true
        }
        catch { return false }
    }

    private func scheduleBackgroundRefresh() {
        guard !rules.isEmpty else { return }
        // Registration is performed by AppDelegate; requests are opportunistic, never guaranteed.
        BGPriceAlertRefresh.schedule()
    }

    func scheduleBackgroundRefreshIfNeeded() { scheduleBackgroundRefresh() }

    private func persist() {
        if let data = try? JSONEncoder().encode(rules) { defaults.set(data, forKey: key) }
    }
}

@MainActor
enum BGPriceAlertRefresh {
    static let identifier = "com.fuelpilot.ios.price-alert-refresh"
    static func register() {
        BGTaskScheduler.shared.register(forTaskWithIdentifier: identifier, using: .main) { task in
            guard let refresh = task as? BGAppRefreshTask else { task.setTaskCompleted(success: false); return }
            schedule()
            let work = Task { await PriceAlertService.shared.reviewForBackgroundTask() }
            refresh.expirationHandler = { work.cancel(); Task { await PriceAlertService.shared.cancelReview() } }
            Task { await work.value; refresh.setTaskCompleted(success: !work.isCancelled) }
        }
    }
    static func schedule() {
        guard !PriceAlertService.shared.rules.isEmpty else { return }
        let request = BGAppRefreshTaskRequest(identifier: identifier)
        request.earliestBeginDate = Date(timeIntervalSinceNow: 60 * 60)
        try? BGTaskScheduler.shared.submit(request)
    }
}
