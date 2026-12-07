import CarPlay
import SwiftUI
import UIKit
import UserNotifications

@main
struct FuelPilotIOSApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        WindowGroup {
            ContentView()
                .preferredColorScheme(.dark)
        }
    }
}

final class AppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        UNUserNotificationCenter.current().delegate = self
        BGPriceAlertRefresh.register()
        PriceAlertService.shared.scheduleBackgroundRefreshIfNeeded()
        #if DEBUG
        let environment = ProcessInfo.processInfo.environment
        if environment["FUELPILOT_FIXTURE_MODE"] == "1",
           let ruleID = environment["FUELPILOT_FIXTURE_OPEN_ALERT_RULE"] {
            openPriceAlert(ruleID)
        }
        #endif
        return true
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        let ruleID = response.notification.request.content.userInfo["ruleID"] as? String
            ?? response.notification.request.identifier
        await MainActor.run { openPriceAlert(ruleID) }
    }

    @MainActor private func openPriceAlert(_ ruleID: String) {
        PriceAlertService.shared.openedRuleID = ruleID
        FuelPilotStore.shared.tab = .saved
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .sound]
    }

    func application(_ application: UIApplication, configurationForConnecting connectingSceneSession: UISceneSession, options: UIScene.ConnectionOptions) -> UISceneConfiguration {
        #if CARPLAY
        if connectingSceneSession.role == .carTemplateApplication {
            let configuration = UISceneConfiguration(name: "CarPlay Configuration", sessionRole: connectingSceneSession.role)
            configuration.sceneClass = CPTemplateApplicationScene.self
            configuration.delegateClass = CarPlaySceneDelegate.self
            return configuration
        }

        #endif
        return UISceneConfiguration(name: "Default Configuration", sessionRole: connectingSceneSession.role)
    }
}
